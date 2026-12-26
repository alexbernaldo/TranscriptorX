import XCTest
@testable import TranscriptorNative

final class LanguageDetectorTests: XCTestCase {
    private let second = AudioLoader.speechSampleRate

    func testTheMajorityWins() {
        XCTAssertEqual(LanguageDetector.mostLikely([["es": 0.9, "en": 0.1], ["en": 0.8, "es": 0.2], ["es": 0.95]]), "es")
    }

    func testATieOrADoubtHasNoLanguage() {
        XCTAssertNil(LanguageDetector.mostLikely([["es": 0.45, "en": 0.45], ["es": 0.4, "en": 0.4]]))
        XCTAssertNil(LanguageDetector.mostLikely([["pt": 0.3, "es": 0.4, "gl": 0.3]]))
        XCTAssertNil(LanguageDetector.mostLikely([]))
    }

    func testWindowsCoverTheBeginningTheMiddleAndTheEnd() {
        XCTAssertEqual(LanguageDetector.windows(count: 10 * second), [0..<(10 * second)])
        XCTAssertEqual(LanguageDetector.windows(count: 45 * second), [0..<(30 * second)])
        XCTAssertEqual(
            LanguageDetector.windows(count: 330 * second),
            [0..<(30 * second), (150 * second)..<(180 * second), (300 * second)..<(330 * second)])
        XCTAssertEqual(LanguageDetector.windows(count: 0), [])
    }

    func testOnlyHearsTheSpeech() async throws {
        var samples = [Float](repeating: 0, count: 60 * second)
        for index in (40 * second)..<(50 * second) { samples[index] = 1 }
        var heard: [[Float]] = []
        let language = try await LanguageDetector.detect(samples: samples, speech: [.init(start: 40, end: 50)]) { window in
            heard.append(window)
            return ["ca": 0.7]
        }
        XCTAssertEqual(language, "ca")
        XCTAssertEqual(heard.map(\.count), [10 * second])
        XCTAssertEqual(heard.first?.min(), 1)
    }

    func testWithoutSpeechThereIsNoLanguage() async throws {
        let language = try await LanguageDetector.detect(samples: [0, 0, 0], speech: []) { _ in ["en": 1] }
        XCTAssertNil(language)
    }
}
