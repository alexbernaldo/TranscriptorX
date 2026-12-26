import XCTest
@testable import TranscriptorNative

final class NotesWriterTests: XCTestCase {
    private struct Answering: LocalLLMClient {
        let answer: String
        let kind = AIProviderKind.ollama
        let displayName = "test"
        func isAvailable() async -> Bool { true }
        func chat(system: String, user: String, temperature: Double) async throws -> String {
            if system.contains("Answer with one word") { return user.contains("fin de semana") ? "CHAT" : "WORK" }
            return system.contains("You write the notes") ? answer : "Resumen"
        }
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

    private func notes(_ answer: String, _ template: NotesTemplate = NotesTemplate.builtIn[0], of document: Transcription? = nil) async throws -> MeetingNotes {
        try await NotesWriter(client: Answering(answer: answer), template: template).write(document ?? self.document, own: nil)
    }

    func testEachNoteIsWhereTheTextSaysIt() async throws {
        let sections = NotesTemplate.builtIn[0].sections
        let notes = try await notes("""
            Aquí tienes los apuntes:
            **\(sections[0])**:
            - Se cierra la migración el viernes 14.
            - Se cierra la migración el viernes 15.
            - Contratar a dos personas para marketing.
            - La fiesta es el 3 de julio.
            \(sections[1].uppercased()):
            - Marta: avisar al cliente.
            - Jorge: saber cuánto cuesta el servidor.
            - luis: cerrar la migración.
            ## \(sections[2])
            -
            """)
        XCTAssertEqual(notes.sections[0].items.map(\.text), ["Se cierra la migración el viernes 14."], "neither another day nor something made up")
        XCTAssertEqual(notes.sections[0].items.map(\.time), [10])
        // Nobody has spoken of Jorge, and Luis is one of the voices.
        XCTAssertEqual(notes.sections[1].items.map(\.text), ["Cerrar la migración.", "Avisar al cliente.", "Saber cuánto cuesta el servidor."])
        XCTAssertEqual(notes.sections[1].items.map(\.person), ["Luis", "Marta", nil])
        XCTAssertEqual(notes.sections[1].items.map(\.time), [10, 20, 30])
        XCTAssertTrue(notes.sections[2].items.isEmpty)
        XCTAssertEqual(notes.summary, "Resumen")
    }

    func testAChatHasNoDecisions() async throws {
        var chat = document
        chat.segments = [TranscriptionSegment(startTime: 0, endTime: 5, text: "¿Qué tal el fin de semana en la playa?")]
        let answer = NotesTemplate.builtIn[0].sections[0] + ":\n- El fin de semana en la playa."
        let meeting = try await notes(answer, of: chat)
        XCTAssertTrue(meeting.isEmpty)
        let topics = NotesTemplate.builtIn[2].sections[0] + ":\n- El fin de semana en la playa."
        let interview = try await notes(topics, NotesTemplate.builtIn[2], of: chat)
        XCTAssertFalse(interview.isEmpty, "only a meeting can have nothing to note")
    }

    func testATermIsNotAPersonAndIsWrittenOnce() async throws {
        let template = NotesTemplate.builtIn[1]
        let notes = try await notes("""
            \(template.sections[0]):
            - La migración se cierra el viernes 14.
            - Falta saber cuánto cuesta el servidor.
            \(template.sections[1]):
            - Servidor: falta saber cuánto cuesta.
            """, template)
        XCTAssertEqual(notes.sections[0].items.map(\.text), ["La migración se cierra el viernes 14."])
        XCTAssertEqual(notes.sections[1].items.map(\.text), ["Servidor: falta saber cuánto cuesta."])
        XCTAssertNil(notes.sections[1].items[0].person)
    }

    func testEachSectionIsExplained() {
        for template in NotesTemplate.builtIn { XCTAssertEqual(template.meanings.compactMap { $0 }.count, template.sections.count) }
        XCTAssertEqual(NotesTemplate(name: "a", sections: ["Riesgos"]).meanings, [nil])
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
