import XCTest
@testable import TranscriptorNative

@MainActor
final class ModelRetentionTests: XCTestCase {

    func testNoUnloadWhileInUse() async {
        let defaults = UserDefaults(suiteName: "testNoUnload-\(UUID().uuidString)")!
        var unloaded = false
        var sleeperCalls: [TimeInterval] = []

        let manager = ModelMemoryManager(
            defaults: defaults,
            sleeper: { seconds in
                sleeperCalls.append(seconds)
            }
        )
        manager.registerUnloadHandler { _ in
            unloaded = true
        }

        manager.beginUse("parakeet-tdt-0.6b-v3")
        XCTAssertTrue(manager.isAnyModelInUse)
        XCTAssertEqual(manager.activeModelId, "parakeet-tdt-0.6b-v3")

        // Neither idle timer reset nor background resign should unload while in use
        manager.resetIdleTimer()
        manager.handleWillResignActive()

        // Yield to allow any rogue async tasks to run
        await Task.yield()

        XCTAssertFalse(unloaded)
        XCTAssertTrue(sleeperCalls.isEmpty)
        XCTAssertEqual(manager.activeModelId, "parakeet-tdt-0.6b-v3")
    }

    func testImmediatelyUnloadsWhenLastUseEnds() async {
        let defaults = UserDefaults(suiteName: "testImmediate-\(UUID().uuidString)")!
        var unloaded = false

        let manager = ModelMemoryManager(
            defaults: defaults,
            sleeper: { _ in }
        )
        manager.retention = .immediately
        manager.registerUnloadHandler { _ in
            unloaded = true
        }

        manager.beginUse("parakeet-tdt-0.6b-v3")
        manager.beginUse("parakeet-tdt-0.6b-v3")
        XCTAssertTrue(manager.isAnyModelInUse)

        await manager.endUse("parakeet-tdt-0.6b-v3")
        XCTAssertTrue(manager.isAnyModelInUse)
        XCTAssertFalse(unloaded)
        XCTAssertEqual(manager.activeModelId, "parakeet-tdt-0.6b-v3")

        await manager.endUse("parakeet-tdt-0.6b-v3")
        XCTAssertFalse(manager.isAnyModelInUse)
        XCTAssertTrue(unloaded)
        XCTAssertNil(manager.activeModelId)
    }

    func testNeverIgnoresBackground() async {
        let defaults = UserDefaults(suiteName: "testNever-\(UUID().uuidString)")!
        var unloaded = false
        var sleeperCalled = false

        let manager = ModelMemoryManager(
            defaults: defaults,
            sleeper: { _ in
                sleeperCalled = true
            }
        )
        manager.retention = .never
        manager.registerUnloadHandler { _ in
            unloaded = true
        }

        manager.notifyModelInUse("nemotron-streaming-multilingual-0.6b")
        XCTAssertEqual(manager.activeModelId, "nemotron-streaming-multilingual-0.6b")
        XCTAssertFalse(manager.isAnyModelInUse)

        manager.handleWillResignActive()
        await Task.yield()

        XCTAssertFalse(sleeperCalled)
        XCTAssertFalse(unloaded)
        XCTAssertEqual(manager.activeModelId, "nemotron-streaming-multilingual-0.6b")
    }

    func testIdleTimerUnloadsAfterRetentionSeconds() async {
        let defaults = UserDefaults(suiteName: "testIdleTimer-\(UUID().uuidString)")!
        var sleptSeconds: TimeInterval?
        var unloaded = false
        let exp = expectation(description: "Unload finished")

        let manager = ModelMemoryManager(
            defaults: defaults,
            sleeper: { seconds in
                sleptSeconds = seconds
            }
        )
        manager.retention = .tenMinutes
        XCTAssertEqual(manager.retention.idleSeconds, 600)

        manager.registerUnloadHandler { _ in
            unloaded = true
            exp.fulfill()
        }

        manager.beginUse("parakeet-tdt-0.6b-v3")
        await manager.endUse("parakeet-tdt-0.6b-v3")

        await fulfillment(of: [exp], timeout: 2.0)

        XCTAssertEqual(sleptSeconds, 600)
        XCTAssertTrue(unloaded)
        XCTAssertNil(manager.activeModelId)
    }

    private func pinnedManager(kept: @escaping (String?) -> Void) -> ModelMemoryManager {
        let manager = ModelMemoryManager(
            defaults: UserDefaults(suiteName: "testPinned-\(UUID().uuidString)")!, sleeper: { _ in })
        manager.registerUnloadHandler { kept($0) }
        manager.setPinned("parakeet-ultra")
        return manager
    }

    func testPinnedModelSurvivesTheBackground() async {
        let done = expectation(description: "unloaded")
        var kept: String?
        let manager = pinnedManager { kept = $0; done.fulfill() }
        manager.retention = .thirtyMinutes
        manager.beginUse("cohere-transcribe-2.0-nano")
        manager.handleWillResignActive()
        XCTAssertNil(kept)
        manager.retention = .never
        await manager.endUse("cohere-transcribe-2.0-nano")
        manager.retention = .thirtyMinutes
        await fulfillment(of: [done], timeout: 2)
        XCTAssertEqual(kept, "parakeet-ultra")
        XCTAssertEqual(manager.activeModelId, "parakeet-ultra")
    }

    func testFreeNowUnloadsThePinnedModelToo() async {
        var calls: [String?] = []
        let manager = pinnedManager { calls.append($0) }
        await manager.unloadAll()
        XCTAssertEqual(calls, [nil])
        XCTAssertNil(manager.activeModelId)
    }

    func testReleasingAnotherModelAsksForThePinnedOneAgain() async {
        let manager = pinnedManager { _ in }
        var asked = 0
        manager.onOtherModelReleased = { asked += 1 }
        manager.beginUse("parakeet-ultra")
        await manager.endUse("parakeet-ultra")
        XCTAssertEqual(asked, 0)
        manager.beginUse("cohere-transcribe-2.0-nano")
        await manager.endUse("cohere-transcribe-2.0-nano")
        XCTAssertEqual(asked, 1)
    }
}
