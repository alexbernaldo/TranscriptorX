import SQLite3
import XCTest
@testable import TranscriptorNative

/// What is learnt, proposed and forgotten of the voices. The model itself is measured in `docs/models-eval-results.md`.
@MainActor
final class KnownVoicesTests: XCTestCase {
    private var directory: URL!
    private var database: TranscriptionDatabase!
    private var file: URL { directory.appendingPathComponent("transcriptions.sqlite") }

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        database = TranscriptionDatabase(storageDirectory: directory)
    }

    override func tearDown() async throws {
        database = nil
        try FileManager.default.removeItem(at: directory)
    }

    // MARK: - Where to listen

    func testListensWhereNobodyElseTalks() {
        let segments = [
            segment(0, 4, 0), segment(4.2, 9, 0), segment(6, 7, 1), segment(20, 21, 0), segment(30, 44, 0),
        ]
        // The overlap of 6…7 and the sentence of one second are left out, and nothing is longer than six seconds.
        XCTAssertEqual(VoiceSpans.pieces(of: 0, in: segments), [0..<6, 7..<9, 30..<36, 36..<42, 42..<44])
        XCTAssertEqual(VoiceSpans.pieces(of: 1, in: segments), [], "too little voice")
    }

    func testTakesTheLongestPiecesOfALongRecording() {
        let segments = (0..<100).flatMap { [segment(Double($0) * 10, Double($0) * 10 + 3, 0), segment(Double($0) * 10 + 4, Double($0) * 10 + 9.9, 0)] }
        let pieces = VoiceSpans.pieces(of: 0, in: segments)
        XCTAssertGreaterThanOrEqual(pieces.reduce(0) { $0 + VoiceSpans.length($1) }, VoiceSpans.enough)
        XCTAssertTrue(pieces.allSatisfy { VoiceSpans.length($0) > 5 })
        XCTAssertEqual(pieces, pieces.sorted { $0.lowerBound < $1.lowerBound })
    }

    func testTheMeanOfThePiecesHasLengthOne() throws {
        let voice = try XCTUnwrap(HeardVoice(pieces: [(3, [2, 0]), (1, [3, 4])]))
        XCTAssertEqual(voice.seconds, 4)
        XCTAssertEqual(voice.vector[1] / voice.vector[0], 0.8 / 3.6, accuracy: 0.001)
        XCTAssertEqual(HeardVoice.likeness(voice.vector, voice.vector), 1, accuracy: 0.001)
        XCTAssertNil(HeardVoice(pieces: [(3, [0, 0])]))
    }

    /// A text that gives a speaker the words of another one must not teach nor propose a name.
    func testTwoPeopleAreNotAVoice() throws {
        let marta: [Float] = [1, 0], luis: [Float] = [0, 1]
        XCTAssertNil(HeardVoice(pieces: [(6, marta), (6, luis)]))
        XCTAssertNil(HeardVoice(pieces: [(12, luis), (6, marta), (6, marta), (36, luis)].map { ($0.0, $0.1) }))
        // A cough or a short sentence of another one is left out.
        let voice = try XCTUnwrap(HeardVoice(pieces: [(6, marta), (3, luis), (6, marta), (6, marta), (6, marta)]))
        XCTAssertEqual(voice.vector, marta)
        XCTAssertEqual(voice.seconds, 24)
    }

    // MARK: - Whose voice it is

    func testProposesOnlyWhatIsClear() {
        let known = [print("Marta", [1, 0, 0]), print("Luis", [0, 1, 0])]
        XCTAssertEqual(names([[0.9, 0.1, 0.42]], known), [0: "Marta"])
        XCTAssertEqual(names([[0.5, 0.1, 0.86]], known), [:], "like nobody")
        XCTAssertEqual(names([[0.71, 0.70, 0]], known), [:], "like both")
        XCTAssertEqual(names([[1, 0, 0]], []), [:])
        XCTAssertEqual(names([[1, 0]], known), [:], "another model")
    }

    func testEachPersonIsProposedOnce() {
        XCTAssertEqual(names([[0.8, 0, 0.6], [0.95, 0, 0.31]], [print("Marta", [1, 0, 0])]), [1: "Marta"])
    }

    func testWhoAlreadyHasANameIsNotProposedNorTakenForAnother() {
        let voice = HeardVoice(pieces: [(10, [0.72, 0.69, 0])])!
        let known = [print("Marta", [1, 0, 0]), print("Luis", [0, 1, 0])]
        XCTAssertEqual(VoiceMatcher.names(of: [3: voice], among: [known[1]]), [3: "Luis"])
        XCTAssertEqual(VoiceMatcher.names(of: [3: voice], among: known, present: ["marta"]), [:])
    }

    func testEachRecordingOfAPersonCounts() {
        // By telephone and in person: the voice only has to be like one of them, and the last way of writing the name wins.
        let known = [print("marta", [1, 0, 0]), print("Marta", [0, 0, 1])]
        XCTAssertEqual(names([[0.95, 0.3, 0]], known), [0: "Marta"])
    }

    // MARK: - What is saved

    func testVoicesAreSavedAndReallyDeleted() throws {
        let vector: [Float] = (0..<256).map { sin(Float($0)) }
        let print = VoicePrint(document: UUID(), speaker: 2, name: "Marta", seconds: 12, vector: vector)
        database.save(print, model: "a")
        XCTAssertEqual(database.voicePrints(model: "a"), [print])
        XCTAssertEqual(database.voicePrints(model: "b"), [], "another model hears otherwise")

        let bytes = vector.withUnsafeBufferPointer { Data(buffer: $0) }
        XCTAssertTrue(try contents().contains { $0.range(of: bytes) != nil })
        database.remove([print])
        XCTAssertEqual(database.voicePrints(model: "a"), [])
        XCTAssertFalse(try contents().contains { $0.range(of: bytes) != nil }, "nothing is left in the file")
    }

    func testForgetsWhoTheUserDeletesAndWhoIsNoLongerNamed() async {
        let document = document(names: ["0": "Marta", "1": "Luis"])
        database.save(VoicePrint(document: document.id, speaker: 0, name: "Marta", seconds: 9, vector: [1, 0]), model: VoiceListener.model)
        database.save(VoicePrint(document: document.id, speaker: 1, name: "Luis", seconds: 9, vector: [0, 1]), model: VoiceListener.model)
        let voices = KnownVoices(database: database)
        XCTAssertEqual(voices.people.map(\.name), ["Luis", "Marta"])

        var renamed = document
        renamed.speakerNames = ["0": "Marta"]
        voices.follow(renamed, before: document)
        await voices.finishLearning()
        XCTAssertEqual(voices.people.map(\.name), ["Marta"])

        voices.forget(voices.people[0])
        XCTAssertEqual(voices.people, [])
    }

    func testTheNamesOfTheAppAreNotAPerson() {
        XCTAssertEqual(KnownVoices.names(in: document(names: ["0": "Yo", "1": "Los demás", "2": "Others", "3": " ", "4": "Marta"])), [0: "Yo", 4: "Marta"])
    }

    func testItIsOffUntilTheUserTurnsItOn() async {
        UserDefaults.standard.removeVolatileDomain(forName: UserDefaults.argumentDomain)
        let voices = KnownVoices(database: database)
        let document = document(names: ["0": "Marta"])
        voices.follow(document, before: self.document(names: nil))
        await voices.finishLearning()
        XCTAssertFalse(voices.canLearn(document))
        XCTAssertEqual(voices.people, [])
        database.save(print("Marta", [1, 0]), model: VoiceListener.model)
        let names = await KnownVoices(database: database).names(for: document, audio: file)
        XCTAssertNil(names)
    }

    /// Whoever talks too little is not offered again until the names change.
    func testOffersToLearnOnlyOnce() async {
        UserDefaults.standard.setVolatileDomain([KnownVoices.key: true], forName: UserDefaults.argumentDomain)
        defer { UserDefaults.standard.removeVolatileDomain(forName: UserDefaults.argumentDomain) }
        let voices = KnownVoices(database: database)
        let old = document(names: ["0": "Marta"])
        XCTAssertTrue(voices.canLearn(old))
        await voices.learn(old)
        XCTAssertEqual(voices.people, [], "it has no audio")
        XCTAssertFalse(voices.canLearn(old))
        var new = old
        new.speakerNames?["1"] = "Luis"
        voices.follow(new, before: old)
        await voices.finishLearning()
        XCTAssertTrue(voices.canLearn(new))
    }

    // MARK: - In the document

    func testASuggestionIsOnlyANameWhenTheUserAcceptsIt() {
        var document = document(names: ["1": "Luis"])
        document.suggestedNames = ["0": "Marta", "1": "Ana", "7": "Eva"]
        let editor = DocumentEditor(document: document)
        XCTAssertEqual(editor.suggestedNames, [0: "Marta"], "neither who has a name nor who does not talk")
        XCTAssertNil(editor.document.speakerNames?["0"])

        editor.acceptSuggestedNames(of: [0])
        XCTAssertEqual(editor.document.speakerNames, ["0": "Marta", "1": "Luis"])
        XCTAssertEqual(editor.suggestedNames, [:])
    }

    func testRejectingLeavesNoName() {
        var document = document(names: nil)
        document.suggestedNames = ["0": "Marta", "1": "Luis"]
        let editor = DocumentEditor(document: document)
        editor.rejectSuggestedNames(of: [0])
        XCTAssertEqual(editor.suggestedNames, [1: "Luis"])
        editor.renameSpeaker(1, to: "Ana")
        XCTAssertEqual(editor.suggestedNames, [:])
        XCTAssertEqual(editor.document.speakerNames, ["1": "Ana"])
    }

    func testMergingKeepsEachSuggestionWithItsVoice() {
        var document = document(names: nil)
        document.segments?.append(segment(20, 30, 2))
        document.suggestedNames = ["2": "Eva"]
        let editor = DocumentEditor(document: document)
        editor.mergeSpeaker(1, into: 0)
        XCTAssertEqual(editor.suggestedNames, [1: "Eva"])
    }

    func testAProjectDoesNotTakeTheSuggestions() async throws {
        var document = document(names: nil)
        document.suggestedNames = ["0": "Marta"]
        let package = directory.appendingPathComponent("a.transcriptor")
        try await ProjectPackage.save(transcription: document, to: package)
        let opened = try await ProjectPackage.open(from: package)
        defer { opened.discard() }
        XCTAssertEqual(opened.transcription.id, document.id)
        XCTAssertNil(opened.transcription.suggestedNames)
    }

    // MARK: - Helpers

    private func segment(_ start: TimeInterval, _ end: TimeInterval, _ speaker: Int) -> TranscriptionSegment {
        TranscriptionSegment(startTime: start, endTime: end, text: "a", speaker: speaker)
    }

    private func document(names: [String: String]?) -> Transcription {
        Transcription(title: "a", text: "a a", segments: [segment(0, 8, 0), segment(8, 16, 1), segment(16, 18, 4), segment(18, 19, 3)]
            .filter { names?.count ?? 0 > 3 || $0.speaker! < 2 }, speakerNames: names)
    }

    private func print(_ name: String, _ vector: [Float]) -> VoicePrint {
        VoicePrint(document: UUID(), speaker: 0, name: name, seconds: 10, vector: vector)
    }

    private func names(_ vectors: [[Float]], _ known: [VoicePrint]) -> [Int: String] {
        let voices = vectors.enumerated().compactMap { index, vector in HeardVoice(pieces: [(10, vector)]).map { (index, $0) } }
        return VoiceMatcher.names(of: Dictionary(uniqueKeysWithValues: voices), among: known)
    }

    /// The database and what SQLite keeps next to it.
    private func contents() throws -> [Data] {
        try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).map { try Data(contentsOf: $0) }
    }
}

