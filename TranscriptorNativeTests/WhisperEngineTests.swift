import XCTest
@testable import TranscriptorNative

final class WhisperEngineTests: XCTestCase {
    private func token(_ text: String, _ start: TimeInterval, _ end: TimeInterval, _ probability: Float = 0.9) -> WhisperToken {
        WhisperToken(bytes: Array(text.utf8), start: start, end: end, probability: probability)
    }

    func testJoinsTokensInWordsAndKeepsTheLeastSureOne() {
        let words = WhisperEngine.words(from: [[
            token(" ¿", 0, 0.1, 0.2), token("Qu", 0.1, 0.2, 0.8), token("é", 0.2, 0.3, 0.7), token(" tal", 0.3, 0.6), token("?", 0.6, 0.7, 0.1),
        ]], duration: 10)
        XCTAssertEqual(words.map(\.text), ["¿Qué", "tal?"])
        XCTAssertEqual(words.map(\.confidence), [0.7, 0.9])
        XCTAssertEqual(words[0].start, 0)
        XCTAssertEqual(words[1].end, 0.7)
    }

    func testJoinsALetterSplitInTwoTokens() {
        let accent = Array("ó".utf8)
        let words = WhisperEngine.words(from: [[
            token(" canci", 0, 0.4),
            WhisperToken(bytes: [accent[0]], start: 0.4, end: 0.5, probability: 0.6),
            WhisperToken(bytes: [accent[1]], start: 0.5, end: 0.6, probability: 0.5),
            token("n", 0.6, 0.7),
        ]], duration: 10)
        XCTAssertEqual(words.map(\.text), ["canción"])
        XCTAssertEqual(words[0].confidence, 0.5)
    }

    func testSplitsLanguagesWithoutSpaces() {
        let words = WhisperEngine.words(from: [[token("今日", 0, 0.5), token("は", 0.5, 0.7), token("。", 0.7, 0.8)]], duration: 10)
        XCTAssertEqual(words.map(\.text), ["今日", "は。"])
    }

    func testASegmentStartsAWordAndTimesStayInsideTheAudio() {
        let words = WhisperEngine.words(from: [[token("Hola", 0, 1)], [token("adiós", 1.5, 9)]], duration: 2)
        XCTAssertEqual(words.map(\.text), ["Hola", "adiós"])
        XCTAssertEqual(words[1].end, 2)
    }

    // MARK: - Blocks

    func testBlocksLeaveOutLongSilencesAndJoinShortPauses() {
        let samples = [Float](repeating: 0.1, count: 100 * 100)
        let blocks = SpeechBlockPlanner.blocks(
            samples, speech: [.init(start: 1, end: 5), .init(start: 6, end: 9), .init(start: 40, end: 45)], sampleRate: 100, maxSeconds: 30)
        XCTAssertEqual(blocks, [70..<930, 3970..<4530])
    }

    func testBlocksOfSpeechNeverPassTheLimit() {
        let samples = [Float](repeating: 0.1, count: 200 * 100)
        let speech = [TimeSpan(start: 0, end: 80), TimeSpan(start: 81, end: 100), TimeSpan(start: 102, end: 120)]
        let blocks = SpeechBlockPlanner.blocks(samples, speech: speech, sampleRate: 100, maxSeconds: 30)
        XCTAssertTrue(blocks.allSatisfy { $0.count <= 3000 })
        XCTAssertTrue(zip(blocks, blocks.dropFirst()).allSatisfy { $0.upperBound <= $1.lowerBound })
        XCTAssertEqual(blocks.first?.lowerBound, 0)
        XCTAssertEqual(blocks.last?.upperBound, 12030)
    }

    // MARK: - With a model

    /// `TX_CANCEL=<model>` and `TX_AUDIO`: a long file stops in less than a second.
    func testCancellingStopsWithinASecond() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let modelId = environment["TX_CANCEL"], let path = environment["TX_AUDIO"] else { throw XCTSkip("needs TX_CANCEL and TX_AUDIO") }
        let file = URL(fileURLWithPath: path)
        let audio = PreparedAudio(url: file, samples: try AudioLoader.samples(from: file))
        try await WhisperEngine.shared.prepare(modelId)
        let work = Task {
            try await WhisperEngine.shared.transcribe(audio, modelId: modelId, settings: .default, onProgress: { _ in })
        }
        try await Task.sleep(for: .seconds(6))
        let start = Date()
        work.cancel()
        do {
            _ = try await work.value
            XCTFail("It should have stopped")
        } catch {
            XCTAssertTrue(error is CancellationError, "\(error)")
        }
        let seconds = Date().timeIntervalSince(start)
        XCTAssertLessThan(seconds, 1)
        if let output = environment["TX_OUTPUT"] { try "cancelled in \(seconds) s".write(toFile: output, atomically: true, encoding: .utf8) }
    }

    /// `TX_REUSE=<models>` and `TX_AUDIO`: language of the file and time of two transcriptions in a row.
    func testTheSecondJobDoesNotLoadTheModelAgain() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let models = environment["TX_REUSE"], let path = environment["TX_AUDIO"] else { throw XCTSkip("needs TX_REUSE and TX_AUDIO") }
        let file = URL(fileURLWithPath: path)
        let samples = try AudioLoader.samples(from: file).prefix(10 * AudioLoader.speechSampleRate)
        let audio = PreparedAudio(url: file, samples: Array(samples))
        var report = ""
        for modelId in models.components(separatedBy: ",") {
            func timed(_ work: () async throws -> String) async throws -> String {
                let start = Date()
                let text = try await work()
                return String(format: "%.2f s  %@\n", Date().timeIntervalSince(start), text)
            }
            await WhisperEngine.shared.cleanup()
            report += modelId + "\n"
            for _ in 0..<2 {
                report += try await timed { "language: " + (try await WhisperEngine.shared.detectLanguage(file: file, modelId: modelId) ?? "nil") }
            }
            await WhisperEngine.shared.cleanup()
            for _ in 0..<2 {
                report += try await timed {
                    try await WhisperEngine.shared.transcribe(
                        audio, modelId: modelId, settings: .default, onProgress: { _ in }).plainText
                }
            }
        }
        if let output = environment["TX_OUTPUT"] { try report.write(toFile: output, atomically: true, encoding: .utf8) }
    }
}
