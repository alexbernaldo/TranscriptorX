import AVFoundation
import XCTest
@testable import TranscriptorNative

/// What the interface says and does, without drawing it.
@MainActor
final class InterfaceFixesTests: XCTestCase {
    func testTheHiddenDictationCapsuleDrawsNothing() async throws {
        let capsule = DictationOverlayController.shared
        try XCTSkipIf(DictationPreferences.overlay == .hidden, "the capsule is off in this Mac")
        capsule.show()
        XCTAssertTrue(capsule.isDrawn)
        capsule.hide()
        try await Task.sleep(for: .seconds(1))
        XCTAssertFalse(capsule.isDrawn)
    }

    /// Someone dictates again while it goes away.
    func testTheCapsuleThatComesBackStays() async throws {
        let capsule = DictationOverlayController.shared
        try XCTSkipIf(DictationPreferences.overlay == .hidden, "the capsule is off in this Mac")
        capsule.show()
        capsule.hide()
        try await Task.sleep(for: .milliseconds(100))
        capsule.show()
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertTrue(capsule.isDrawn)
        capsule.hide()
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertFalse(capsule.isDrawn)
    }

    func testTheSampleIsAMeetingOfThree() async throws {
        for language in ["es", "en"] {
            let (document, audio) = try await SampleAudio.document(language: language)
            defer { try? FileManager.default.removeItem(at: audio) }
            let file = try AVAudioFile(forReading: audio)
            let duration = Double(file.length) / file.fileFormat.sampleRate
            XCTAssertGreaterThan(duration, 15)
            XCTAssertLessThan(duration, 40)
            let segments = try XCTUnwrap(document.segments)
            XCTAssertEqual(Set(segments.compactMap(\.speaker)), [0, 1, 2])
            XCTAssertTrue(zip(segments, segments.dropFirst()).allSatisfy { $0.endTime < $1.startTime })
            XCTAssertEqual(try XCTUnwrap(segments.last?.endTime), duration, accuracy: 0.5)
            let notes = try XCTUnwrap(document.meetingNotes)
            XCTAssertEqual(notes.sections.map(\.items.count), [1, 3, 0])
            XCTAssertEqual(notes.sections[1].items.filter { $0.person == nil }.count, 1, "a task asks who does it")
        }
    }

    func testFreeingTheMemoryWaitsForTheWork() async {
        let memory = ModelMemoryManager(defaults: UserDefaults(suiteName: UUID().uuidString)!, sleeper: { _ in })
        memory.retention = .never
        var frees = 0
        memory.registerUnloadHandler { _ in frees += 1 }
        memory.beginUse(ModelResolver.fast)
        await memory.free()
        XCTAssertEqual(frees, 0)
        XCTAssertTrue(memory.freesAfterUse)
        await memory.endUse(ModelResolver.fast)
        XCTAssertEqual(frees, 1)
        XCTAssertFalse(memory.freesAfterUse)
        XCTAssertNil(memory.activeModelId)
        memory.notifyModelInUse(ModelResolver.fast)
        await memory.free()
        XCTAssertEqual(frees, 2)
    }

    /// The picker, the line below it and the job use the same model.
    func testAutomaticNamesTheModelThatIsUsed() {
        let preferences = TaskModelPreferences.shared
        for task in [ModelTask.files, .recording, .liveCaptions, .dictation] {
            var settings = TranscriptionSettings.default
            settings.selectedModelId = ModelSelection.autoToken
            let context = preferences.context(for: task)
            settings.language = context.language ?? "auto"
            settings.translate = context.translateToEnglish
            let prepared = ModelSelection.prepare(settings, task: task, filesAssignment: preferences.filesAssignment)
            guard let automatic = preferences.automaticModel(for: task) else { continue }
            XCTAssertEqual(automatic.id, prepared.settings.selectedModelId)
            if preferences.assignment(for: task) == .automatic {
                let resolution = preferences.resolve(task: task)
                XCTAssertEqual(automatic, resolution.model ?? resolution.needsDownload)
            }
        }
    }

    func testErrorsNameTheEngineThatFailed() {
        XCTAssertTrue(JobErrorPanel.engineExplanation(modelId: ModelResolver.fast).hasPrefix("Parakeet"))
        XCTAssertTrue(JobErrorPanel.engineExplanation(modelId: ModelResolver.turbo).hasPrefix("Whisper"))
        XCTAssertFalse(JobErrorPanel.engineExplanation(modelId: "other").contains("Whisper"))
        XCTAssertEqual(ModelCatalog.descriptor(id: ModelResolver.turbo)?.capabilities.computeUnits.title, "GPU")
    }

    func testImportsEnterTheQueueAtOnce() {
        let workspace = WorkspaceState.shared
        defer { workspace.importChips = []; workspace.goHome() }
        func chips() -> [ImportChip] {
            ["a.m4a", "b.m4a", "c.txt"].map { name in
                ImportChip(url: URL(fileURLWithPath: "/" + name), duration: nil, size: 0,
                           state: name == "c.txt" ? .unreadable(nil) : .ready)
            }
        }
        for atFront in [false, true] {
            workspace.importChips = chips()
            var entered: [(name: String, id: UUID)] = []
            workspace.transcribeImports(atFront: atFront) { chip in
                entered.append((chip.name, UUID()))
                return entered.last!.id
            }
            XCTAssertEqual(entered.map(\.name), atFront ? ["b.m4a", "a.m4a"] : ["a.m4a", "b.m4a"])
            XCTAssertEqual(workspace.importChips.map(\.name), ["c.txt"])
            XCTAssertEqual(workspace.route, .job(entered.first { $0.name == "a.m4a" }!.id))
        }
    }

    func testTimeLeftNeedsAMeasure() {
        let start = Date()
        var job = TranscriptionJob(fileURL: URL(fileURLWithPath: "/a.m4a"), fileName: "a.m4a", settings: .default)
        job.markProcessing()
        job.phase = .transcribing
        XCTAssertNil(job.timeLeft())
        job.measure(20, at: start)
        XCTAssertNil(job.timeLeft(now: start.addingTimeInterval(60)))
        job.measure(40, at: start.addingTimeInterval(60))
        XCTAssertEqual(job.timeLeft(now: start.addingTimeInterval(60)) ?? 0, 180, accuracy: 0.1)
        XCTAssertNil(job.timeLeft(now: start.addingTimeInterval(1)))
        job.phase = .detectingSpeakers(fraction: nil)
        XCTAssertNil(job.timeLeft(now: start.addingTimeInterval(60)))
    }

    func testLiveTextFollowsUntilTheReaderScrolls() {
        let end = LiveEdge(contentHeight: 1000, distance: 0)
        let grown = LiveEdge(contentHeight: 1200, distance: 200)
        XCTAssertTrue(LiveEdge.follows(true, from: end, to: grown))
        let away = LiveEdge(contentHeight: 1200, distance: 300)
        XCTAssertFalse(LiveEdge.follows(true, from: grown, to: away))
        XCTAssertFalse(LiveEdge.follows(false, from: away, to: LiveEdge(contentHeight: 1400, distance: 500)))
        XCTAssertTrue(LiveEdge.follows(false, from: away, to: LiveEdge(contentHeight: 1200, distance: 10)))
    }
}
