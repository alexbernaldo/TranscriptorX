import AVFoundation
import XCTest
@testable import TranscriptorNative

final class MeetingTracksTests: XCTestCase {
    private var workspace: JobWorkspace!
    private var recording: URL { workspace.file("meeting.wav") }

    override func setUpWithError() throws {
        workspace = try JobWorkspace()
    }

    override func tearDown() {
        workspace.remove()
    }

    /// The mix and both tracks last the same after a pause, a stalled microphone and a silent Mac.
    func testTheThreeTracksLastTheSame() throws {
        let writer = try MeetingTracks.Writer(url: MeetingTracks.url(beside: recording), sampleRate: 16_000)
        var mix: [Float] = []
        let mixer = MeetingAudioMixer(
            maxSystemBacklog: 8000, onTracks: { writer.append(microphone: $0, system: $1) }, output: { mix += $0 })
        // Both at once.
        mixer.appendSystem([Float](repeating: 0.2, count: 4000))
        mixer.appendMicrophone(own(4000))
        // The microphone changes and stops for a while.
        for _ in 0..<10 { mixer.appendSystem([Float](repeating: 0.2, count: 1600)) }
        // Pause.
        mixer.discardPendingSystemAudio()
        // The Mac is silent.
        mixer.appendMicrophone(own(3000))
        writer.finish()
        try write(mix, to: recording)

        let tracks = try XCTUnwrap(try MeetingTracks.split(beside: recording, into: workspace))
        let microphone = try AudioLoader.samples(from: tracks.microphone)
        let system = try AudioLoader.samples(from: tracks.system)
        XCTAssertEqual(mix.count, 4000 + 8000 + 3000)
        XCTAssertEqual(microphone.count, mix.count)
        XCTAssertEqual(system.count, mix.count)
        for index in [100, 6000, 14_000] {
            XCTAssertEqual(microphone[index] + system[index], mix[index], accuracy: 0.03)
        }
        XCTAssertEqual(microphone[6000], 0, accuracy: 0.03)
        XCTAssertEqual(system[14_000], 0, accuracy: 0.001)
    }

    /// Nothing like the constant sound of the Mac, which would be taken for its echo.
    private func own(_ count: Int) -> [Float] { (0..<count).map { $0 % 2 == 0 ? 0.1 : -0.1 } }

    func testRecordingsWithoutUsableTracksUseTheMix() throws {
        try write([Float](repeating: 0.1, count: 64_000), to: recording)
        XCTAssertNil(try MeetingTracks.split(beside: recording, into: workspace))
        let writer = try MeetingTracks.Writer(url: MeetingTracks.url(beside: recording), sampleRate: 16_000)
        writer.append(microphone: [0, 0], system: [0, 0])
        writer.finish()
        XCTAssertNil(try MeetingTracks.split(beside: recording, into: workspace), "too short")
        try Data("damaged".utf8).write(to: MeetingTracks.url(beside: recording))
        XCTAssertThrowsError(try MeetingTracks.split(beside: recording, into: workspace)) { XCTAssertTrue($0 is MeetingTracks.Unreadable) }
    }

    func testCompanionsFollowTheRecording() throws {
        let moved = workspace.file("pending_1.wav")
        try Data().write(to: MeetingTracks.url(beside: recording))
        try Data().write(to: RecordingCompanions.energy(of: recording))
        RecordingCompanions.move(from: recording, to: moved)
        XCTAssertFalse(exists(MeetingTracks.url(beside: recording)))
        XCTAssertTrue(exists(MeetingTracks.url(beside: moved)))
        XCTAssertTrue(RecordingCompanions.isCompanion(MeetingTracks.url(beside: moved)))
        XCTAssertFalse(RecordingCompanions.isCompanion(moved))
        RecordingCompanions.remove(of: moved)
        XCTAssertFalse(exists(MeetingTracks.url(beside: moved)))
        XCTAssertFalse(exists(RecordingCompanions.energy(of: moved)))
    }

    func testOldCompanionsAreRemovedUnlessTheRecordingWaits() throws {
        let waiting = workspace.file("waiting.wav")
        try Data().write(to: recording)
        for file in [recording, waiting] { try Data().write(to: MeetingTracks.url(beside: file)) }
        RecordingCompanions.removeLeftovers(in: workspace.folder, keeping: [waiting])
        XCTAssertTrue(exists(MeetingTracks.url(beside: recording)), "from today")
        RecordingCompanions.removeLeftovers(in: workspace.folder, keeping: [waiting], now: Date().addingTimeInterval(2 * 24 * 3600))
        XCTAssertFalse(exists(MeetingTracks.url(beside: recording)))
        XCTAssertTrue(exists(MeetingTracks.url(beside: waiting)))
        XCTAssertTrue(exists(recording), "recordings are never removed")
    }

    /// A recording cut by a crash says that it is empty.
    func testRepairsAnUnfinishedRecording() throws {
        try write([Float](repeating: 0.1, count: 16_000), to: recording)
        XCTAssertFalse(try UnfinishedWAV.repair(recording), "a finished file is left alone")
        var data = try Data(contentsOf: recording)
        let size = try XCTUnwrap(data.range(of: Data("data".utf8))).upperBound
        data.replaceSubrange(size..<size + 4, with: [0, 0, 0, 0])
        try data.write(to: recording)
        XCTAssertFalse(AudioLoader.canDecode(recording))
        XCTAssertTrue(try UnfinishedWAV.repair(recording))
        XCTAssertEqual(try AVAudioFile(forReading: recording).length, 16_000)
    }

    private func exists(_ file: URL) -> Bool { FileManager.default.fileExists(atPath: file.path) }

    private func write(_ samples: [Float], to file: URL) throws {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16_000, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
        ]
        let audio = try AVAudioFile(forWriting: file, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: AVAudioFrameCount(samples.count)))
        buffer.frameLength = buffer.frameCapacity
        for (index, sample) in samples.enumerated() { buffer.floatChannelData?[0][index] = sample }
        try audio.write(from: buffer)
    }
}
