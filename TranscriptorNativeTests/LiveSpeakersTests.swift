import AVFoundation
import XCTest
@testable import TranscriptorNative

/// Who speaks while it is recorded.
final class LiveSpeakersTests: XCTestCase {
    func testTheTimelineSaysWhoSpeaksMost() {
        var timeline = SpeakerTimeline(stepSeconds: 0.1)
        let first: [Float] = [0.9, 0.2], second: [Float] = [0.6, 0.8], silence: [Float] = [0.1, 0.1]
        timeline.add([first, second, silence].flatMap { frame in (0..<100).flatMap { _ in frame } }, speakers: 2, frameSeconds: 0.01, minimum: 0.5)
        XCTAssertEqual(timeline.end, 3, accuracy: 0.001)
        XCTAssertEqual(timeline.speaker(at: 0.5), 0)
        XCTAssertEqual(timeline.speaker(at: 1.5), 1)
        XCTAssertEqual(timeline.speaker(at: 2.4), 1, "a word in a pause is of the nearest voice")
        XCTAssertNil(timeline.speaker(at: 5))
    }

    func testTheTextIsSplitWhereTheVoiceChanges() {
        var turns = LiveTurns()
        turns.update("Hola a todos", at: 1)
        turns.update("Hola a todos buenos días Marta", at: 2)
        let all = turns.turns(with: timeline([5, 5, 5, 5, 5, 5, 5, 5, 5, 5, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2]))
        XCTAssertEqual(all.map(\.text), ["Hola a todos", "buenos días Marta"])
        XCTAssertEqual(all.map(\.speaker), [0, 1], "numbered as they appear")
    }

    func testWhatHasNoVoiceYetGoesWithTheLastOne() {
        var turns = LiveTurns()
        turns.update("uno dos tres cuatro", at: 4)
        XCTAssertEqual(turns.turns(with: timeline(Array(repeating: 1, count: 10))).map(\.text), ["uno dos tres cuatro"])
        XCTAssertEqual(turns.turns(with: timeline([])).map(\.speaker), [nil])
    }

    func testOneWordAloneIsNotATurn() {
        var turns = LiveTurns()
        turns.update("a b c d e", at: 5)
        let steps = Array(repeating: 0, count: 20) + Array(repeating: 1, count: 10) + Array(repeating: 0, count: 20)
        XCTAssertEqual(turns.turns(with: timeline(steps)).map(\.text), ["a b c d e"])
    }

    func testACorrectedTextKeepsTheTimesOfWhatIsTheSame() {
        var turns = LiveTurns()
        turns.update("uno dos", at: 1)
        turns.update("uno dos tres", at: 2)
        turns.update("uno dos trece y más", at: 3)
        XCTAssertEqual(turns.turns(with: timeline(Array(repeating: 0, count: 10) + Array(repeating: 1, count: 20))).map(\.text), ["uno dos", "trece y más"])
    }

    func testTheChangeOfVoiceGoesToTheEndOfTheSentence() {
        let steps = Array(repeating: 0, count: 40) + Array(repeating: 1, count: 40)
        for text in ["tengo ya todas las pantallas. Muy bien Marcos", "tengo todas las pantallas. Muy bien hecho Marcos"] {
            var turns = LiveTurns()
            turns.update(text, at: 8)
            XCTAssertEqual(turns.turns(with: timeline(steps)).first?.text.last, ".", text)
        }
    }

    func testTheLiveTextIsADocument() {
        var turns = LiveTurns()
        turns.update("Hola, ¿qué tal?", at: 2)
        turns.update("Hola, ¿qué tal? Muy bien. Empezamos", at: 4)
        let voices = timeline(Array(repeating: 3, count: 20) + Array(repeating: 1, count: 20))
        let segments = turns.segments(with: voices)
        XCTAssertEqual(segments.map(\.text), ["Hola, ¿qué tal?", "Muy bien.", "Empezamos"])
        XCTAssertEqual(segments.map(\.speaker), [0, 1, 1])
        XCTAssertEqual(segments.first?.startTime, 0)
        for (one, next) in zip(segments, segments.dropFirst()) {
            XCTAssertLessThan(one.startTime, one.endTime)
            XCTAssertEqual(one.endTime, next.startTime)
        }
        XCTAssertEqual(turns.segments(with: timeline([])).compactMap(\.speaker), [], "one voice is not a conversation")
    }

    func testEachMarkHasItsStar() {
        var turns = LiveTurns()
        turns.update("uno dos tres cuatro", at: 4)
        let one = turns.turns(with: timeline([]), marks: [1.2, 1.3, 9])
        XCTAssertEqual(one.map(\.speaker), [nil])
        XCTAssertEqual(one.first?.stars, [3, 3, 19], "also two in the same word, and one that nobody has answered yet")
        let two = turns.turns(with: timeline(Array(repeating: 0, count: 20) + Array(repeating: 1, count: 20)), marks: [3, 1.8])
        XCTAssertEqual(two.map(\.text), ["uno dos", "tres cuatro"])
        XCTAssertEqual(two.map(\.stars), [[7], [4]])
        XCTAssertEqual(LiveTurns().turns(with: timeline([]), marks: [1]), [])
    }

