import XCTest
@testable import TranscriptorNative

final class ProcessRunnerTests: XCTestCase {
    private let shell = URL(fileURLWithPath: "/bin/sh")

    func testAMegabyteInTheErrorOutputDoesNotBlock() async throws {
        let output = try await ProcessRunner.run(shell, ["-c", "head -c 1000000 /dev/zero | tr '\\0' 'a' >&2; echo done"])
        XCTAssertEqual(output.standardError.count, 1_000_000)
        XCTAssertEqual(output.text, "done\n")
        XCTAssertEqual(output.status, 0)
    }

    func testReturnsTheExitCode() async throws {
        let output = try await ProcessRunner.run(shell, ["-c", "exit 7"])
        XCTAssertEqual(output.status, 7)
    }

    func testCancellingStopsTheProgramAtOnce() async throws {
        let mark = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        // The child keeps the outputs open after its parent stops.
        let work = Task { try await ProcessRunner.run(shell, ["-c", "sleep 3; touch '\(mark.path)'"]) }
        try await Task.sleep(for: .milliseconds(300))
        let start = Date()
        work.cancel()
        do {
            _ = try await work.value
            XCTFail("It should have been cancelled")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertLessThan(Date().timeIntervalSince(start), 1)
        try await Task.sleep(for: .seconds(3.2))
        XCTAssertFalse(FileManager.default.fileExists(atPath: mark.path))
    }

    func testAMissingProgramThrows() async {
        do {
            _ = try await ProcessRunner.run(URL(fileURLWithPath: "/no/such/program"), [])
            XCTFail("It should have failed")
        } catch {
            XCTAssertFalse(error is CancellationError)
        }
    }

    func testDeliversTheTextWhileItRuns() async throws {
        let first = expectation(description: "first line")
        first.assertForOverFulfill = false
        let work = Task {
            try await ProcessRunner.run(shell, ["-c", "echo one; sleep 1; echo two"]) { if $0.contains("one") { first.fulfill() } }
        }
        await fulfillment(of: [first], timeout: 0.8)
        let output = try await work.value
        XCTAssertEqual(output.text, "one\ntwo\n")
    }
}
