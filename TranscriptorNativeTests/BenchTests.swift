import XCTest
@testable import TranscriptorNative

final class BenchTests: XCTestCase {
    func testPhaseClockAddsRepeatedPhasesAndIgnoresUpdates() {
        var time = 0.0
        let clock = PhaseClock(now: { time })
        clock.enter("preprocessing"); time = 2
        clock.enter("transcribing"); time = 5
        clock.enter("transcribing"); time = 7
        clock.enter("preprocessing"); time = 8
        XCTAssertEqual(clock.finish(), ["preprocessing": 3, "transcribing": 5])
    }

    func testFillersDependOnTheLanguage() {
        XCTAssertEqual(BenchTextMetrics.fillerCount(in: "Eh, bueno, em... vale. Hmm.", language: "es"), 3)
        XCTAssertEqual(BenchTextMetrics.fillerCount(in: "Um, yes, uh, no.", language: "en"), 2)
        XCTAssertEqual(BenchTextMetrics.fillerCount(in: "Um homem em casa.", language: "pt"), 0)
    }

    func testWordSpansFallBackToTheSegment() {
        let timed = TranscriptionSegment(startTime: 0, endTime: 4, text: "hola",
                                         words: [.init(start: 1, end: 2, text: "hola")])
        let untimed = TranscriptionSegment(startTime: 5, endTime: 6, text: "adiós")
        XCTAssertEqual(BenchTextMetrics.wordSpans(of: [timed, untimed]),
                       [TimeSpan(start: 1, end: 2), TimeSpan(start: 5, end: 6)])
    }

    func testDiarizerKeepsOneSpeakerAtATime() {
        XCTAssertTrue(SpeakerDiarizationService.configuration.postProcessing.exclusiveSegments)
    }
}
