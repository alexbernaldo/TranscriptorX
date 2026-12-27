import XCTest
@testable import TranscriptorNative

/// When there is a call, who was invited, and what the user marks or leaves for another day.
@MainActor
final class MeetingTests: XCTestCase {
    func testOnlyTheOpenAppsCanBeRecorded() {
        typealias Source = SystemAudioRecorder.SoundSource
        func app(_ name: String, _ process: pid_t, isHidden: Bool = false) -> Source.Running {
            .init(source: Source(id: "test." + name, name: name), process: process, isHidden: isHidden)
        }
        let running = [app("Teams", 1), app("Finder", 2), app("Music", 3), app("Notes", 4, isHidden: true), app("Zoom", 5)]
        func names(sound: [String] = [], chosen: Source? = nil) -> [String] {
            Source.open(among: running, withWindows: [1], withSound: sound, keeping: chosen).map(\.name)
        }
        XCTAssertEqual(names(), ["Notes", "Teams"], "the closed ones go on running")
        XCTAssertEqual(names(sound: ["test.Music.helper"]), ["Music", "Notes", "Teams"], "it sounds without a window")
        XCTAssertEqual(names(chosen: running[4].source), ["Notes", "Teams", "Zoom"], "the chosen one is not lost when it goes to the Dock")
    }

    // MARK: - Calls

    func testACallIsAnAppThatHears() {
        XCTAssertEqual(CallDetector.app(hearing: ["us.zoom.xos"]), "Zoom")
        XCTAssertEqual(CallDetector.app(hearing: ["com.apple.VoiceMemos", "com.google.Chrome.helper"]), "Google Chrome")
        XCTAssertEqual(CallDetector.app(hearing: ["com.apple.WebKit.GPU"]), "Safari")
        XCTAssertEqual(CallDetector.app(hearing: ["com.microsoft.teams2.modulehost"]), "Microsoft Teams")
        XCTAssertNil(CallDetector.app(hearing: ["com.apple.VoiceMemos"]))
        XCTAssertNil(CallDetector.app(hearing: []))
    }

    func testThisMacSaysWhoHears() {
        XCTAssertNotNil(CallDetector.bundlesHearing())
    }

    func testACallIsSeenTwiceBeforeTellingIt() async throws {
        let watcher = MeetingWatcherService.shared
        watcher.see("Zoom")
        watcher.see(nil)
        guard case .none = watcher.meetingState else { return XCTFail("a check of the microphone is not a call") }
        watcher.see("Zoom")
        watcher.see("Zoom")
        try await Task.sleep(for: .seconds(1))
        guard case .detected(let app, let title) = watcher.meetingState else { return XCTFail("a call") }
        XCTAssertEqual(app, "Zoom")
        XCTAssertNotNil(title)
        watcher.see(nil)
        guard case .detected = watcher.meetingState else { return XCTFail("a change of microphone does not end it") }
        watcher.see(nil)
        guard case .none = watcher.meetingState else { return XCTFail("ended") }
    }

    // MARK: - Guests

    func testGuestsAreNames() {
        XCTAssertEqual(MeetingCalendar.names(of: ["Marta García", nil, "luis@ejemplo.es", " marta garcía ", "", "Luis"]), ["Marta García", "Luis"])
    }

    func testInAMeetingOfTwoTheOtherIsTheGuest() {
        var two = document(speakers: [0, 1], names: ["0": TXL.t("speakers.me", "Yo"), "1": TXL.t("speakers.others", "Los demás")])
        two.add(RecordingDetails(guests: ["Marta"]))
        XCTAssertEqual(two.speakerNames?["1"], "Marta")
        XCTAssertEqual(two.guests, ["Marta"])

        var three = document(speakers: [0, 1, 2], names: ["0": TXL.t("speakers.me", "Yo")])
        three.add(RecordingDetails(guests: ["Marta"]))
        XCTAssertNil(three.speakerNames?["1"])

        var unknown = document(speakers: [0, 1], names: nil)
        unknown.add(RecordingDetails(guests: ["Marta"]))
        XCTAssertNil(unknown.speakerNames, "nobody knows which of the two is the user")
    }

    // MARK: - Marks

    func testAMarkIsAFavourite() {
        var document = document(speakers: [0, 1, 0], names: nil)
        document.add(RecordingDetails(marks: [15, 19, 100]))
        XCTAssertEqual(document.segments?.map(\.isFavorite), [false, true, true])
        XCTAssertEqual(document.marks, [15, 19, 100], "two in the same sentence are still two")
        XCTAssertEqual([15, 19, 100].map(document.segmentIndex), [1, 1, 2])
        document = self.document(speakers: [0, 1], names: nil)
        document.segments?[0].startTime = 5
        document.add(RecordingDetails(marks: [1]))
        XCTAssertEqual(document.segments?.map(\.isFavorite), [true, false])
    }

    // MARK: - One app

    func testTheProcessesOfAnApp() {
        XCTAssertTrue(SystemAudioRecorder.isPart("com.google.Chrome.helper", of: "com.google.Chrome"))
        XCTAssertFalse(SystemAudioRecorder.isPart("com.google.ChromeRemote", of: "com.google.Chrome"))
        XCTAssertTrue(SystemAudioRecorder.isPart("com.apple.WebKit.GPU", of: "com.apple.Safari"))
        XCTAssertFalse(SystemAudioRecorder.isPart("com.apple.WebKit.GPU", of: "us.zoom.xos"))
    }

    // MARK: - For another day

    func testTheListSaysWhatIsNotTranscribed() {
        var document = Transcription(title: "Reunión", text: "", language: Transcription.noLanguage, duration: 60)
        document.pendingSettings = .default
        XCTAssertFalse(HistoryItem(document).isTranscribed)
        XCTAssertTrue(HistoryItem(document).metadataLine.hasSuffix(TXL.t("history.notTranscribed", "Sin transcribir")))
    }

    func testTheAudioOfAKeptRecordingStays() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("grabacion.wav")
        try Data("audio".utf8).write(to: file)
        let id = UUID()
        let storage = TranscriptionStorage.shared
        defer { storage.deleteAudioFile(for: id) }
        let kept = try XCTUnwrap(storage.persistAudioFile(from: file, for: id))
        XCTAssertEqual(storage.persistAudioFile(from: kept, for: id), kept)
        XCTAssertEqual(try Data(contentsOf: kept), Data("audio".utf8))
        try Data().write(to: RecordingCompanions.energy(of: kept))
        storage.deleteAudioFile(for: id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: kept.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: RecordingCompanions.energy(of: kept).path), "nothing of it stays")
    }

    // MARK: - Helpers

    private func document(speakers: [Int], names: [String: String]?) -> Transcription {
        let segments = speakers.enumerated().map { TranscriptionSegment(startTime: Double($0.offset) * 10, endTime: Double($0.offset) * 10 + 9, text: "Hola", speaker: $0.element) }
        return Transcription(title: "Reunión", text: "", duration: 60, segments: segments, speakerNames: names)
    }
}
