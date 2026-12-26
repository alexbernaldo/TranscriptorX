import XCTest
@testable import TranscriptorNative

final class SpeechCoverageTests: XCTestCase {
    private func span(_ start: TimeInterval, _ end: TimeInterval) -> TimeSpan { TimeSpan(start: start, end: end) }

    func testShortPausesAreIgnoredAndLongGapsAreFound() {
        let words = [span(0, 1), span(2.9, 4), span(6.1, 10)]
        XCTAssertEqual(SpeechCoverage.uncovered(speech: [span(0, 10)], words: words), [span(4, 6.1)])
    }

    func testSpeechWithoutWordsIsUncoveredAndSilenceIsNot() {
        let speech = [span(0, 3), span(20, 25)]
        XCTAssertEqual(SpeechCoverage.uncovered(speech: speech, words: [span(0, 3)]), [span(20, 25)])
        XCTAssertTrue(SpeechCoverage.uncovered(speech: [], words: [span(0, 3)]).isEmpty)
    }

    func testWordsAcrossTheEdgesCountOnlyInside() {
        XCTAssertEqual(SpeechCoverage.uncovered(speech: [span(10, 20)], words: [span(8, 11), span(15, 30)]), [span(11, 15)])
    }

    func testOverlappingSpansAreMerged() {
        XCTAssertEqual(SpeechCoverage.merged([span(5, 8), span(0, 2), span(1, 3), span(4, 4)]), [span(0, 3), span(5, 8)])
    }
}
