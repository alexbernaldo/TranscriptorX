import Accelerate
import AVFoundation
import CoreAudio
import os

/// Hears a microphone and gives its sound in one channel at 16 kHz. Recordings, dictation and the level of the menu use the same one,
/// so a recording that begins from the menu finds it open.
///
/// It works in its own queue: to open a microphone takes from a tenth of a second to some seconds, with Bluetooth or an iPhone.
final class MicrophoneCapture: @unchecked Sendable {
    static let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!
    private static let reopenDelays: [TimeInterval] = [0.1, 0.5, 1.5]

    struct Source {
        /// Nil follows the microphone of the system. The one of the system is never changed: a call can be using it.
        var device: AudioDeviceID?
        /// To see its level. It gives way to a recording, and never takes the microphone from one.
        var isPreview = false
    }

    /// Shared with the thread of the sound.
    private struct Hearing {
        var onSound: ((AVAudioPCMBuffer) -> Void)?
        var onSilence: ((Bool) -> Void)?
        var silence = SilenceWatch()
    }

    private let queue = DispatchQueue(label: "transcriptor.microphone", qos: .userInitiated)
    private let hearing = OSAllocatedUnfairLock(uncheckedState: Hearing())
    private var engine: AVAudioEngine?
    private var observer: NSObjectProtocol?
    private var source = Source()
    /// The one that is open.
    private var opened: AudioDeviceID?
    private var owner = 0
    private var isUsed = false

    /// - Parameter onSilence: in the thread of the sound; true when nothing arrives, and false when it comes back
    /// - Returns: what `stop` needs, so that the menu does not close the microphone of a recording
    @discardableResult
    func start(_ source: Source, onSilence: ((Bool) -> Void)? = nil, onSound: @escaping (AVAudioPCMBuffer) -> Void) async throws -> Int {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Int, Error>) in
            queue.async { [self] in
                guard !source.isPreview || !isUsed || self.source.isPreview else { return continuation.resume(throwing: CancellationError()) }
                (self.source, isUsed) = (source, true)
                owner += 1
                hearing.withLockUnchecked { $0 = Hearing(onSound: onSound, onSilence: onSilence) }
                do {
                    if needsToOpen { try open() }
                    continuation.resume(returning: owner)
                } catch {
                    release()
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    /// Changes the microphone without losing who hears it.
    func use(_ device: AudioDeviceID?) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async { [self] in
                defer { continuation.resume() }
                guard isUsed else { return }
                source.device = device
                if needsToOpen { openAgain() }
            }
        }
    }

    /// - Parameter owner: nil stops it whoever uses it
    func stop(_ owner: Int? = nil) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async { [self] in
                if owner == nil || owner == self.owner { release() }
                continuation.resume()
            }
        }
    }

    private func release() {
        isUsed = false
        hearing.withLockUnchecked { $0 = Hearing() }
        close()
    }

    private var wanted: AudioDeviceID { source.device ?? AudioDevices.defaultMicrophone() }

    private var needsToOpen: Bool { engine?.isRunning != true || opened != wanted }

    /// The one that was open is heard until this one is ready.
    ///
    /// It does not use the voice processing of macOS: it turns down the user when others speak, and `EchoCanceller` does not.
    private func open() throws {
        let device = wanted, engine = AVAudioEngine(), input = engine.inputNode
        if device != AudioDevices.defaultMicrophone() { try input.auAudioUnit.setDeviceID(device) }
        let hardware = input.outputFormat(forBus: 0)
        guard hardware.sampleRate > 0, hardware.channelCount > 0, input.inputFormat(forBus: 0).sampleRate > 0 else {
            throw RecordingError.audioEngineFailure(TXL.t("recording.mic.unavailable", "El micrófono no está disponible en este momento"))
        }
        let converter = MonoConverter()
        // Without a format, it takes the one that the microphone has now and never fails for a change of the last moment.
        input.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] buffer, _ in
            if let sound = converter.convert(buffer) { self?.hear(sound) }
        }
        engine.prepare()
        close()
        try engine.start()
        (self.engine, opened) = (engine, device)
        AppLogger.shared.log("Microphone open: \(Int(hardware.sampleRate)) Hz, \(hardware.channelCount) channels", category: .recording)
        // AirPods that arrive or a call that begins change the format, and macOS stops the engine.
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self, weak engine] _ in
            self?.queue.async { if let engine, self?.engine === engine, !engine.isRunning { self?.openAgain() } }
        }
    }

    private func hear(_ sound: AVAudioPCMBuffer) {
        var peak: Float = 0
        vDSP_maxmgv(sound.floatChannelData![0], 1, &peak, vDSP_Length(sound.frameLength))
        let (onSound, onSilence, notice) = hearing.withLockUnchecked { state in
            (state.onSound, state.onSilence, state.silence.hear(peak: peak, seconds: Double(sound.frameLength) / Self.format.sampleRate))
        }
        switch notice {
        case .retry: queue.async { [weak self] in self?.wakeUp() }
        case .silent: onSilence?(true)
        case .sound: onSilence?(false)
        case nil: break
        }
        onSound?(sound)
    }

    /// A microphone opened while macOS changes of device can stay mute.
    private func wakeUp() {
        guard isUsed else { return }
        AppLogger.shared.log("Only silence from the microphone: opening it again", level: .warning, category: .recording)
        openAgain()
    }

    private func openAgain(attempt: Int = 0) {
        let last = engine
        queue.asyncAfter(deadline: .now() + (attempt == 0 ? 0 : Self.reopenDelays[attempt - 1])) { [self] in
            // Somebody has opened it meanwhile.
            guard isUsed, engine === last else { return }
            do {
                try open()
                AppLogger.shared.log("Microphone opened again", category: .recording)
            } catch {
                AppLogger.shared.logError(error, context: "Microphone after a change", category: .recording)
                // The chosen one is no longer here: the one of the system goes on.
                source.device = nil
                if attempt < Self.reopenDelays.count { openAgain(attempt: attempt + 1) } else { hearing.withLockUnchecked { $0.onSilence }?(true) }
            }
        }
    }

    private func close() {
        guard engine != nil else { return }
        observer.map(NotificationCenter.default.removeObserver)
        (observer, opened) = (nil, nil)
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
    }
}