/// The measures of `docs/models-eval-results.md`: how to repeat them is in `Tools/eval/voices`.
final class VoiceBenchTests: XCTestCase {
    private struct Voice: Encodable {
        let file: String
        let speaker: Int
        let turns: [[TimeInterval]]
        let seconds: TimeInterval
        let vector: [Float]
    }

    /// `TX_VOICES=<folder>` with recordings and `TX_OUTPUT`: a line for each speaker that the app tells apart, with its voice.
    func testHearsTheVoicesOfEveryRecording() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let folder = environment["TX_VOICES"], let output = environment["TX_OUTPUT"] else { throw XCTSkip("needs TX_VOICES and TX_OUTPUT") }
        var lines: [String] = []
        let files = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: folder), includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "wav" }.sorted { $0.path < $1.path }
        for file in files {
            let turns = try await SpeakerDiarizationService.shared.diarize(try AudioLoader.samples(from: file)) { _ in }
            let labels = Array(Set(turns.map(\.label))).sorted()
            let segments = turns.map {
                TranscriptionSegment(startTime: $0.start, endTime: $0.end, text: "a", speaker: labels.firstIndex(of: $0.label))
            }
            for (speaker, voice) in try await VoiceListener.voices(of: Array(labels.indices), in: segments, audio: file) {
                let spoken = segments.filter { $0.speaker == speaker }.map { [$0.startTime, $0.endTime] }
                let line = Voice(
                    file: file.deletingPathExtension().lastPathComponent, speaker: speaker, turns: spoken, seconds: voice.seconds, vector: voice.vector)
                lines.append(String(decoding: try JSONEncoder().encode(line), as: UTF8.self))
            }
            try lines.joined(separator: "\n").write(toFile: output, atomically: true, encoding: .utf8)
        }
        XCTAssertFalse(lines.isEmpty)
    }

    /// `TX_HISTORY=<folder>` with a copy of a history and `TX_OUTPUT`: names the speakers of the first half of each meeting,
    /// and looks for them in the second half and in the other documents. It writes no name nor text of the documents.
    @MainActor
    func testOnACopyOfTheHistory() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["TX_HISTORY"], let output = environment["TX_OUTPUT"] else { throw XCTSkip("needs TX_HISTORY and TX_OUTPUT") }
        let folder = URL(fileURLWithPath: path)
        XCTAssertFalse(path.contains("Application Support"), "only on a copy")
        UserDefaults.standard.setVolatileDomain([KnownVoices.key: true], forName: UserDefaults.argumentDomain)
        defer { UserDefaults.standard.removeVolatileDomain(forName: UserDefaults.argumentDomain) }

        let opening = Date()
        let database = TranscriptionDatabase(storageDirectory: folder)
        var report = ["\(database.items().count) documents, opened in \(Int(Date().timeIntervalSince(opening) * 1000)) ms"]
        var documents: [Transcription] = []
        for item in database.items() where item.speakerCount > 0 {
            guard var document = database.find(id: item.id), let audio = document.sourceURL?.lastPathComponent else { continue }
            document.sourceURL = folder.appendingPathComponent("audio/\(audio)")
            documents.append(document)
        }
        for document in documents {
            let voices = KnownVoices(database: database)
            var (first, second) = (document, document)
            let middle = document.duration / 2
            first.segments = document.segments?.filter { $0.endTime < middle }
            second.segments = document.segments?.filter { $0.startTime > middle }
            let speakers = Set((document.segments ?? []).compactMap(\.speaker)).sorted()
            first.speakerNames = Dictionary(uniqueKeysWithValues: speakers.map { ("\($0)", "Persona \($0)") })
            let start = Date()
            await voices.learn(first)
            let learnt = Date()
            let found = await voices.names(for: second, audio: second.sourceURL) ?? [:]
            let right = found.filter { $1 == "Persona \($0)" }.count
            report.append("\(document.id.uuidString.prefix(4)): \(speakers.count) speakers, \(voices.people.count) learnt in "
                + "\(Int(learnt.timeIntervalSince(start) * 1000)) ms; second half: \(right) right, \(found.count - right) wrong, "
                + "\(Int(Date().timeIntervalSince(learnt) * 1000)) ms \(found.filter { $1 != "Persona \($0)" }.map { "\($0) sounds like \($1.suffix(2))" })")
            for other in documents where other.id != document.id {
                let names = await voices.names(for: other, audio: other.sourceURL) ?? [:]
                if !names.isEmpty { report.append("  in \(other.id.uuidString.prefix(4)): \(names.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value.suffix(2))" })") }
            }
            voices.forgetEveryone()
            XCTAssertEqual(voices.people, [])
        }
        try report.joined(separator: "\n").write(toFile: output, atomically: true, encoding: .utf8)
    }
}
