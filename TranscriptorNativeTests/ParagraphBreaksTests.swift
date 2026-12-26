import XCTest
@testable import TranscriptorNative

final class ParagraphBreaksTests: XCTestCase {

    func testDoesNotSplitShortSpeakerTurns() {
        // 5 sentences -> less than minSentencesToSplit (6), should not split
        let segments = (0..<5).map { i in
            TranscriptionSegment(
                startTime: Double(i) * 2.0,
                endTime: Double(i) * 2.0 + 1.0,
                text: "Frase número \(i + 1).",
                speaker: 0
            )
        }
        let breaks = ParagraphBreaks.breakIDs(for: segments, language: "es")
        XCTAssertTrue(breaks.isEmpty)
    }

    func testSplitsEveryThreeSentencesWhenSixOrMore() {
        // 7 segments with 1 sentence each -> breaks before 4th (index 3) and 7th (index 6)
        let segments = (0..<7).map { i in
            TranscriptionSegment(
                startTime: Double(i) * 2.0,
                endTime: Double(i) * 2.0 + 1.0,
                text: "Frase \(i + 1).",
                speaker: 0
            )
        }
        let breaks = ParagraphBreaks.breakIDs(for: segments, language: "es")
        XCTAssertEqual(breaks, Set([segments[3].id, segments[6].id]))
    }

    func testSpeakerChangeAlwaysStartsParagraph() {
        // speakers 0, 0, 1 -> break before 3rd (index 2)
        let segments = [
            TranscriptionSegment(startTime: 0.0, endTime: 1.0, text: "Hola.", speaker: 0),
            TranscriptionSegment(startTime: 1.2, endTime: 2.0, text: "¿Cómo estás?", speaker: 0),
            TranscriptionSegment(startTime: 2.2, endTime: 3.0, text: "Muy bien, gracias.", speaker: 1)
        ]
        let breaks = ParagraphBreaks.breakIDs(for: segments, language: "es")
        XCTAssertEqual(breaks, Set([segments[2].id]))
    }

    func testLongSilenceAfterSentenceBreaks() {
        // Gap of 3.0s after "Fin." -> break
        let segA0 = TranscriptionSegment(startTime: 0.0, endTime: 1.0, text: "Fin.", speaker: 0)
        let segA1 = TranscriptionSegment(startTime: 4.0, endTime: 5.0, text: "Siguiente.", speaker: 0)
        let breaksA = ParagraphBreaks.breakIDs(for: [segA0, segA1], language: "es")
        XCTAssertEqual(breaksA, Set([segA1.id]))

        // Gap of 3.0s after "y" (does not end sentence) -> no break
        let segB0 = TranscriptionSegment(startTime: 0.0, endTime: 1.0, text: "y", speaker: 0)
        let segB1 = TranscriptionSegment(startTime: 4.0, endTime: 5.0, text: "entonces...", speaker: 0)
        let breaksB = ParagraphBreaks.breakIDs(for: [segB0, segB1], language: "es")
        XCTAssertTrue(breaksB.isEmpty)
    }

    func testPlainTextParagraphsKeepExistingBreaks() {
        let input = "A. B.\n\nC."
        let paragraphs = ParagraphBreaks.paragraphs(fromPlainText: input, language: "en")
        XCTAssertEqual(paragraphs, ["A. B.", "C."])
    }

    func testCJKParagraphJoiningWithoutSpaces() {
        let segments = [
            TranscriptionSegment(startTime: 0.0, endTime: 1.0, text: "你好。", speaker: 0),
            TranscriptionSegment(startTime: 1.2, endTime: 2.0, text: "这是第一句。", speaker: 0),
            TranscriptionSegment(startTime: 2.2, endTime: 3.0, text: "这是第二句。", speaker: 1)
        ]
        let paragraphs = ParagraphBreaks.paragraphs(for: segments, language: "zh")
        XCTAssertEqual(paragraphs, ["你好。这是第一句。", "这是第二句。"])
    }

    func testPlainTextSplitsLongBlockEveryThreeSentences() {
        let input = "One. Two. Three. Four. Five. Six. Seven."
        let paragraphs = ParagraphBreaks.paragraphs(fromPlainText: input, language: "en")
        XCTAssertEqual(paragraphs, ["One. Two. Three.", "Four. Five. Six.", "Seven."])
    }

    func testParagraphsForSegmentsChunksCorrectly() {
        let segments = (0..<7).map { i in
            TranscriptionSegment(
                startTime: Double(i) * 2.0,
                endTime: Double(i) * 2.0 + 1.0,
                text: "Frase \(i + 1).",
                speaker: 0
            )
        }
        let paragraphs = ParagraphBreaks.paragraphs(for: segments, language: "es")
        XCTAssertEqual(paragraphs.count, 3)
        XCTAssertEqual(paragraphs[0], "Frase 1. Frase 2. Frase 3.")
        XCTAssertEqual(paragraphs[1], "Frase 4. Frase 5. Frase 6.")
        XCTAssertEqual(paragraphs[2], "Frase 7.")
    }

    func testIgnoresDeletedSegments() {
        let seg0 = TranscriptionSegment(startTime: 0.0, endTime: 1.0, text: "Uno.", speaker: 0, isDeleted: false)
        let seg1 = TranscriptionSegment(startTime: 1.1, endTime: 2.0, text: "Borrado.", speaker: 1, isDeleted: true)
        let seg2 = TranscriptionSegment(startTime: 2.1, endTime: 3.0, text: "Dos.", speaker: 0, isDeleted: false)

        // Between seg0 and seg2, speaker is 0 and 0, so no speaker change if seg1 is ignored.
        let breaks = ParagraphBreaks.breakIDs(for: [seg0, seg1, seg2], language: "es")
        XCTAssertTrue(breaks.isEmpty)
    }

    func testEmptySegmentsReturnEmpty() {
        XCTAssertEqual(ParagraphBreaks.breakIDs(for: [], language: "es"), Set())
        XCTAssertEqual(ParagraphBreaks.paragraphs(for: [], language: "es"), [])
        XCTAssertEqual(ParagraphBreaks.paragraphs(fromPlainText: "", language: "es"), [])
        XCTAssertEqual(ParagraphBreaks.paragraphs(fromPlainText: "   \n\n   \n", language: "es"), [])
    }

    func testAParagraphEndsWhereTheSpeakerStops() {
        var start = 0.0
        let segments = (0..<8).map { index in
            // A clear pause after the fourth sentence.
            defer { start += index == 3 ? 3 : 1.1 }
            return TranscriptionSegment(startTime: start, endTime: start + 1, text: "Frase \(index + 1).", speaker: 0)
        }
        XCTAssertEqual(ParagraphBreaks.breakIDs(for: segments, language: "es"), [segments[4].id, segments[7].id])
    }

    func testASingleLineBreakIsKept() {
        XCTAssertEqual(ParagraphBreaks.paragraphs(fromPlainText: "A.\nB.", language: "es"), ["A.\nB."])
    }
}
