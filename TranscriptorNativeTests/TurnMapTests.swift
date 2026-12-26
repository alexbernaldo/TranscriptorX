import XCTest
@testable import TranscriptorNative

final class TurnMapTests: XCTestCase {
    private func segment(_ start: Double, _ end: Double, _ speaker: Int?) -> TranscriptionSegment {
        TranscriptionSegment(startTime: start, endTime: end, text: "hola", speaker: speaker)
    }

    func testRunsJoinWhatOnePersonSays() {
        XCTAssertEqual(TurnRunBuilder.runs(from: []), [])
        let runs = TurnRunBuilder.runs(from: [segment(0, 2, 0), segment(2.4, 5, 0), segment(6.5, 8, 0), segment(8, 9, 1), segment(9, 9, 1)])
        XCTAssertEqual(runs.map(\.start), [0, 6.5, 8])
        XCTAssertEqual(runs.map(\.end), [5, 8, 9])
        XCTAssertEqual(runs.map(\.speaker), [0, 0, 1])
        XCTAssertEqual(TurnRunBuilder.runs(from: [segment(0, 2, nil), segment(2, 4, nil)]).count, 1)
        XCTAssertEqual(TurnRunBuilder.runs(from: (0..<8).map { segment(Double($0), Double($0) + 1, $0) }).count, 8)
    }

    func testBlocksAreNeverNarrowerThanAPoint() {
        let segments = (0..<4000).map { segment(Double($0) * 2.7, Double($0) * 2.7 + 2.5, $0 % 4) }
        let runs = TurnRunBuilder.runs(from: segments)
        XCTAssertEqual(runs.count, 4000)
        let blocks = TurnRunBuilder.merged(runs, minimum: 27)
        XCTAssertLessThanOrEqual(blocks.count, 401)
        XCTAssertEqual(blocks.first?.start, 0)
        XCTAssertEqual(blocks.last?.end, runs.last?.end)
        XCTAssertEqual(blocks.map(\.start), blocks.map(\.start).sorted())
        XCTAssertEqual(TurnRunBuilder.merged(Array(runs.prefix(3)), minimum: 0.1).map(\.speaker), [0, 1, 2])
        // The block is of whoever talks most.
        let mixed = TurnRunBuilder.runs(from: [segment(0, 1, 0), segment(1, 9, 1), segment(9, 10, 0)])
        XCTAssertEqual(TurnRunBuilder.merged(mixed, minimum: 10).map(\.speaker), [1])
    }

    @MainActor
    func testTheEditorKeepsTheMapUpToDate() {
        var document = Transcription(title: "a", text: "", duration: 60, segments: [segment(0, 10, 0), segment(10, 40, 1)],
                                     unheardSpans: [TimeSpan(start: 45, end: 60)])
        document.segments?[1].isFavorite = true
        let editor = DocumentEditor(document: document)
        XCTAssertEqual(editor.turnRuns.map(\.speaker), [0, 1])
        XCTAssertEqual(editor.turnMarks.gaps, [45...60])
        XCTAssertEqual(editor.turnMarks.favorites, [10])
        XCTAssertEqual(editor.speakerStats[1]?.share ?? 0, 0.75, accuracy: 0.001)
        XCTAssertNil(editor.turnLabel(at: 50)?.name)
        XCTAssertEqual(editor.turnLabel(at: 12)?.speaker, 1)
        editor.openFind(replace: false)
        editor.find?.query = "hola"
        XCTAssertEqual(editor.turnMarks.matches, [0, 10])
        editor.closeFind()
        XCTAssertEqual(editor.turnMarks.matches, [])
        editor.mergeSpeaker(1, into: 0)
        XCTAssertEqual(editor.turnRuns.count, 1)
        // Only the favorites: the map still shows everyone.
        editor.favoritesOnly = true
        XCTAssertEqual(editor.turnRuns.count, 1)
        DocumentSaver.shared.flush()
    }
}
