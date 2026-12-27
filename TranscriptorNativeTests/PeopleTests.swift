import XCTest
@testable import TranscriptorNative

/// How many people speak, whose voice each one is and where to find them again.
@MainActor
final class PeopleTests: XCTestCase {
    // MARK: - Separate again

    func testNamesStayWithTheirVoices() {
        let old = [segment(0, 10, 0), segment(10, 20, 1), segment(20, 30, 1), segment(30, 40, 0)]
        // The new order is another one, and the second person was two.
        let new = [segment(0, 10, 2), segment(10, 20, 0), segment(20, 30, 1), segment(30, 40, 2)]
        let (kept, numbers) = SpeakerAssignment.keepNumbers(new, of: old)
        XCTAssertEqual(kept.map(\.speaker), [0, 1, 2, 0])
        XCTAssertEqual(numbers, [0, 1])
    }

    func testAPersonWhoDisappearsLosesTheNumber() {
        let old = [segment(0, 10, 0), segment(10, 12, 1), segment(12, 30, 2)]
        let (kept, numbers) = SpeakerAssignment.keepNumbers([segment(0, 12, 0), segment(12, 30, 1)], of: old)
        XCTAssertEqual(kept.map(\.speaker), [0, 2])
        XCTAssertEqual(numbers, [0, 2])
    }

    func testVoicesOfADocumentWithoutSpeakers() {
        let (kept, numbers) = SpeakerAssignment.keepNumbers([segment(0, 5, 0), segment(5, 9, 1)], of: [segment(0, 9, nil)])
        XCTAssertEqual(kept.map(\.speaker), [0, 1])
        XCTAssertTrue(numbers.isEmpty)
    }

    // MARK: - From the models to the turns

    func testTheMostLikelyPersonSpeaks() {
        let frames: [[Float]] = [[0.9, 0.6, 0], [0.9, 0.2, 0], [0.1, 0.2, 0.3], [0.2, 0.7, 0], [0.6, 0.7, 0], [0, 0, 0.8]]
        let all = SpeakerTurns.turns(frames.flatMap { $0 }, speakers: 3, frameSeconds: 1, minimum: 0.5)
        XCTAssertEqual(all, [.init(start: 0, end: 2, label: "S1"), .init(start: 3, end: 5, label: "S2"), .init(start: 5, end: 6, label: "S3")])
        let two = SpeakerTurns.turns(frames.flatMap { $0 }, speakers: 3, frameSeconds: 1, minimum: 0.5, people: 2)
        XCTAssertEqual(Set(two.map(\.label)), ["S1", "S2"], "the one who speaks the least is left out")
        XCTAssertTrue(SpeakerTurns.turns([], speakers: 3, frameSeconds: 1, minimum: 0.5).isEmpty)
    }

    func testJoinsTheVoicesThatAreMostAlike() {
        let voices: [String: [Float]] = ["S1": [1, 0, 0], "S2": [0, 1, 0], "S3": [0.9, 0.1, 0], "S4": [0, 0, 1]]
        XCTAssertEqual(SpeakerTurns.join(voices, until: 3), ["S1": "S1", "S3": "S1", "S2": "S2", "S4": "S4"])
        XCTAssertTrue(SpeakerTurns.join(voices, until: 5).isEmpty)
        XCTAssertTrue(SpeakerTurns.join(voices, until: nil).isEmpty)
    }

    // MARK: - Correct the ones that sound the same

    func testFindsTheOtherPiecesOfThatPerson() {
        let marta: [Float] = [1, 0, 0], luis: [Float] = [0, 1, 0], between: [Float] = [0.7, 0.71, 0]
        let mixed = [piece(4, luis), piece(3, luis), piece(3, marta), piece(2, between), piece(5, luis), piece(2, marta)]
        XCTAssertEqual(VoiceCorrection.similar(to: [piece(3, marta)], among: mixed), [mixed[2].id, mixed[5].id])
    }

    func testChangesNothingWhenTheVoicesAreAlike() {
        let one: [Float] = [1, 0], almost: [Float] = [0.9, 0.436]
        XCTAssertTrue(VoiceCorrection.similar(to: [piece(3, one)], among: [piece(3, almost), piece(4, almost), piece(2, one)]).isEmpty)
        XCTAssertTrue(VoiceCorrection.similar(to: [], among: [piece(3, one)]).isEmpty)
    }

    // MARK: - Names in the history

    func testTheListSaysWhoSpeaks() {
        XCTAssertTrue(item(["0": "Marta", "1": "Luis"], speakers: 3).metadataLine.hasSuffix("Marta, Luis +1"))
        XCTAssertEqual(item(["0": TXL.t("speakers.me", "Yo"), "1": "Marta"], speakers: 2).speakerNames, ["Marta"])
        XCTAssertTrue(item([:], speakers: 2).speakerNames.isEmpty)
    }

    func testFindsAPersonInTheHistory() {
        let items = [item(["0": "Marta García"], speakers: 1), item(["0": "Ana Marta"], speakers: 1), item(["0": "Samarta"], speakers: 1), item([:], speakers: 2)]
        XCTAssertEqual(LibraryStore.items(items, with: "marta").map(\.name), ["Marta García", "Ana Marta"])
        XCTAssertEqual(LibraryStore.items(items, with: "garcia").map(\.name), ["Marta García"])
    }

    func testTheDatabaseKeepsTheNames() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let database = TranscriptionDatabase(storageDirectory: folder)
        let document = self.document(["0": "Marta", "2": "Luis"], speakers: 3)
        XCTAssertTrue(database.upsert(document))
        XCTAssertEqual(database.items().map(\.speakerNames), [["Marta", "Luis"]])
        // As a version without this column would leave it.
        database.queue.sync { database.exec("UPDATE transcriptions SET speaker_names = NULL;") }
        XCTAssertTrue(database.completeOldRows())
        XCTAssertEqual(database.items().map(\.speakerNames), [["Marta", "Luis"]])
    }

    // MARK: - How many

    func testTheNumberOfPeopleIsNeverADefault() throws {
        var settings = TranscriptionSettings.default
        (settings.speakerCount, settings.context, settings.notes) = (4, "Obras", "x")
        settings.recording = RecordingDetails(title: "Obras", guests: ["Marta"], marks: [3])
        XCTAssertEqual(settings.withoutOwnDetails, .default)
        XCTAssertEqual(try JSONDecoder().decode(TranscriptionSettings.self, from: JSONEncoder().encode(settings)), settings)
    }

    // MARK: - Helpers

    private func piece(_ seconds: TimeInterval, _ vector: [Float]) -> VoiceListener.Piece<UUID> { .init(id: UUID(), seconds: seconds, vector: vector) }

    private func segment(_ start: TimeInterval, _ end: TimeInterval, _ speaker: Int?) -> TranscriptionSegment {
        var segment = TranscriptionSegment(startTime: start, endTime: end, text: "Hola")
        segment.speaker = speaker
        return segment
    }

    private func document(_ names: [String: String], speakers: Int) -> Transcription {
        Transcription(title: "Reunión", text: "", duration: 60, segments: (0..<speakers).map { segment(Double($0), Double($0) + 1, $0) }, speakerNames: names)
    }

    private func item(_ names: [String: String], speakers: Int) -> HistoryItem { HistoryItem(document(names, speakers: speakers)) }
}
