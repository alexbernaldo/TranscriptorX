import AVFoundation
import XCTest
@testable import TranscriptorNative

final class VoiceIsolatorTests: XCTestCase {
    /// The windows of a signal, blended, give the same signal.
    func testBlendingTheWindowsKeepsTheSignal() {
        let signal = (0..<1000).map { Float(sin(Double($0) * 0.1)) }
        var blender = WindowBlender(windowLength: 200, hopLength: 150)
        var result: [Float] = []
        for start in stride(from: 0, to: signal.count, by: 150) {
            let part = Array(signal[start..<min(start + 200, signal.count)])
            let isLast = start + 200 >= signal.count
            result += blender.add(part + [Float](repeating: 0, count: 200 - part.count), isLast: isLast).prefix(signal.count - start)
            if isLast { break }
        }
        XCTAssertEqual(result.count, signal.count)
        XCTAssertLessThan(zip(result, signal).map { abs($0 - $1) }.max() ?? 1, 1e-5)
    }

    /// Where two windows disagree, the change is gradual.
    func testAWindowFadesIntoTheNext() {
        var blender = WindowBlender(windowLength: 8, hopLength: 4)
        XCTAssertEqual(blender.add([Float](repeating: 0, count: 8), isLast: false), [0, 0, 0, 0])
        let joined = blender.add([Float](repeating: 1, count: 8), isLast: true)
        XCTAssertEqual(joined, [0.2, 0.4, 0.6, 0.8, 1, 1, 1, 1])
    }

    /// The filters need their own format, whatever the channels of the file.
    func testConvertsAnyNumberOfChannels() async throws {
        let workspace = try JobWorkspace()
        defer { workspace.remove() }
        for channels in [1, 2, 4] as [AVAudioChannelCount] {
            let file = workspace.file("source\(channels).wav")
            try Self.writeTone(to: file, channels: channels)
            for target in [AudioPreprocessor.Format.voiceIsolation, .noiseReduction, .speech] {
                let output = try await AudioPreprocessor.convert(
                    file, to: target, name: "\(channels)-\(target.sampleRate)", in: workspace)
                let audio = try AVAudioFile(forReading: output)
                XCTAssertEqual(Int(audio.fileFormat.channelCount), target.channels)
                XCTAssertEqual(Int(audio.fileFormat.sampleRate), target.sampleRate)
                XCTAssertEqual(Double(audio.length) / audio.fileFormat.sampleRate, 1, accuracy: 0.05)
            }
        }
    }

    private static func writeTone(to file: URL, channels: AVAudioChannelCount) throws {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: channels,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
        ]
        let audio = try AVAudioFile(forWriting: file, settings: settings)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: 44_100))
        buffer.frameLength = buffer.frameCapacity
        for channel in 0..<Int(channels) {
            for frame in 0..<44_100 { buffer.floatChannelData?[channel][frame] = Float(sin(Double(frame) * 0.06)) * 0.3 }
        }
        try audio.write(from: buffer)
    }

    func testChecksWhatItDownloads() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data("abc".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertEqual(
            try RemoteModel.sha256(of: file), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    /// `TX_VOICE=1` downloads the model with the app's own code (421 MB) if it is missing.
    func testDownloadsTheModelAndIsolatesAVoice() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["TX_VOICE"] == "1", let path = environment["TX_AUDIO"] else { throw XCTSkip("needs TX_VOICE and TX_AUDIO") }
        let lock = NSLock()
        var phases: [String] = []
        let workspace = try JobWorkspace()
        defer { workspace.remove() }
        var settings = TranscriptionSettings.default
        settings.isolateVoice = true
        let start = Date()
        let audio = try await AudioPreprocessor.prepare(URL(fileURLWithPath: path), settings: settings, in: workspace) { phase in
            lock.withLock { if phases.last != phase.measurementName { phases.append(phase.measurementName) } }
        }
        XCTAssertEqual(audio.failedFilters, [])
        XCTAssertTrue(VoiceIsolationModel.isDownloaded)
        if let output = environment["TX_OUTPUT"] {
            try "\(Date().timeIntervalSince(start)) s, \(lock.withLock { phases })".write(toFile: output, atomically: true, encoding: .utf8)
        }
    }
}
