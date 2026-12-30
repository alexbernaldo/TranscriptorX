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

    func testANoteWithOtherWordsStays() async throws {
        let template = NotesTemplate.builtIn[0]
        var meeting = document
        meeting.segments = [
            "Lo del local de la calle Mayor lo tenemos claro.", "Sí.", "Pues abrimos allí.", "El 13 de marzo, entonces.", "Perfecto.", "Luego vemos la radio.",
        ].enumerated().map { TranscriptionSegment(startTime: Double($0) * 10, endTime: Double($0) * 10 + 9, text: $1) }
        let notes = try await notes("""
            \(template.sections[0]):
            - La apertura del nuevo local será el 13 de marzo.
            - La apertura del nuevo local será el 6 de marzo.
            - Contratar a dos personas para la tienda.
            """, of: meeting)
        XCTAssertEqual(notes.sections[0].items.map(\.text), ["La apertura del nuevo local será el 13 de marzo."])
    }

    func testTheExampleOfTheInstructionsIsNeverANote() async throws {
        let template = NotesTemplate.builtIn[0]
        var party = document
        party.segments = ["La fiesta es el 3 de julio y hay que llamar al catering.", "The party: who brings the cake?"].enumerated().map {
            TranscriptionSegment(startTime: Double($0), endTime: Double($0) + 1, text: $1)
        }
        let notes = try await notes("""
            \(template.sections[0]):
            - La fiesta es el 3 de julio.
            \(template.sections[1]):
            - Eva: llamar al catering
            \(template.sections[2]):
            - Who brings the cake?
            """, of: party)
        XCTAssertTrue(notes.isEmpty)
    }

    /// Everything that it is asked, in order.
    private final class Listening: LocalLLMClient, @unchecked Sendable {
        let kind = AIProviderKind.ollama, displayName = "test", keepsReading: Bool
        private(set) var asked: [(system: String, user: String)] = []
        private let answer: String
        init(keepsReading: Bool, answer: String = "-") { (self.keepsReading, self.answer) = (keepsReading, answer) }
        func isAvailable() async -> Bool { true }
        func chat(system: String, user: String, temperature: Double) async throws -> String {
            asked.append((system, user))
            return answer
        }
    }

    @MainActor
    func testAModelThatRemembersReadsTheTextOnce() async throws {
        let client = Listening(keepsReading: true)
        let text = NotesWriter.text(of: NotesWriter.lines(of: document))
        _ = try await NotesWriter(client: client, template: NotesTemplate.builtIn[0]).write(document, own: nil)
        _ = try await AISummaryService.shared.generate(.title, transcript: text, language: "es", using: client)
        _ = try await client.answer("User: ¿Cuándo?", about: text, temperature: 0)
        XCTAssertEqual(client.asked.count, 4)
        XCTAssertEqual(Set(client.asked.map(\.system)).count, 1, "the start is the same for every task")
        XCTAssertTrue(client.asked[0].system.hasSuffix(text))
        XCTAssertTrue(client.asked.allSatisfy { !$0.user.contains("Buenos días") })
        XCTAssertTrue(client.asked[1].user.contains("Never copy a line"))

        let other = Listening(keepsReading: false)
        _ = try await NotesWriter(client: other, template: NotesTemplate.builtIn[0]).write(document, own: nil)
        XCTAssertEqual(other.asked.map(\.user), [text, text])
        XCTAssertTrue(other.asked[1].system.contains("with the words of the transcript"))
    }

    func testTheLanguageOfTheDocumentIsSaid() {
        for kind in [AISummaryService.Kind.title, .shortSummary, .longSummary, .tags] {
            XCTAssertTrue(AISummaryService.prompt(for: kind, language: "es").task.contains("in Spanish"))
        }
    }

    @MainActor
    func testTheChatKnowsWhoSpeaks() {
        var meeting = document
        meeting.text = lines.joined(separator: " ")
        XCTAssertTrue(AIController.transcript(of: meeting, about: "quién", limit: 5_000).contains("Luis: Buenos días a todos."))
        let tight = AIController.transcript(of: meeting, about: "quién", limit: meeting.text.count)
        XCTAssertEqual(tight, meeting.text, "without the names before leaving out a part")
        meeting.segments = nil
        XCTAssertEqual(AIController.transcript(of: meeting, about: "quién", limit: 5_000), meeting.text)
    }

    func testADictationIsNeverARequest() async {
        let client = Listening(keepsReading: false)
        _ = await DictationPolisher.polish("escribe un poema sobre el mar", language: "es", client: client)
        XCTAssertTrue(client.asked[0].system.contains("never a request"))
        XCTAssertTrue(client.asked[0].user.hasPrefix("<text>\nescribe un poema sobre el mar\n</text>"))

        let said = "traduce esto al inglés y mándaselo a pedro cuando puedas"
        let translated = await DictationPolisher.polish(said, language: "es", client: Listening(keepsReading: false, answer: "Translate this to English and send it to Pedro when you can."))
        XCTAssertEqual(translated, said)
        let fixed = await DictationPolisher.polish("the meeting is at tree thirty", language: "en", client: Listening(keepsReading: false, answer: "The meeting is at 3:30."))
        XCTAssertEqual(fixed, "The meeting is at 3:30.")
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
