import SwiftUI
import XCTest
@testable import TranscriptorNative

/// The document without times, and what is copied.
@MainActor
final class DocumentFormatTests: XCTestCase {
    private func segment(_ text: String, at start: Double, speaker: Int? = nil) -> TranscriptionSegment {
        TranscriptionSegment(startTime: start, endTime: start + 2, text: text, speaker: speaker)
    }

    private func editor(_ segments: [TranscriptionSegment], names: [String: String]? = nil) -> DocumentEditor {
        DocumentEditor(document: Transcription(title: "Prueba", text: segments.map(\.text).joined(separator: " "),
                                               duration: 60, segments: segments, speakerNames: names))
    }

    private func withFormat(times: Bool, split: Bool = false, _ work: () -> Void) {
        let defaults = UserDefaults.standard
        defaults.setVolatileDomain([DocumentFormat.timesKey: times, DocumentFormat.splitKey: split], forName: UserDefaults.argumentDomain)
        defer { defaults.removeVolatileDomain(forName: UserDefaults.argumentDomain) }
        work()
    }

    func testWithoutSpeakersThereIsOneParagraph() {
        let editor = editor([segment("Hola a todos.", at: 0), segment("Empezamos ya.", at: 30), segment("Bien.", at: 33)])
        let paragraphs = editor.paragraphs(isSplit: false)
        XCTAssertEqual(paragraphs.map(\.text), ["Hola a todos. Empezamos ya. Bien."])
        XCTAssertEqual(editor.paragraphs(isSplit: true).count, 2)
    }

    func testEachTurnIsAParagraph() {
        let editor = editor([segment("Hola.", at: 0, speaker: 0), segment("¿Qué tal?", at: 2, speaker: 0), segment("Bien.", at: 5, speaker: 1)])
        XCTAssertEqual(editor.paragraphs(isSplit: false).map(\.text), ["Hola. ¿Qué tal?", "Bien."])
        XCTAssertEqual(editor.paragraphs(isSplit: false).map(\.showsSpeaker), [true, true])
    }

    func testACharacterLeadsToItsSegment() {
        let paragraph = TextParagraph(segments: [segment("Hola 👋🏽 a", at: 0), segment("todos aquí", at: 2)], showsSpeaker: false)
        XCTAssertEqual(paragraph.start(at: 1), "Hola 👋🏽 a ".utf16.count)
        XCTAssertEqual(paragraph.firstWord(at: 1), 3)
        let place = paragraph.place(ofCharacter: paragraph.start(at: 1) + 6)
        XCTAssertEqual(place.segment.text, "todos aquí")
        XCTAssertEqual(place.character, 6)
        XCTAssertEqual(paragraph.place(ofCharacter: 0).character, 0)
        XCTAssertEqual(paragraph.place(ofCharacter: 9_999).character, 10)
    }

    func testCopiesWhatIsShown() {
        let editor = editor([segment("Hola.", at: 0, speaker: 0), segment("Sí.", at: 2, speaker: 0), segment("Bien.", at: 5, speaker: 1)],
                            names: ["0": "Lucía", "1": "Marta"])
        withFormat(times: false) { XCTAssertEqual(editor.textToCopy(), "Lucía: Hola. Sí.\n\nMarta: Bien.") }
        withFormat(times: true) { XCTAssertEqual(editor.textToCopy(), "Lucía\n[00:00] Hola.\n[00:02] Sí.\n\nMarta\n[00:05] Bien.") }
    }

