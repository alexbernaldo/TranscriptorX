import Foundation
import Accelerate
import Darwin
import CoreMedia

/// Real-time meeting audio mixer that combines microphone and system audio.
///
/// Microphone input acts as the master clock. If system audio lags behind,
/// missing samples are padded with silence. If system audio accumulates beyond
/// `maxSystemBacklog` (e.g. microphone stalled or switching devices), excess
/// system audio is emitted with microphone silence to bound latency.
///
/// Mixed output is passed through a soft limiter:
/// ```
/// x = mic + sys
/// y = abs(x) <= 0.9 ? x : (x < 0 ? -1.0 : 1.0) * (0.9 + 0.1 * tanh((abs(x) - 0.9) / 0.1))
/// ```
///
/// Also tracks RMS energy per 100 ms frame (1600 samples at 16 kHz) for each stream
/// using Accelerate's `vDSP_rmsqv`, enabling downstream speaker diarization and
/// microphone/system energy separation.
public final class MeetingAudioMixer: @unchecked Sendable {

    public struct EnergyFrame: Codable, Equatable, Sendable {
        public let mic: Float
        public let system: Float

        public init(mic: Float, system: Float) {
            self.mic = mic
            self.system = system
        }
    }

    public struct EnergyProfile: Codable, Equatable, Sendable {
        public let frameSeconds: Double
        public let frames: [EnergyFrame]

        public init(frameSeconds: Double = 0.1, frames: [EnergyFrame]) {
            self.frameSeconds = frameSeconds
            self.frames = frames
        }
    }

    // MARK: - Configuration

    public let sampleRate: Double
    public let maxSystemBacklog: Int
    public let energyWindowSize: Int
    private let output: ([Float]) -> Void
    /// The microphone and the system of each output, sample by sample, before mixing them.
    private let onTracks: ((_ microphone: [Float], _ system: [Float]) -> Void)?
    /// The same without the echo in the microphone, for the live text.
    private let onVoices: ((_ microphone: [Float], _ system: [Float]) -> Void)?
    /// Used while `emitLock` is held.
    private let echo: EchoCanceller?

    // MARK: - State

    private let lock = NSLock()
    private let emitLock = NSLock()
    private let energyLock = NSLock()

    private var systemFIFO: [Float] = []
    private var micAccumulator: [Float] = []
    private var sysAccumulator: [Float] = []
    private var _energy: [EnergyFrame] = []

    public private(set) var energy: [EnergyFrame] {
        get {
            energyLock.lock()
            defer { energyLock.unlock() }
            return _energy
        }
        set {
            energyLock.lock()
            defer { energyLock.unlock() }
            _energy = newValue
        }
    }

    // MARK: - Init

    init(
        sampleRate: Double = 16000,
        maxSystemBacklog: Int = 8000,
        echo: EchoCanceller? = nil,
        onTracks: ((_ microphone: [Float], _ system: [Float]) -> Void)? = nil,
        onVoices: ((_ microphone: [Float], _ system: [Float]) -> Void)? = nil,
        output: @escaping ([Float]) -> Void
    ) {
        self.sampleRate = sampleRate
        self.maxSystemBacklog = maxSystemBacklog
        self.energyWindowSize = max(1, Int(sampleRate * 0.1))
        self.echo = echo
        self.onTracks = onTracks
        self.onVoices = onVoices
        self.output = output
    }

    /// Monotonic presentation time calculation for audio buffers.
    public static func presentationTime(samplesWritten: Int64, sampleRate: Double = 16000) -> CMTime {
        CMTime(value: samplesWritten, timescale: CMTimeScale(sampleRate))
    }

    // MARK: - Public Audio Ingestion

