import XCTest
@testable import TranscriptorNative

final class TranscriptVersionTests: XCTestCase {
    private func seg(_ text: String, _ start: TimeInterval, _ end: TimeInterval, speaker: Int? = nil) -> TranscriptionSegment {
        TranscriptionSegment(startTime: start, endTime: end, text: text, speaker: speaker)
    }

    func testSwappingTwiceReturnsTheOriginal() {
        var document = Transcription(title: "t", text: "Hola.", segments: [seg("Hola.", 0, 1)])
        document.transcriptStyle = .clean
        document.alternate = TranscriptVersion(style: .literal, segments: [seg("Eh, hola.", 0, 1)])
        let original = document
        document.swapVersions()
        XCTAssertEqual(document.text, "Eh, hola.")
        XCTAssertEqual(document.transcriptStyle, .literal)
        XCTAssertEqual(document.alternate?.segments, original.segments)
        document.swapVersions()
        XCTAssertEqual(document, original)
    }

    func testSpeakersAreCopiedByTime() {
        let source = [seg("a", 0, 5, speaker: 1), seg("b", 5, 10, speaker: 0)]
        let target = [seg("a", 0, 6), seg("b", 6, 9), seg("c", 11, 12)]
        XCTAssertEqual(TranscriptVersion.copySpeakers(from: source, to: target).map(\.speaker), [1, 0, 0])
        XCTAssertEqual(TranscriptVersion.copySpeakers(from: [seg("a", 0, 5)], to: target).map(\.speaker), [nil, nil, nil])
    }

    func testVersionsAreSavedAndOldDocumentsOpenWithoutThem() throws {
        var document = Transcription(title: "t", text: "x", segments: [seg("x", 0, 1)])
        XCTAssertNil(try decoded(document).transcriptStyle)
        document.transcriptStyle = .clean
        document.alternate = TranscriptVersion(style: .literal, segments: [seg("y", 0, 1)])
        document.unheardSpans = [TimeSpan(start: 3, end: 6)]
        let saved = try decoded(document)
        XCTAssertEqual(saved.alternate, document.alternate)
        XCTAssertEqual(saved.unheardSpans, document.unheardSpans)
    }

    func testDoubtfulWordsNeedTheOriginalText() {
        var segment = TranscriptionSegment(startTime: 0, endTime: 2, text: "Hola Marta", words: [
            .init(start: 0, end: 1, text: "Hola"), .init(start: 1, end: 2, text: " Marta", confidence: 0.4)])
        XCTAssertEqual(DoubtfulWords.indices(in: segment), [1])
        segment = EditorOperations.applyTextEdit(segment, newText: "Hola Marga")
        XCTAssertTrue(DoubtfulWords.indices(in: segment).isEmpty)
    }

    private func decoded(_ document: Transcription) throws -> Transcription {
        try JSONDecoder().decode(Transcription.self, from: JSONEncoder().encode(document))
    }
}
