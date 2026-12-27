import XCTest
@testable import TranscriptorNative

final class MeetingTranscriptMergerTests: XCTestCase {
    /// Two people that speak at once are both kept.
    func testKeepsBothWhenTheySpeakAtOnce() {
        let merged = MeetingTranscriptMerger.merge(
            microphone: [segment(1, 4, "Yo creo que deberíamos esperar")],
            system: [segment(0, 5, "El informe se entrega el lunes por la tarde", speaker: 0), segment(5, 7, "De acuerdo", speaker: 1)])
        XCTAssertEqual(merged.segments.map(\.text), ["El informe se entrega el lunes por la tarde", "Yo creo que deberíamos esperar", "De acuerdo"])
        XCTAssertEqual(merged.segments.map(\.speaker), [0, 1, 2])
        XCTAssertEqual(merged.me, 1)
        XCTAssertNil(merged.others)
    }

    func testDropsTheEchoOfTheLoudspeakers() {
        let system = [segment(0, 2, "El informe se entrega"), segment(2, 4, "el lunes por la tarde.")]
        let merged = MeetingTranscriptMerger.merge(
            microphone: [segment(0.1, 4.1, "el informe, se entrega el lunes por la carde"), segment(6, 7, "Perfecto")], system: system)
        XCTAssertEqual(merged.segments.map(\.text), system.map(\.text) + ["Perfecto"])
        XCTAssertEqual(merged.me, 1)
        XCTAssertEqual(merged.others, 0)
    }

    /// The end of what the Mac plays, stuck to the beginning of what the person says.
    func testDropsTheEchoedWordsOfASegment() throws {
        let system = [timed(0, "el terremoto no alcanzó la magnitud")]
        let kept = MeetingTranscriptMerger.removingEcho(from: [timed(1.1, "no alcanzaba la magnitud yo no lo sabía")], of: system)
        let segment = try XCTUnwrap(kept.first)
        XCTAssertEqual(segment.text, "yo no lo sabía")
        XCTAssertEqual(segment.words?.count, 4)
        XCTAssertEqual(segment.startTime, 3.1, accuracy: 0.001)
    }

    /// Two people can say a couple of the same words at once.
    func testKeepsAFewWordsInCommon() {
        let said = timed(0, "creo que la parte de la entrega va bien")
        let kept = MeetingTranscriptMerger.removingEcho(from: [said], of: [timed(1, "ayer vi parte de otra cosa")])
        XCTAssertEqual(kept, [said])
    }

    /// The same words at another moment are an answer, not an echo.
    func testKeepsWhatIsRepeatedLater() {
        let merged = MeetingTranscriptMerger.merge(
            microphone: [segment(4, 5, "el lunes por la tarde")], system: [segment(0, 2, "el lunes por la tarde")])
        XCTAssertEqual(merged.segments.count, 2)
    }

    func testOnlyOneTrackHasSpeech() {
        let onlyMe = MeetingTranscriptMerger.merge(microphone: [segment(0, 1, "hola")], system: [])
        XCTAssertEqual(onlyMe.me, 0)
        XCTAssertNil(onlyMe.others)
        let onlyOthers = MeetingTranscriptMerger.merge(microphone: [], system: [segment(0, 1, "hola", speaker: 0)])
        XCTAssertNil(onlyOthers.me)
        XCTAssertEqual(onlyOthers.segments.map(\.speaker), [0])
    }

    /// Someone that the detection could not place is not given to anybody.
    func testUnplacedSpeechHasNoSpeaker() {
        let merged = MeetingTranscriptMerger.merge(
            microphone: [segment(2, 3, "vale")], system: [segment(0, 1, "hola", speaker: 0), segment(4, 5, "adiós")])
        XCTAssertEqual(merged.segments.map(\.speaker), [0, 1, nil])
        XCTAssertNil(merged.others)
    }

    func testSeveralPeopleShareTheMicrophone() {
        let merged = MeetingTranscriptMerger.merge(
            microphone: [segment(0, 1, "hola", speaker: 0), segment(1, 2, "buenas", speaker: 1)], system: [segment(3, 4, "qué tal", speaker: 0)])
        XCTAssertEqual(merged.segments.map(\.speaker), [0, 1, 2])
        XCTAssertNil(merged.me)
    }

    /// The number of the user is of both sides together.
    func testKeepsTheNumberOfPeople() {
        let microphone = [segment(0, 5, "uno", speaker: 0), segment(5, 6, "dos", speaker: 1)]
        let system = [segment(10, 14, "tres", speaker: 0), segment(14, 17, "cuatro", speaker: 1)]
        func speakers(_ people: Int) -> [Int?] {
            MeetingTranscriptMerger.merge(microphone: microphone, system: system, people: people).segments.map(\.speaker)
        }
        XCTAssertEqual(speakers(4), [0, 1, 2, 3])
        XCTAssertEqual(speakers(3), [0, 0, 1, 2])
        XCTAssertEqual(speakers(2), [0, 0, 1, 1])
    }

    func testSpeechWithoutTextIgnoresTheEcho() {
        let spans = MeetingTranscriptMerger.unheard(
            microphone: [TimeSpan(start: 0, end: 3), TimeSpan(start: 10, end: 13)], system: [TimeSpan(start: 5, end: 8)],
            systemSegments: [segment(0, 4, "suena en los altavoces")])
        XCTAssertEqual(spans, [TimeSpan(start: 5, end: 8), TimeSpan(start: 10, end: 13)])
    }

    /// A word every half second.
    private func timed(_ start: Double, _ text: String) -> TranscriptionSegment {
        let words = text.components(separatedBy: " ").enumerated().map { index, word in
            TranscriptionSegment.WordTimestamp(start: start + Double(index) * 0.5, end: start + Double(index) * 0.5 + 0.4, text: word)
        }
        return TranscriptionSegment(startTime: start, endTime: words.last!.end, text: text, words: words)
    }

    private func segment(_ start: Double, _ end: Double, _ text: String, speaker: Int? = nil) -> TranscriptionSegment {
        TranscriptionSegment(startTime: start, endTime: end, text: text, speaker: speaker)
    }
}