    /// Both speak at once: each one keeps all its words.
    func testNobodyCoversTheOther() {
        func timed(_ text: String, from start: TimeInterval) -> [WordSentenceGrouping.TimedWord] {
            text.split(separator: " ").enumerated().map { .init(start: start + Double($0) * 0.3, end: start + Double($0) * 0.3 + 0.25, text: String($1)) }
        }
        var own = LiveTurns(), others = LiveTurns()
        own.update("Yo creo que el jueves. Lo envío yo.", at: 5)
        own.settle(timed("Yo creo que el jueves.", from: 1) + timed("Lo envío yo.", from: 4))
        others.update("Mejor el viernes por la tarde.", at: 5)
        others.settle(timed("Mejor el viernes por la tarde.", from: 1.4))
        let merged = MeetingTranscriptMerger.merge(microphone: own.segments(with: timeline([])), system: others.segments(with: timeline([])))
        XCTAssertEqual(merged.segments.map(\.text), ["Yo creo que el jueves.", "Mejor el viernes por la tarde.", "Lo envío yo."])
        XCTAssertEqual(merged.names, ["0": TXL.t("speakers.me", "Yo"), "1": TXL.t("speakers.others", "Los demás")])
        let turns = LiveTurns.turns(of: merged.segments, marks: [2.1, 4.1])
        XCTAssertEqual(turns.map(\.speaker), [0, 1, 0])
        XCTAssertEqual(turns.map(\.stars), [[], [16], [2]], "after «viernes» and after «Lo»")
    }

    /// Two people at the microphone and two in the call, while it is recorded.
    func testSeveralPeopleAtEachSide() async {
        let conversation = LiveConversation(voices: 2)
        var own = NemotronStreamingEngine.LiveVoice(), others = own
        (own.text, others.text) = ("Hola a todos. Buenos días Marta.", "Se oye bien. Aquí también bien.")
        _ = await conversation.update(0, with: own, at: 4)
        _ = await conversation.update(1, with: others, at: 4)
        let two = timeline(Array(repeating: 0, count: 20) + Array(repeating: 1, count: 20)), one = timeline(Array(repeating: 0, count: 40))
        await conversation.speak([two, two])
        let all = await conversation.snapshot(marks: [])
        XCTAssertEqual(Set(all.segments.compactMap(\.speaker)).count, 4)
        XCTAssertEqual(all.names, [:], "nobody knows who the user is")
        await conversation.speak([one, one])
        let alone = await conversation.snapshot(marks: [])
        XCTAssertEqual(alone.names, ["0": TXL.t("speakers.me", "Yo")], "the other one is a speaker, and not the others")
    }

    func testTheTimesOfTheEndAreExact() {
        var turns = LiveTurns()
        turns.update("Hola a todos. Empezamos ya.", at: 10)
        turns.settle([("Hola", 0.4, 0.8), ("a", 0.8, 0.9), ("todos.", 1, 1.5), ("Empezamos", 4, 4.6), ("ya.", 4.7, 5)].map { .init(start: $0.1, end: $0.2, text: $0.0) })
        let segments = turns.segments(with: timeline([]))
        XCTAssertEqual(segments.map(\.text), ["Hola a todos.", "Empezamos ya."])
        XCTAssertEqual(segments.map(\.startTime), [0.4, 4])
        XCTAssertEqual(segments.map(\.endTime), [1.5, 5])
    }

    func testWithoutFullStopsItIsCutAtThePauses() {
        var turns = LiveTurns()
        turns.update("uno dos", at: 1)
        turns.update("uno dos tres cuatro", at: 9)
        XCTAssertGreaterThan(turns.segments(with: timeline([])).count, 1)
    }

    @MainActor
    func testTheQuickTextKeepsWhatIsKnownOfTheMeeting() {
        var document = Transcription(title: "Reunión", text: "", language: Transcription.noLanguage, duration: 20)
        var settings = TranscriptionSettings.default
        settings.language = "auto"
        settings.recording = RecordingDetails(title: nil, guests: ["Marta"], marks: [6])
        document.pendingSettings = settings
        let segments = [("Hola, vamos a empezar la reunión de hoy", 0), ("Muy bien, tengo los datos del mes pasado", 1)].enumerated().map { index, turn in
            TranscriptionSegment(startTime: Double(index) * 5, endTime: Double(index) * 5 + 5, text: turn.0, speaker: turn.1)
        }
        let frames = (0..<100).map { EnergyFrame(mic: $0 < 50 ? 0.2 : 0.001, system: $0 < 50 ? 0.001 : 0.2) }
        document.write(LiveText(segments: segments, modelId: "nemotron"), energy: EnergyProfile(frames: frames))
        XCTAssertEqual(document.marks, [6])
        XCTAssertFalse(document.canImprove, "without its audio")
        document.recordingURL = URL(fileURLWithPath: "/tmp/a.wav")
        document.sourceURL = document.recordingURL
        XCTAssertTrue(document.canImprove)
        document.pendingSettings = nil
        XCTAssertFalse(document.canImprove, "it is already improved")
        XCTAssertEqual(document.language, "es")
        XCTAssertEqual(document.speakerNames, ["0": TXL.t("speakers.me", "Yo"), "1": "Marta"])
        XCTAssertEqual(document.segments?.map(\.isFavorite), [false, true])
        XCTAssertTrue(HistoryItem(document).isTranscribed)
    }

    func testChineseHasNoSpaces() {
        var turns = LiveTurns()
        turns.update("你好", at: 1)
        turns.update("你好谢谢", at: 2)
        XCTAssertEqual(turns.turns(with: timeline(Array(repeating: 0, count: 10) + Array(repeating: 1, count: 10))).map(\.text), ["你好", "谢谢"])
    }

    private func timeline(_ speakers: [Int]) -> SpeakerTimeline {
        var timeline = SpeakerTimeline(stepSeconds: 0.1)
        timeline.add(speakers.flatMap { speaker in (0..<8).map { $0 == speaker ? 1 : 0 } }, speakers: 8, frameSeconds: 0.1, minimum: 0.5)
        return timeline
    }
}
