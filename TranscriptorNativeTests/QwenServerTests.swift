import XCTest
@testable import TranscriptorNative

final class QwenServerTests: XCTestCase {
    // MARK: Answers

    func testReadsAnAnswerAndItsErrors() throws {
        func text(_ json: String, _ status: Int = 200) throws -> String { try QwenServer.text(of: Data(json.utf8), status: status) }
        XCTAssertEqual(try text(#"{"choices":[{"message":{"role":"assistant","content":"\n Hola. "}}]}"#), "Hola.")
        XCTAssertThrowsError(try text(#"{"choices":[{"message":{"content":""}}]}"#))
        XCTAssertThrowsError(try text(#"{"error":{"code":"context_length_exceeded"}}"#, 400)) { XCTAssertEqual($0 as? QwenServer.Failure, .textTooLong) }
        XCTAssertThrowsError(try text("", 500)) { XCTAssertEqual($0 as? QwenServer.Failure, .refused(500)) }
    }

    func testOnlyThisMacCanReachIt() throws {
        let data = try QwenServer.settings(model: URL(fileURLWithPath: "/tmp/model"), port: 5_000, key: "secret")
        let settings = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(settings["private"] as? Bool, true)
        XCTAssertEqual(settings["local"] as? Bool, true)
        XCTAssertEqual(settings["api_key"] as? String, "secret")
        XCTAssertEqual(settings["disk_cache"] as? String, "0", "nothing of the user is written")
        XCTAssertGreaterThan(try QwenServer.freePort(), 1_023)
    }

    func testWithoutItsProgramItSaysSo() async {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let server = QwenServer(program: folder.appendingPathComponent("nothing"), model: folder, home: folder)
        do {
            _ = try await server.answer(system: "a", user: "b", temperature: 0)
            XCTFail("there is no program")
        } catch { XCTAssertEqual(error as? QwenServer.Failure, .missingProgram) }
    }

    /// A program that closes at once is not waited for.
    func testAProgramThatClosesIsAnError() async {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let server = QwenServer(program: URL(fileURLWithPath: "/usr/bin/true"), model: folder, home: folder)
        let begin = Date()
        do {
            _ = try await server.answer(system: "a", user: "b", temperature: 0)
            XCTFail("it is closed")
        } catch { XCTAssertNotNil(error) }
        XCTAssertLessThan(Date().timeIntervalSince(begin), 10)
    }

    // MARK: Turns

    @MainActor
    private final class Mac {
        var speech: ModelTurns.Wait?
        var isHot = false
        var released = 0
        lazy var turns = ModelTurns(speechWork: { [unowned self] in speech }, isHot: { [unowned self] in MainActor.assumeIsolated { isHot } },
                                    makeRoom: {}, releaseAI: { [unowned self] in released += 1 })
    }

    @MainActor
    func testTheAIWaitsForTheTranscription() async throws {
        let mac = Mac()
        mac.speech = .transcription
        let answer = Task { try await mac.turns.whileItIsTheTurnOfTheAI { "done" } }
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(mac.turns.waiting, .transcription)
        XCTAssertFalse(mac.turns.isAIWorking)
        mac.speech = nil
        let text = try await answer.value
        XCTAssertEqual(text, "done")
        XCTAssertNil(mac.turns.waiting)
    }

    @MainActor
    func testATranscriptionWaitsForTheAnswerAndGoesBeforeTheNext() async throws {
        let mac = Mac()
        let first = Task { try await mac.turns.whileItIsTheTurnOfTheAI { try await Task.sleep(for: .milliseconds(400)) } }
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(mac.turns.isAIWorking)
        let job = Task {
            await mac.turns.beforeTranscribing()
            mac.speech = .transcription
            return mac.turns.isAIWorking
        }
        try await Task.sleep(for: .milliseconds(50))
        let second = Task { try await mac.turns.whileItIsTheTurnOfTheAI {} }
        _ = try await first.value
        let isWorking = await job.value
        XCTAssertFalse(isWorking)
        XCTAssertEqual(mac.released, 1, "its memory is for the transcription")
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(mac.turns.waiting, .transcription)
        mac.speech = nil
        try await second.value
    }

    @MainActor
    func testAWaitingAnswerCanBeCancelledAndAFailedOneGivesItsTurn() async throws {
        let mac = Mac()
        mac.speech = .recording
        let waiting = Task { try await mac.turns.whileItIsTheTurnOfTheAI {} }
        try await Task.sleep(for: .milliseconds(150))
        waiting.cancel()
        let result = await waiting.result
        XCTAssertThrowsError(try result.get())
        XCTAssertNil(mac.turns.waiting)
        mac.speech = nil
        let failed = await Task { try await mac.turns.whileItIsTheTurnOfTheAI { throw QwenServer.Failure.stopped } }.result
        XCTAssertThrowsError(try failed.get())
        XCTAssertFalse(mac.turns.isAIWorking)
        try await mac.turns.whileItIsTheTurnOfTheAI {}
    }

    @MainActor
    func testAHotMacRestsAndItsMemoryIsNotTakenWhileItWorks() async throws {
        let mac = Mac()
        mac.isHot = true
        let answer = Task { try await mac.turns.whileItIsTheTurnOfTheAI { try await Task.sleep(for: .milliseconds(300)) } }
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(mac.turns.waiting, .heat)
        mac.isHot = false
        try await Task.sleep(for: .milliseconds(200))
        await mac.turns.releaseMemory()
        XCTAssertEqual(mac.released, 0)
        try await answer.value
        await mac.turns.releaseMemory()
        XCTAssertEqual(mac.released, 1)
    }

    // MARK: The real one

    /// The real model and its program: `TEST_RUNNER_TX_QWEN=/folder/of/the/model`.
    func testWorksWithTheRealModel() async throws {
        guard let folder = ProcessInfo.processInfo.environment["TX_QWEN"] else { throw XCTSkip("needs TX_QWEN") }
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let program = try XCTUnwrap(Bundle.main.resourceURL?.appendingPathComponent("kapitsa"))
        let server = QwenServer(program: program, model: URL(fileURLWithPath: folder), home: home)

        let answer = try await server.answer(system: "Answer with one word.", user: "¿Cuál es la capital de Francia?", temperature: 0)
        XCTAssertTrue(answer.contains("París"), answer)
        let first = await server.processIdentifier
        let identifier = try XCTUnwrap(first)

        // Cancelled in the middle, it is free for the next at once.
        let long = Task { try await server.answer(system: "a", user: "Escribe un cuento muy largo.", temperature: 0) }
        try await Task.sleep(for: .seconds(1))
        long.cancel()
        let cancelled = await long.result
        XCTAssertThrowsError(try cancelled.get()) { XCTAssertTrue($0 is CancellationError) }
        let begin = Date()
        _ = try await server.answer(system: "a", user: "Di hola.", temperature: 0)
        XCTAssertLessThan(Date().timeIntervalSince(begin), 3)

        // Killed in the middle, it says so, and it opens again.
        let broken = Task { try await server.answer(system: "a", user: "Escribe un cuento muy largo.", temperature: 0) }
        try await Task.sleep(for: .seconds(1))
        kill(identifier, SIGKILL)
        let stopped = await broken.result
        XCTAssertThrowsError(try stopped.get()) { XCTAssertEqual($0 as? QwenServer.Failure, .stopped) }
        _ = try await server.answer(system: "a", user: "Di hola.", temperature: 0)
        let second = await server.processIdentifier
        XCTAssertNotEqual(second, identifier)

        // One that was left open is closed by the next app.
        let left = try XCTUnwrap(second)
        let other = QwenServer(program: program, model: URL(fileURLWithPath: folder), home: home)
        _ = try await other.answer(system: "a", user: "Di hola.", temperature: 0)
        try await Task.sleep(for: .seconds(1))
        XCTAssertNotEqual(kill(left, 0), 0)
        await other.stop()
    }
}
