import XCTest
@testable import TranscriptorNative

final class SpeakerAssignmentTests: XCTestCase {
    typealias Word = TranscriptionSegment.WordTimestamp

    private func turn(_ s: Double, _ e: Double, _ l: String) -> SpeakerTurn { SpeakerTurn(start: s, end: e, label: l) }

    func testWholeSegmentsTakeTheLargestOverlapAndAreNumberedByAppearance() {
        let segs = [
            TranscriptionSegment(startTime: 0, endTime: 4, text: "Hola"),
            TranscriptionSegment(startTime: 4, endTime: 8, text: "Qué tal"),
            TranscriptionSegment(startTime: 8, endTime: 12, text: "Bien"),
        ]
        let turns = [turn(0, 4.2, "S7"), turn(4.2, 8, "S2"), turn(8, 12, "S7")]
        let out = SpeakerAssignment.assign(segs, turns: turns)
        XCTAssertEqual(out.map(\.speaker), [0, 1, 0])
        XCTAssertEqual(out.map(\.id), segs.map(\.id))
    }

    func testWithANumberOfSpeakersNobodyIsLeftOut() {
        let segments = [TranscriptionSegment(startTime: 0, endTime: 4, text: "Hola"), TranscriptionSegment(startTime: 10, endTime: 12, text: "Bien")]
        let turns = [turn(0, 4, "A"), turn(20, 24, "B")]
        XCTAssertEqual(SpeakerAssignment.assign(segments, turns: turns).map(\.speaker), [0, nil])
        XCTAssertEqual(SpeakerAssignment.assign(segments, turns: turns, isCounted: true).map(\.speaker), [0, 0])
    }

    func testSegmentIsSplitWhereTheSpeakerChanges() {
        let words = [
            Word(start: 0.0, end: 0.4, text: "Muchas"), Word(start: 0.5, end: 0.9, text: "gracias"),
            Word(start: 1.0, end: 1.3, text: "Marta."), Word(start: 2.0, end: 2.3, text: "Bueno,"),
            Word(start: 2.4, end: 2.8, text: "yo"), Word(start: 2.9, end: 3.4, text: "creo"),
        ]
        let seg = TranscriptionSegment(startTime: 0, endTime: 3.5, text: "Muchas gracias Marta. Bueno, yo creo", words: words)
        let out = SpeakerAssignment.assign([seg], turns: [turn(0, 1.6, "A"), turn(1.8, 3.6, "B")])
        XCTAssertEqual(out.count, 2)
        XCTAssertEqual(out.map(\.text), ["Muchas gracias Marta.", "Bueno, yo creo"])
        XCTAssertEqual(out.map(\.speaker), [0, 1])
        XCTAssertEqual(out[0].id, seg.id)
        XCTAssertEqual(out[0].startTime, 0)
        XCTAssertEqual(out[0].endTime, 1.3, accuracy: 0.001)
        XCTAssertEqual(out[1].startTime, 2.0, accuracy: 0.001)
        XCTAssertEqual(out[1].endTime, 3.5)
        XCTAssertEqual(out[1].words?.count, 3)
    }

    func testSingleMisalignedWordDoesNotCreateASegment() {
        let words = (0..<5).map { Word(start: Double($0), end: Double($0) + 0.8, text: "w\($0)") }
        let seg = TranscriptionSegment(startTime: 0, endTime: 5, text: "w0 w1 w2 w3 w4", words: words)
        // Word 2 falls in B's turn: absorbed by A.
        let out = SpeakerAssignment.assign([seg], turns: [turn(0, 2, "A"), turn(2, 2.9, "B"), turn(2.9, 5, "A")])
        XCTAssertEqual(out.count, 1)
        XCTAssertEqual(out[0].speaker, 0)
    }

    func testSilenceTakesTheNearestTurnWithinOneSecond() {
        XCTAssertEqual(SpeakerAssignment.label(for: 5.2, 5.4, in: [turn(0, 5, "A"), turn(8, 9, "B")]), "A")
        XCTAssertNil(SpeakerAssignment.label(for: 6.5, 6.6, in: [turn(0, 5, "A"), turn(8, 9, "B")]))
    }

    func testNoTurnsLeavesSegmentsUntouched() {
        let seg = TranscriptionSegment(startTime: 0, endTime: 1, text: "Hola", speaker: 3)
        XCTAssertEqual(SpeakerAssignment.assign([seg], turns: []).first?.speaker, 3)
    }
}