/// Tells a microphone that is off, whose sound is exactly zero, from a silence. It lasts more than the engine:
/// the sound can come back from another microphone.
struct SilenceWatch {
    enum Notice { case retry, silent, sound }

    private static let retryLimit: TimeInterval = 1.5
    private static let limit: TimeInterval = 4
    private var silence: TimeInterval = 0
    private var hasRetried = false
    private var isTold = false

    mutating func hear(peak: Float, seconds: TimeInterval) -> Notice? {
        guard peak == 0 else {
            let wasTold = isTold
            self = SilenceWatch()
            return wasTold ? .sound : nil
        }
        silence += seconds
        if !hasRetried, silence >= Self.retryLimit {
            hasRetried = true
            return .retry
        }
        if !isTold, silence >= Self.limit {
            isTold = true
            return .silent
        }
        return nil
    }
}

/// From what a microphone gives to one channel at 16 kHz.
///
/// macOS gives several channels with audio interfaces, and in a MacBook while a call uses it, without saying what each one is, and then `AVAudioConverter` gives silence. So the channels are joined here.
final class MonoConverter {
    /// A channel with less than this part of the loudest one has nothing plugged in.
    private static let quietShare: Float = 0.1
    private var converter: AVAudioConverter?

    func convert(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard buffer.frameLength > 0, let mono = joined(buffer) else { return nil }
        if converter?.inputFormat != mono.format { converter = AVAudioConverter(from: mono.format, to: MicrophoneCapture.format) }
        let ratio = MicrophoneCapture.format.sampleRate / mono.format.sampleRate
        guard let converter, let output = AVAudioPCMBuffer(
            pcmFormat: MicrophoneCapture.format, frameCapacity: AVAudioFrameCount((Double(mono.frameLength) * ratio).rounded(.up)) + 16) else { return nil }
        var isGiven = false
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            guard !isGiven else { status.pointee = .noDataNow; return nil }
            isGiven = true
            status.pointee = .haveData
            return mono
        }
        if let error { AppLogger.shared.logError(error, context: "Microphone conversion", category: .recording) }
        return error == nil && output.frameLength > 0 ? output : nil
    }

    private func joined(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let channels = buffer.floatChannelData, !buffer.format.isInterleaved || buffer.format.channelCount == 1,
              let format = AVAudioFormat(standardFormatWithSampleRate: buffer.format.sampleRate, channels: 1),
              let mono = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: buffer.frameLength), let output = mono.floatChannelData?[0] else { return nil }
        mono.frameLength = buffer.frameLength
        let count = vDSP_Length(buffer.frameLength)
        var heard = [0]
        if buffer.format.channelCount > 1 {
            let levels = (0..<Int(buffer.format.channelCount)).map { channel -> Float in
                var level: Float = 0
                vDSP_rmsqv(channels[channel], 1, &level, count)
                return level
            }
            let limit = (levels.max() ?? 0) * Self.quietShare
            heard = levels.indices.filter { levels[$0] >= limit }
        }
        vDSP_vclr(output, 1, count)
        for channel in heard { vDSP_vadd(output, 1, channels[channel], 1, output, 1, count) }
        var share = 1 / Float(heard.count)
        vDSP_vsmul(output, 1, &share, output, 1, count)
        return mono
    }
}

/// How loud a sound is, from 0 to 1. In decibels, as it is heard: a voice moves the bars and a quiet room does not.
enum AudioLevel {
    private static let quietest: Float = -58
    private static let loudest: Float = -6

    static func value(rms: Float) -> Float {
        let decibels = 20 * log10(max(rms, 0.000_01))
        return max(0, min(1, (decibels - quietest) / (loudest - quietest)))
    }

    /// The other way round.
    static func rms(of level: Float) -> Float {
        level <= 0 ? 0 : pow(10, (level * (loudest - quietest) + quietest) / 20)
    }

    static func value(of buffer: AVAudioPCMBuffer) -> Float { value(of: buffer.toFloatArray()) }

    static func value(of samples: [Float]) -> Float {
        var rms: Float = 0
        vDSP_rmsqv(samples, 1, &rms, vDSP_Length(samples.count))
        return value(rms: rms)
    }
}
