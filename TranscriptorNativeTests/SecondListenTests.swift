import XCTest
@testable import TranscriptorNative

final class SecondListenTests: XCTestCase {
    private typealias Word = WordSentenceGrouping.TimedWord

    private func word(_ text: String, _ start: TimeInterval, _ end: TimeInterval) -> Word {
        Word(start: start, end: end, text: text)
    }

    private let written = [Word(start: 0, end: 1, text: "Hola,"), Word(start: 6, end: 7, text: "adiós.")]
    private let speech = [TimeSpan(start: 0, end: 7)]

    func testInsertsOnlyTheWordsInsideTheGap() async throws {
        var asked: [TimeSpan] = []
        let outcome = try await SecondListen.recover(written, speech: speech, duration: 7) { span in
            asked.append(span)
            return [self.word("hola", 0.2, 0.9), self.word("¿qué", 1.5, 3), self.word("tal?", 3, 5.5), self.word("adiós", 6.1, 6.9)]
        }
        XCTAssertEqual(asked, [TimeSpan(start: 0, end: 7)])
        XCTAssertEqual(outcome.words.map(\.text), ["Hola,", "¿qué", "tal?", "adiós."])
        XCTAssertTrue(outcome.unheard.isEmpty)
    }

    func testDoesNotRepeatTheWordsAtTheEdges() async throws {
        let outcome = try await SecondListen.recover(written, speech: speech, duration: 7) { _ in
            [self.word("Hola", 1.1, 1.4), self.word("sí", 2, 5), self.word("adiós", 5.6, 5.95)]
        }
        XCTAssertEqual(outcome.words.map(\.text), ["Hola,", "sí", "adiós."])
    }

    func testKeepsWhatIsStillWithoutText() async throws {
        let outcome = try await SecondListen.recover(written, speech: speech, duration: 7) { _ in [] }
        XCTAssertEqual(outcome.words, written)
        XCTAssertEqual(outcome.unheard, [TimeSpan(start: 1, end: 6)])
    }

    func testDoesNotListenAgainWhenEverythingHasText() async throws {
        let outcome = try await SecondListen.recover(written, speech: [TimeSpan(start: 0, end: 2.9)], duration: 7) { _ in
            XCTFail("nothing to recover")
            return []
        }
        XCTAssertTrue(outcome.unheard.isEmpty)
    }

    /// Runs the detector included in the app.
    func testDetectorHearsNothingInSilence() async throws {
        let silence = [Float](repeating: 0, count: 3 * AudioLoader.speechSampleRate)
        let speech = try await SpeechDetector.shared.speech(in: silence)
        XCTAssertTrue(speech.isEmpty)
    }
}

final class HesitationFilterTests: XCTestCase {
    private func text(_ words: [String], _ style: TranscriptStyle, language: String = "es") -> String {
        let timed = words.enumerated().map {
            WordSentenceGrouping.TimedWord(start: Double($0), end: Double($0) + 0.5, text: $1)
        }
        return TranscriptAssembler.segments(from: timed, language: language, style: style).map(\.text).joined(separator: " ")
    }

    func testCleanTextDropsFillersAndLiteralKeepsThem() {
        let words = ["Eh,", "bueno,", "creo", "que,", "eh,", "llegamos,", "mmm.", "Vale,", "¿eh?"]
        XCTAssertEqual(text(words, .clean), "Bueno, creo que, llegamos. Vale, ¿eh?")
        XCTAssertEqual(text(words, .literal), "Eh, bueno, creo que, eh, llegamos, mmm. Vale, ¿eh?")
    }

    func testOnlyFillersLeaveNothing() {
        XCTAssertEqual(text(["Eh."], .clean), "")
    }

    func testRealWordsOfOtherLanguagesStay() {
        XCTAssertEqual(text(["Um", "homem."], .clean, language: "pt"), "Um homem.")
    }
}

final class WordConfidenceTests: XCTestCase {
    func testOnlyUnsureWordsKeepTheirConfidence() throws {
        let segments = WordSentenceGrouping.segments(from: [
            .init(start: 0, end: 1, text: "Hola", confidence: 0.95), .init(start: 1, end: 2, text: "Kubernetis.", confidence: 0.4),
        ], language: "es")
        XCTAssertEqual(segments[0].words?.map(\.confidence), [nil, 0.4])
        let decoded = try JSONDecoder().decode([TranscriptionSegment].self, from: JSONEncoder().encode(segments))
        XCTAssertEqual(decoded, segments)
    }

    func testWordsSavedByEarlierVersionsStillDecode() throws {
        let word = try JSONDecoder().decode(
            TranscriptionSegment.WordTimestamp.self, from: Data(#"{"start":0,"end":1,"text":"Hola"}"#.utf8))
        XCTAssertNil(word.confidence)
    }
}
