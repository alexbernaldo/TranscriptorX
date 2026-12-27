import AppKit
import PDFKit
import XCTest
@testable import TranscriptorNative

/// The summary goes with the transcript in every document format, and its tasks have an owner.
@MainActor
final class SummaryExportTests: XCTestCase {
    func testEveryDocumentFormatHasTheSummary() async throws {
        for kind in [ExportKind.txt, .md, .docx, .html, .pdf] {
            let text = try await text(of: document(), kind: kind, options: ExportKindOptions())
            for piece in ["Decisiones", "El lanzamiento es el lunes.", "Marta & Co", "Avisar al cliente", "Preguntar por el precio", "Buenos días"] {
                XCTAssertTrue(text.contains(piece), "\(kind): \(piece) in \(text)")
            }
            let place = { (piece: String) in text.range(of: piece)?.lowerBound ?? text.endIndex }
            XCTAssertLessThan(place("Avisar al cliente"), place("Buenos días"), "\(kind)")
        }
    }

    func testTheSummaryCanBeLeftOut() async throws {
        for kind in [ExportKind.txt, .md, .docx, .html, .pdf] {
            let text = try await text(of: document(), kind: kind, options: ExportKindOptions(includeSummary: false))
            XCTAssertFalse(text.contains("Avisar al cliente"), "\(kind)")
            XCTAssertTrue(text.contains("Buenos días"), "\(kind)")
        }
    }

    func testAMarkdownSummaryLosesItsMarks() async throws {
        var document = document()
        (document.meetingNotes, document.ownNotes) = (nil, nil)
        document.aiSummary = "## Lo importante\n- Primero\n  - Dentro\n- **Segundo**\nFin"
        let text = try await text(of: document, kind: .txt, options: ExportKindOptions())
        XCTAssertTrue(text.contains("Lo importante\n- Primero\n  - Dentro\n- Segundo\nFin"), text)
        let html = String(decoding: try await ExportEngine.data(for: document, kind: .html, options: ExportKindOptions()), as: UTF8.self)
        XCTAssertEqual(html.components(separatedBy: "<ul>").count, 3)
        XCTAssertEqual(html.components(separatedBy: "</ul>").count, 3)
    }

    func testWithoutSummaryTheFileIsTheSame() async throws {
        var document = document()
        (document.meetingNotes, document.ownNotes) = (nil, nil)
        let text = try await text(of: document, kind: .txt, options: ExportKindOptions())
        XCTAssertTrue(text.hasPrefix("["), text)
    }

    // MARK: - Owners

    func testTheNotesTakeTheNewName() {
        var document = document()
        let old = TXL.f("speaker.default", "Hablante %d", 1)
        document.meetingNotes?.sections[1].items[1].person = old
        document.meetingNotes?.sections[0].items[0].text = "\(old) y \(old)2 aprueban el plan"
        document.renamePerson(old, to: "Ana $1")
        XCTAssertEqual(document.meetingNotes?.sections[1].items[1].person, "Ana $1")
        XCTAssertEqual(document.meetingNotes?.sections[0].items[0].text, "Ana $1 y \(old)2 aprueban el plan")
    }

    func testATaskWithoutAnyoneCanBeOfSomeone() throws {
        let editor = DocumentEditor(document: document())
        let task = try XCTUnwrap(editor.document.meetingNotes?.sections[1].items[1])
        XCTAssertNil(task.person)
        XCTAssertEqual(editor.possibleOwners, ["Marta & Co", TXL.f("speaker.default", "Hablante %d", 2), "Luis"])
        editor.setOwner("Luis", of: task.id)
        XCTAssertEqual(editor.document.meetingNotes?.sections[1].items[1].person, "Luis")
        XCTAssertTrue(NotesMarkdown.text(of: editor.document).contains("**Luis**: Preguntar por el precio"))
    }

    // MARK: - Helpers

    private func document() -> Transcription {
        var document = Transcription(
            title: "Reunión <1>", text: "Buenos días. Hola.", duration: 60,
            segments: [TranscriptionSegment(startTime: 0, endTime: 2, text: "Buenos días.", speaker: 0), TranscriptionSegment(startTime: 2, endTime: 4, text: "Hola.", speaker: 1)],
            speakerNames: ["0": "Marta & Co"])
        document.guests = ["Luis"]
        document.ownNotes = "Preguntar por el sitio"
        document.meetingNotes = MeetingNotes(template: "meeting", summary: "El lanzamiento es el lunes.", sections: [
            .init(title: "Decisiones", items: [.init(text: "Se lanza el lunes", person: nil, time: 1)]),
            .init(title: "Tareas", items: [.init(text: "Avisar al cliente", person: "Marta & Co", time: 2), .init(text: "Preguntar por el precio", person: nil, time: 3)]),
            .init(title: "Pendiente de decidir", items: []),
        ])
        return document
    }

    private func text(of document: Transcription, kind: ExportKind, options: ExportKindOptions) async throws -> String {
        let data = try await ExportEngine.data(for: document, kind: kind, options: options)
        if let folder = ProcessInfo.processInfo.environment["TX_EXPORTS"] {
            try data.write(to: URL(fileURLWithPath: folder).appendingPathComponent("resumen-\(options.includeSummary).\(kind.fileExtension)"))
        }
        switch kind {
        case .pdf: return try XCTUnwrap(PDFDocument(data: data)?.string).replacingOccurrences(of: "\n", with: " ")
        case .docx: return try NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.officeOpenXML], documentAttributes: nil).string
        case .html: return try NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.html, .characterEncoding: String.Encoding.utf8.rawValue], documentAttributes: nil).string
        default: return String(decoding: data, as: UTF8.self)
        }
    }
}