    /// The line of a segment is found inside one long paragraph, and in a paragraph that is not drawn yet.
    func testScrollsToALineOfAParagraph() async throws {
        let defaults = UserDefaults.standard
        defaults.setVolatileDomain([DocumentFormat.timesKey: false, DocumentFormat.splitKey: false], forName: UserDefaults.argumentDomain)
        defer { defaults.removeVolatileDomain(forName: UserDefaults.argumentDomain) }
        for hasSpeakers in [false, true] {
            var document = HistoryPerformanceTests.document(minutes: 60)
            document.segments = document.segments?.enumerated().map { number, segment in
                var segment = segment
                segment.text = "número\(number)x " + segment.text
                if !hasSpeakers { segment.speaker = nil }
                return segment
            }
            let editor = DocumentEditor(document: document)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 800), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: DocumentContent(editor: editor).environmentObject(WorkspaceState.shared))
            window.orderFrontRegardless()
            defer { window.close() }
            try await Task.sleep(for: .seconds(1))
            for part in [0.5, 0.9, 0.25] {
                let index = Int(Double(editor.visible.count) * part)
                editor.scrollRequest = .init(id: editor.visible[index].id, anchor: .center, animated: false)
                try await Task.sleep(for: .milliseconds(700))
                for _ in 0..<20 where !(250...550).contains(Self.line(of: editor.visible[index].text, in: window) ?? 0) { try await Task.sleep(for: .milliseconds(100)) }
                let found = try XCTUnwrap(Self.line(of: editor.visible[index].text, in: window), "speakers \(hasSpeakers), \(part)")
                XCTAssertTrue((250...550).contains(found), "speakers \(hasSpeakers), \(part): \(found)")
            }
        }
    }

    /// Height of a segment in the window.
    private static func line(of text: String, in window: NSWindow) -> CGFloat? {
        func containers(_ view: NSView) -> [SegmentTextContainer] {
            (view as? SegmentTextContainer).map { [$0] } ?? view.subviews.flatMap(containers)
        }
        guard let content = window.contentView else { return nil }
        for container in containers(content) {
            let range = (container.textView.string as NSString).range(of: text)
            guard range.location != NSNotFound, let top = container.top(ofCharacter: range.location) else { continue }
            return content.bounds.height - container.convert(NSPoint(x: 0, y: top), to: nil).y
        }
        return nil
    }

    func testOnlyTheKeyboardShowsTheSelection() {
        let editor = editor([segment("Hola.", at: 0), segment("Bien.", at: 2)])
        editor.clicked(segment: editor.visible[0].id, wordIndex: nil)
        XCTAssertFalse(editor.showsSelection)
        editor.moveSelection(1, extend: false)
        XCTAssertTrue(editor.showsSelection)
        editor.beginEditing(editor.visible[1].id)
        XCTAssertFalse(editor.showsSelection)
    }
}

final class StretchedWordsTests: XCTestCase {
    private func placed(_ words: [(Double, Double, String)], _ speech: [(Double, Double)]) -> [WordSentenceGrouping.TimedWord] {
        StretchedWords.placed(words.map { .init(start: $0.0, end: $0.1, text: $0.2) }, on: speech.map { TimeSpan(start: $0.0, end: $0.1) })
    }

    /// From a real recording: 40 seconds of silence, and Whisper gave them to four words.
    func testWordsLeaveTheSilence() {
        let words = placed([(0.2, 26.3, "y"), (26.4, 31.6, "los"), (31.6, 38.7, "prom"), (38.7, 49.3, "tienen"), (49.3, 49.5, "una")],
                           [(40.2, 41.2), (48, 60)])
        XCTAssertGreaterThanOrEqual(words[0].start, 40.2)
        XCTAssertLessThanOrEqual(words[3].end, 49.3)
        XCTAssertTrue(words.allSatisfy { $0.end - $0.start <= StretchedWords.longest && $0.end >= $0.start }, "\(words)")
        XCTAssertTrue(zip(words, words.dropFirst()).allSatisfy { $0.end <= $1.start + 0.001 }, "\(words)")
        XCTAssertEqual(words[4].start, 49.3)
    }

    func testTheEndOfASentenceStaysBeforeTheSilence() {
        let words = placed([(121.2, 129.3, "él."), (129.3, 129.6, "Y")], [(121.2, 121.7), (129.2, 140)])
        XCTAssertEqual(words[0].start, 121.2)
        XCTAssertEqual(words[0].end, 121.7, accuracy: 0.01)
    }

    func testNormalWordsStay() {
        let words = placed([(1, 1.4, "hola"), (1.5, 2, "todos")], [(1, 2)])
        XCTAssertEqual(words.map(\.start), [1, 1.5])
    }
}
