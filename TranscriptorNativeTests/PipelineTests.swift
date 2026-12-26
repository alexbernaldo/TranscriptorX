import XCTest
@testable import TranscriptorNative

final class PipelineTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("pipeline-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: - Temporary files

    func testLeftoversOfMoreThanADayAreRemoved() throws {
        let workspace = try JobWorkspace(in: folder)
        try Data("x".utf8).write(to: workspace.file("a.wav"))
        let old = folder.appendingPathComponent("AudioEngine-1")
        let foreign = folder.appendingPathComponent("other-app")
        for url in [old, foreign] {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -90_000)], ofItemAtPath: url.path)
        }
        JobWorkspace.removeLeftovers(in: folder)
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: foreign.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: workspace.folder.path))
        workspace.remove()
        XCTAssertFalse(FileManager.default.fileExists(atPath: workspace.folder.path))
    }

    // MARK: - Segments

    func testNoSegmentIsLostAtTheEnd() async throws {
        let lock = NSLock()
        var groups: [[String]] = []
        let batcher = SegmentBatcher(interval: 0.05) { group in lock.withLock { groups.append(group.map(\.text)) } }
        for index in 0..<100 { batcher.add(.init(startTime: 0, endTime: 1, text: "\(index)")) }
        try await Task.sleep(for: .milliseconds(300))
        batcher.add(.init(startTime: 0, endTime: 1, text: "last"))
        let rest = batcher.drain().map(\.text)
        try await Task.sleep(for: .milliseconds(150))
        let delivered = lock.withLock { groups }
        XCTAssertEqual(delivered.flatMap { $0 } + rest, (0..<100).map(String.init) + ["last"])
        XCTAssertEqual(delivered.count, 1)
        XCTAssertEqual(rest, ["last"])
    }

    // MARK: - Audio

    func testTheVoiceIsIsolatedBeforeReducingTheNoise() {
        var settings = TranscriptionSettings.default
        XCTAssertEqual(AudioPreprocessor.filters(in: settings), [])
        settings.normalize = true
        settings.deepfilter = true
        settings.isolateVoice = true
        XCTAssertEqual(AudioPreprocessor.filters(in: settings), [.isolateVoice, .reduceNoise, .evenVolume])
    }

    func testAnUsualFileNeedsNoTemporaryFile() async throws {
        let file = try tone(seconds: 1)
        let workspace = try JobWorkspace(in: folder)
        let audio = try await AudioPreprocessor.prepare(file, settings: .default, in: workspace)
        XCTAssertEqual(audio.url, file)
        XCTAssertEqual(Double(audio.samples.count), 16_000, accuracy: 200)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: workspace.folder.path), [])
    }

    func testTheNoiseFilterWorks() async throws {
        let workspace = try JobWorkspace(in: folder)
        var settings = TranscriptionSettings.default
        settings.deepfilter = true
        let audio = try await AudioPreprocessor.prepare(try tone(seconds: 2), settings: settings, in: workspace)
        XCTAssertEqual(audio.failedFilters, [])
        XCTAssertEqual(audio.url.deletingLastPathComponent().lastPathComponent, "denoised")
        XCTAssertEqual(Double(audio.samples.count), 32_000, accuracy: 1000)
    }

    // MARK: - With models and tools

    /// `TX_JOBS=<folder with webm or mkv>`: ten jobs, one cancelled and one with a damaged file, leave nothing behind.
    func testTenJobsLeaveNoTemporaryFiles() async throws {
        guard let path = ProcessInfo.processInfo.environment["TX_JOBS"] else { throw XCTSkip("needs TX_JOBS") }
        let file = URL(fileURLWithPath: path)
        let damaged = folder.appendingPathComponent("damaged.webm")
        try Data(repeating: 7, count: 5000).write(to: damaged)
        func leftovers() throws -> Set<String> {
            Set(try FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path).filter { $0.hasPrefix("transcriptor_") })
        }
        let before = try leftovers()
        var settings = TranscriptionSettings.default
        settings.deepfilter = true
        var ends: [String] = []
        for number in 0..<10 {
            let work = Task { [settings] in
                try await TranscriptionService.shared.transcribe(
                    file: number == 3 ? damaged : file, modelId: ModelEngineSettings.fastModelId, settings: settings, onProgress: { _ in })
            }
            if number == 6 {
                try await Task.sleep(for: .milliseconds(200))
                work.cancel()
            }
            switch await work.result {
            case .success(let result): ends.append(result.plainText.isEmpty ? "empty" : "text")
            case .failure(let error): ends.append(error is CancellationError ? "cancelled" : "failed")
            }
        }
        XCTAssertEqual(ends, (0..<10).map { $0 == 3 ? "failed" : $0 == 6 ? "cancelled" : "text" })
        XCTAssertEqual(try leftovers(), before)
    }

    /// `TX_LINK=<address>`: the audio arrives as the site has it.
    func testDownloadsALinkWithoutConvertingIt() async throws {
        guard let link = ProcessInfo.processInfo.environment["TX_LINK"] else { throw XCTSkip("needs TX_LINK") }
        let downloaded = await URLTranscriptionService.shared.downloadAudio(of: link)
        let file = try XCTUnwrap(downloaded).file
        XCTAssertNotNil(downloaded?.title)
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertEqual(file.pathExtension, "m4a")
        XCTAssertFalse(try AudioLoader.samples(from: file).isEmpty)
    }

    /// 16-bit mono WAV at 16 kHz.
    private func tone(seconds: Int) throws -> URL {
        let samples = (0..<(seconds * 16_000)).map { Int16(8000 * sin(Double($0) * 0.17)) }
        let body = samples.withUnsafeBytes { Data($0) }
        func bytes<T: FixedWidthInteger>(_ value: T) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
        var data = Data("RIFF".utf8) + bytes(UInt32(36 + body.count)) + Data("WAVEfmt ".utf8) + bytes(UInt32(16))
        data += bytes(UInt16(1)) + bytes(UInt16(1)) + bytes(UInt32(16_000)) + bytes(UInt32(32_000)) + bytes(UInt16(2)) + bytes(UInt16(16))
        data += Data("data".utf8) + bytes(UInt32(body.count)) + body
        let url = folder.appendingPathComponent("tone.wav")
        try data.write(to: url)
        return url
    }
}