    /// Appends microphone audio. Acts as the master clock for mixing.
    ///
    /// Pulls `samples.count` from the system FIFO (padding with silence if fewer
    /// samples are available), applies the soft limiter, emits to `output`, and
    /// feeds energy tracking.
    public func appendMicrophone(_ samples: [Float]) {
        guard !samples.isEmpty else { return }

        lock.lock()
        let needed = samples.count
        let available = systemFIFO.count

        var sysChunk: [Float]
        if available >= needed {
            sysChunk = Array(systemFIFO.prefix(needed))
            systemFIFO.removeFirst(needed)
        } else {
            sysChunk = systemFIFO
            systemFIFO.removeAll(keepingCapacity: true)
            let paddingCount = needed - available
            sysChunk.append(contentsOf: repeatElement(Float(0.0), count: paddingCount))
        }

        // Taken before letting go of the state, so the outputs keep their order.
        emitLock.lock()
        lock.unlock()
        emit(microphone: samples, system: sysChunk)
        emitLock.unlock()
    }

    /// Without echo, and with both voices together. `emitLock` is held.
    private func emit(microphone: [Float], system: [Float]) {
        guard let echo else { return send(.init(clean: microphone, microphone: microphone, system: system)) }
        send(echo.process(microphone: microphone, system: system))
    }

    private func send(_ sound: EchoCanceller.Output) {
        guard !sound.clean.isEmpty else { return }
        energyLock.lock()
        accumulateEnergyLocked(mic: sound.clean, sys: sound.system)
        energyLock.unlock()
        onTracks?(sound.microphone, sound.system)
        onVoices?(sound.clean, sound.system)
        output(zip(sound.clean, sound.system).map { Self.softLimit($0 + $1) })
    }

    /// Gives what the echo canceller still has. After this, nothing more is recorded.
    func finish() {
        emitLock.lock()
        defer { emitLock.unlock() }
        if let echo { send(echo.flush()) }
    }

    var isInHeadphones: Bool {
        get { emitLock.withLock { echo?.isBypassed ?? true } }
        set { emitLock.withLock { echo?.isBypassed = newValue } }
    }

    /// How much quieter the echo is, in decibels.
    var echoReduction: Double? {
        emitLock.withLock { echo.flatMap { $0.after > 0 && $0.before > 0 ? 10 * log10($0.before / $0.after) : nil } }
    }

    /// Appends system audio to the system FIFO.
    ///
    /// If the backlog exceeds `maxSystemBacklog`, the oldest excess samples are
    /// dequeued, mixed with microphone silence (0.0), emitted to `output`, and
    /// fed to energy tracking.
    public func appendSystem(_ samples: [Float]) {
        guard !samples.isEmpty else { return }

        lock.lock()
        systemFIFO.append(contentsOf: samples)

        let excessCount = systemFIFO.count - maxSystemBacklog
        guard excessCount > 0 else {
            lock.unlock()
            return
        }
        let excessSys = Array(systemFIFO.prefix(excessCount))
        systemFIFO.removeFirst(excessCount)

        let excessMic = [Float](repeating: 0.0, count: excessCount)

        emitLock.lock()
        lock.unlock()
        emit(microphone: excessMic, system: excessSys)
        emitLock.unlock()
    }

    /// Drops system audio not yet mixed, for pause and resume.
    ///
    /// Keeps the energy profile and its accumulators: they only hold samples already
    /// emitted to the recording, so frames stay aligned with the written audio.
    public func discardPendingSystemAudio() {
        lock.lock()
        systemFIFO.removeAll(keepingCapacity: true)
        lock.unlock()
    }

    /// Resets the mixer state, clearing system FIFO, energy accumulators, and energy profile.
    public func reset() {
        lock.lock()
        systemFIFO.removeAll(keepingCapacity: true)
        lock.unlock()
        energyLock.lock()
        micAccumulator.removeAll(keepingCapacity: true)
        sysAccumulator.removeAll(keepingCapacity: true)
        _energy.removeAll(keepingCapacity: true)
        energyLock.unlock()
    }

    /// Encodes energy profile to JSON data formatted as `{"frameSeconds": 0.1, "frames": [...]}`.
    public func energyProfileData() throws -> Data {
        let currentFrames = energy
        let profile = EnergyProfile(frameSeconds: 0.1, frames: currentFrames)
        let encoder = JSONEncoder()
        return try encoder.encode(profile)
    }

