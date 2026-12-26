import XCTest
@testable import TranscriptorNative

final class WordSentenceGroupingTests: XCTestCase {

    func testCutsAtFifteenWords() {
        let words = (0..<20).map {
            WordSentenceGrouping.TimedWord(start: Double($0), end: Double($0) + 0.5, text: "w\($0)")
        }
        let segs = WordSentenceGrouping.segments(from: words, language: "en")
        XCTAssertEqual(segs.map { $0.words?.count }, [15, 5])
    }

    func testCutsOnSilenceOfOnePointFiveSeconds() {
        // Gap of 1.49s should not cut
        let noCutWords = [
            WordSentenceGrouping.TimedWord(start: 0.0, end: 1.0, text: "Hola"),
            WordSentenceGrouping.TimedWord(start: 2.49, end: 3.0, text: "mundo")
        ]
        let noCutSegs = WordSentenceGrouping.segments(from: noCutWords, language: "es")
        XCTAssertEqual(noCutSegs.count, 1)

        // Gap of 1.50s should cut
        let cutWords = [
            WordSentenceGrouping.TimedWord(start: 0.0, end: 1.0, text: "Hola"),
            WordSentenceGrouping.TimedWord(start: 2.50, end: 3.0, text: "mundo")
        ]
        let cutSegs = WordSentenceGrouping.segments(from: cutWords, language: "es")
        XCTAssertEqual(cutSegs.count, 2)
        XCTAssertEqual(cutSegs[0].text, "Hola")
        XCTAssertEqual(cutSegs[1].text, "mundo")
        XCTAssertEqual(cutSegs[0].startTime, 0.0)
        XCTAssertEqual(cutSegs[0].endTime, 1.0)
        XCTAssertEqual(cutSegs[1].startTime, 2.50)
        XCTAssertEqual(cutSegs[1].endTime, 3.0)
    }

    func testAbbreviationDoesNotEndSegment() {
        let words = [
            WordSentenceGrouping.TimedWord(start: 0.0, end: 0.4, text: "Habló"),
            WordSentenceGrouping.TimedWord(start: 0.5, end: 0.7, text: "el"),
            WordSentenceGrouping.TimedWord(start: 0.8, end: 1.1, text: "Sr."),
            WordSentenceGrouping.TimedWord(start: 1.2, end: 1.7, text: "García.")
        ]
        let segs = WordSentenceGrouping.segments(from: words, language: "es")
        XCTAssertEqual(segs.count, 1)
        XCTAssertEqual(segs.first?.text, "Habló el Sr. García.")
    }

    func testJoinsCJKWithoutSpacesAndKoreanWithSpaces() {
        XCTAssertEqual(WordSentenceGrouping.join(["你好", "世界"]), "你好世界")
        XCTAssertEqual(WordSentenceGrouping.join(["안녕", "하세요"]), "안녕 하세요")
        XCTAssertEqual(WordSentenceGrouping.join(["Hola", ",", "¿", "qué", "tal", "?"]), "Hola, ¿qué tal?")
    }
}
