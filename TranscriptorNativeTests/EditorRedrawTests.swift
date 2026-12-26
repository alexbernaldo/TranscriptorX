import Combine
import XCTest
@testable import TranscriptorNative

/// What makes the document draw itself again.
@MainActor
final class EditorRedrawTests: XCTestCase {
    private var editor: DocumentEditor!
    private var changes = 0
    private var observation: AnyCancellable?

    override func setUp() async throws {
        let segments = (0..<5).map { number in
            let start = Double(number) * 2
            return TranscriptionSegment(
                startTime: start, endTime: start + 1.8, text: "uno dos", speaker: number / 2,
                words: [.init(start: start, end: start + 0.8, text: "uno"), .init(start: start + 1, end: start + 1.8, text: "dos")])
        }
        editor = DocumentEditor(document: Transcription(title: "Clase", text: "", duration: 10, segments: segments))
        observation = editor.objectWillChange.sink { [weak self] in self?.changes += 1 }
        PlaybackController.shared.load(documentId: editor.id, url: nil, fallbackDuration: 10)
    }

    override func tearDown() async throws {
        PlaybackController.shared.unload()
    }

    func testPlayingDoesNotChangeTheEditor() {
        let playback = PlaybackController.shared
        playback.seek(to: 2.5)
        XCTAssertEqual(editor.playing.id, editor.visible[1].id)
        XCTAssertEqual(editor.activeWord.index, 0)
        playback.seek(to: 3.2)
        XCTAssertEqual(editor.activeWord.index, 1)
        playback.seek(to: 4)
        XCTAssertEqual(editor.playing.id, editor.visible[2].id)
        XCTAssertEqual(editor.activeWord.index, 0)
        XCTAssertEqual(changes, 0)
        playback.unload()
        XCTAssertNil(editor.playing.id)
        XCTAssertNil(editor.activeWord.index)
    }

    func testAnEditChangesOnlyItsRow() {
        let before = editor.rows
        XCTAssertEqual(before.map(\.startsTurn), [true, false, true, false, true])
        let edited = editor.visible[3].id
        editor.beginEditing(edited)
        XCTAssertTrue(editor.commitEditing(edited, text: "uno dos tres"))
        XCTAssertEqual(zip(before, editor.rows).filter { $0 != $1 }.map(\.0.id), [edited])
        XCTAssertEqual(editor.index(of: edited), 3)
        XCTAssertEqual(DocumentSaver.shared.pending(editor.id)?.segments?[3].text, "uno dos tres")
        DocumentSaver.shared.flush()
        XCTAssertEqual(TranscriptionStorage.shared.find(id: editor.id)?.segments?[3].text, "uno dos tres")
    }

    /// An edited segment no longer matches its words, so none of them is marked.
    func testEditedTextHasNoActiveWord() {
        let edited = editor.visible[1].id
        PlaybackController.shared.seek(to: 2.5)
        editor.beginEditing(edited)
        editor.commitEditing(edited, text: "otra cosa distinta")
        PlaybackController.shared.seek(to: 2.6)
        XCTAssertEqual(editor.playing.id, edited)
        XCTAssertNil(editor.activeWord.index)
    }
}