    // MARK: - Private Helpers

    /// Soft limiter:
    /// x = mic + sys
    /// y = abs(x) <= 0.9 ? x : (x < 0 ? -1.0 : 1.0) * (0.9 + 0.1 * tanh((abs(x) - 0.9) / 0.1))
    @inline(__always)
    private static func softLimit(_ x: Float) -> Float {
        guard !x.isNaN else { return 0.0 }
        let ax = abs(x)
        if ax <= 0.9 {
            return x
        }
        let sign: Float = x < 0 ? -1.0 : 1.0
        let compressed = Float(0.9 + 0.1 * Darwin.tanh(Double(ax - 0.9) / 0.1))
        return sign * min(compressed, Float(1.0).nextDown)
    }

    /// Internal accumulator for energy calculation. Must be called while holding `lock`.
    private func accumulateEnergyLocked(mic: [Float], sys: [Float]) {
        micAccumulator.append(contentsOf: mic)
        sysAccumulator.append(contentsOf: sys)

        while micAccumulator.count >= energyWindowSize {
            var micRMS: Float = 0
            micAccumulator.withUnsafeBufferPointer { ptr in
                if let base = ptr.baseAddress {
                    vDSP_rmsqv(base, 1, &micRMS, vDSP_Length(energyWindowSize))
                }
            }

            var sysRMS: Float = 0
            sysAccumulator.withUnsafeBufferPointer { ptr in
                if let base = ptr.baseAddress {
                    vDSP_rmsqv(base, 1, &sysRMS, vDSP_Length(energyWindowSize))
                }
            }

            _energy.append(EnergyFrame(mic: micRMS, system: sysRMS))

            micAccumulator.removeFirst(energyWindowSize)
            sysAccumulator.removeFirst(energyWindowSize)
        }
    }
}

public typealias EnergyFrame = MeetingAudioMixer.EnergyFrame
public typealias EnergyProfile = MeetingAudioMixer.EnergyProfile

public enum MeetingSpeakerLabeler {
    public static func meSpeaker(
        segments: [TranscriptionSegment],
        frames: [MeetingAudioMixer.EnergyFrame],
        frameSeconds: Double = 0.1
    ) -> Int? {
        guard frameSeconds > 0, !frames.isEmpty, !segments.isEmpty else { return nil }

        var speakerFrames: [Int: Set<Int>] = [:]

        for segment in segments {
            guard let speaker = segment.speaker else { continue }
            guard segment.endTime > segment.startTime else { continue }
            let startIdx = max(0, Int(floor((segment.startTime + 1e-5) / frameSeconds)))
            let endIdx = min(frames.count, Int(ceil((segment.endTime - 1e-5) / frameSeconds)))
            let safeEnd = max(startIdx + 1, endIdx)
            for idx in startIdx..<min(frames.count, safeEnd) {
                speakerFrames[speaker, default: []].insert(idx)
            }
        }

        var speakerRatios: [(speaker: Int, ratio: Double)] = []
        for (speaker, indices) in speakerFrames {
            guard !indices.isEmpty else { continue }
            var micDominantCount = 0
            for idx in indices where idx < frames.count {
                let frame = frames[idx]
                if frame.mic > 0.01 && frame.mic > 1.5 * frame.system {
                    micDominantCount += 1
                }
            }
            let ratio = Double(micDominantCount) / Double(indices.count)
            speakerRatios.append((speaker: speaker, ratio: ratio))
        }

        guard !speakerRatios.isEmpty else { return nil }
        speakerRatios.sort { $0.ratio > $1.ratio }

        let best = speakerRatios[0]
        guard best.ratio >= (0.6 - 1e-6) else { return nil }

        if speakerRatios.count >= 2 {
            let second = speakerRatios[1]
            guard (best.ratio - second.ratio) >= (0.2 - 1e-6) else { return nil }
        }

        return best.speaker
    }
}
