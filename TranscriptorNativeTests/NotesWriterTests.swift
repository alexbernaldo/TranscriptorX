import XCTest
@testable import TranscriptorNative

final class NotesWriterTests: XCTestCase {
    private struct Answering: LocalLLMClient {
        let answer: String
        let kind = AIProviderKind.ollama
        let displayName = "test"
        func isAvailable() async -> Bool { true }
        func chat(system: String, user: String, temperature: Double) async throws -> String { system.contains("take notes") ? answer : "Resumen" }
    }

    private let lines = [
        "Buenos días a todos.", "Entonces cerramos la migración el viernes 14.", "Marta se encarga de avisar al cliente.",
        "Falta saber cuánto cuesta el servidor.", "Pues nada más, gracias.",
    ]

    private var document: Transcription {
        Transcription(title: "a", text: "", duration: 50, segments: lines.enumerated().map {
            TranscriptionSegment(startTime: Double($0) * 10, endTime: Double($0) * 10 + 9, text: $1, speaker: $0 % 2)
        }, speakerNames: ["0": "Luis"])
    }

    func testEachNoteIsWhereTheTextSaysIt() async throws {
        let answer = """
            A | 1 | - | Se cierra la migración el viernes 14
            B | 0 | Marta | Avisar al cliente
            B | 3 | Jorge | Falta saber cuánto cuesta el servidor
            A | 1 | - | Se cierra la migración el viernes 15
            A | 2 | - | Contratar a dos personas para marketing
            Z | 1 | - | Se cierra la migración
            texto suelto
            """
        let notes = try await NotesWriter(client: Answering(answer: answer), template: NotesTemplate.builtIn[0]).write(document, own: nil)
        XCTAssertEqual(notes.sections[0].items.map(\.text), ["Se cierra la migración el viernes 14"], "neither another day nor something made up")
        XCTAssertEqual(notes.sections[0].items.map(\.time), [10])
        let tasks = notes.sections[1].items
        // The minute was wrong and is put right, and nobody has spoken of Jorge.
        XCTAssertEqual(tasks.map(\.person), ["Marta", nil])
        XCTAssertTrue([10, 20].contains(tasks[0].time))
        XCTAssertEqual(notes.summary, "Resumen")
    }

    func testNothingIsNothing() async throws {
        let notes = try await NotesWriter(client: Answering(answer: "NONE"), template: NotesTemplate.builtIn[0]).write(document, own: nil)
        XCTAssertTrue(notes.isEmpty)
        XCTAssertNil(notes.summary)
    }

    func testReadsALongTextInParts() {
        let long = (0..<100).map { NotesWriter.Line(time: Double($0), speaker: nil, text: String(repeating: "a", count: 88)) }
        let chunks = NotesWriter.chunks(of: long, limit: 1_000)
        XCTAssertEqual(chunks.count, 10)
        XCTAssertEqual(chunks.flatMap { Array($0) }, Array(0..<100))
        let text = (0..<900).map { "palabra\($0)" }.joined(separator: " ")
        let parts = AISummaryService.parts(of: text, limit: 500)
        XCTAssertTrue(parts.allSatisfy { $0.count <= 500 })
        XCTAssertEqual(parts.joined(separator: " "), text)
    }

    func testMarkdown() {
        var document = document
        document.ownNotes = "ojo al precio"
        document.meetingNotes = MeetingNotes(template: "meeting", summary: "Todo bien.", sections: [
            .init(title: "Tareas", items: [.init(text: "Avisar", person: "Marta", time: 20)]), .init(title: "Vacía", items: [])])
        let text = NotesMarkdown.text(of: document, withTranscript: true)
        XCTAssertTrue(text.hasPrefix("Todo bien.\n\n## Tareas\n\n- **Marta**: Avisar (00:20)\n\n"))
        XCTAssertTrue(text.contains("ojo al precio"))
        XCTAssertTrue(text.contains("**Luis** (00:00)\n\nBuenos días a todos."))
        XCTAssertFalse(text.contains("Vacía"))
    }

    /// The AI of this Mac with a copy of a real history: only counts are written. `TX_HISTORY`, `TX_NOTES`.
    func testMeasuresWithRealMeetings() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let folder = environment["TX_HISTORY"], let output = environment["TX_NOTES"] else { throw XCTSkip("needs TX_HISTORY and TX_NOTES") }
        let database = TranscriptionDatabase(storageDirectory: URL(fileURLWithPath: folder))
        var report: [String] = []
        for item in database.items().filter({ $0.duration > 500 }).prefix(4) {
            guard let document = database.find(id: item.id) else { continue }
            for template in NotesTemplate.builtIn.prefix(1) {
                let start = Date()
                do {
                    let notes = try await NotesWriter(client: AppleFoundationClient(), template: template).write(document, own: nil)
                    report.append("\(document.id.uuidString.prefix(4)) \(document.language) \(document.text.count) letters \(template.id): "
                        + "\(notes.sections.map(\.items.count)) in \(Int(Date().timeIntervalSince(start))) s, summary \(notes.summary?.count ?? 0)")
                } catch { report.append("\(document.id.uuidString.prefix(4)) \(template.id): \(error)") }
                try report.joined(separator: "\n").write(toFile: output, atomically: true, encoding: .utf8)
            }
        }
    }
}
