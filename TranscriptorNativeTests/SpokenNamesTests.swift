import XCTest
@testable import TranscriptorNative

/// Who gets a name because of what is said. The hits and mistakes in real meetings are in `docs/models-eval-results.md`.
@MainActor
final class SpokenNamesTests: XCTestCase {
    private func names(_ language: String, _ lines: [(Int, String)]) -> [Int: String] {
        SpokenNames(language: language) { CorrectionFinder.isWord($0, language: language) }.names(in: segments(lines)).mapValues(\.name)
    }

    private func segments(_ lines: [(Int, String)]) -> [TranscriptionSegment] {
        lines.enumerated().map { TranscriptionSegment(startTime: Double($0) * 5, endTime: Double($0) * 5 + 4, text: $1.1, speaker: $1.0) }
    }

    func testWhoIntroducesHimself() {
        XCTAssertEqual(names("es", [(0, "Hola a todos, soy Marta, de producto."), (1, "Buenas, me llamo Luis García."), (2, "Encantado.")]), [0: "Marta", 1: "Luis García"])
        XCTAssertEqual(names("es", [(0, "Yo soy Lucía, del equipo de diseño."), (1, "Me llamo Santiago."), (2, "Soy Rosa.")]), [0: "Lucía", 1: "Santiago", 2: "Rosa"])
        XCTAssertEqual(names("en", [(0, "Hi, I'm Tom and I work in sales."), (1, "My name is Priya Shah."), (2, "Nice to meet you.")]), [0: "Tom", 1: "Priya Shah"])
    }

    func testWhoIsCalledTwiceAndAnswers() {
        XCTAssertEqual(names("es", [
            (0, "Empezamos. Marta, ¿cómo va la migración?"), (1, "Va bien, terminamos ayer."),
            (0, "¿Y el presupuesto? ¿Qué opinas, Luis?"), (2, "Lo veo justo."),
            (0, "Vale. ¿Lo cierras tú, Marta?"), (1, "Sí, el viernes."), (0, "Adelante, Luis."), (2, "Falta una firma."),
        ]), [1: "Marta", 2: "Luis"])
        XCTAssertEqual(names("en", [
            (0, "What do you think, Sarah?"), (1, "It looks fine."), (2, "I agree."), (0, "Thanks, Omar."),
            (0, "Sarah, can you send it?"), (1, "Sure."), (2, "I can help."), (1, "Thanks, Omar."),
        ]), [1: "Sarah", 2: "Omar"])
    }

    func testOneCallIsEnoughOnlyBetweenTwo() {
        XCTAssertEqual(names("es", [(0, "Buenos días, Marta."), (1, "Hola.")]), [1: "Marta"])
        XCTAssertEqual(names("es", [(0, "Buenos días, Marta."), (1, "Hola."), (2, "Hola a los dos.")]), [:])
    }

    /// Words, places and people who are not talking.
    func testWhoIsOnlyMentionedGetsNoName() {
        XCTAssertEqual(names("es", [
            (0, "Bueno, seguimos."), (1, "Vale, perfecto."), (0, "Ayer hablé con Marta, que está en Madrid."), (1, "Claro, Marta lo sabe."),
            (0, "Soy de Madrid."), (1, "Soy Responsable de ventas."), (0, "Dijo: soy Pedro, y se fue."), (1, "No soy Marta."), (0, "Vive en Alcalá, Madrid."), (1, "Gracias, Bueno."),
        ]), [:])
        XCTAssertEqual(names("en", [
            (0, "Okay, let's go."), (1, "Sorry, what?"), (0, "I'm American."), (1, "I'm Wiki mad."), (0, "Um, right."), (1, "And he said, I'm Peter."),
            (0, "I'm Marketing Expert."), (0, "I'm sure Tom knows."), (1, "Right, so."),
        ]), [:])
    }

    func testWhenInDoubtNobodyGetsIt() {
        XCTAssertEqual(names("es", [(0, "Soy Ana."), (1, "Yo soy Ana."), (2, "Hola.")]), [:], "two with the same name")
        XCTAssertEqual(names("es", [(0, "Soy Ana."), (0, "Bueno, hoy soy Eva."), (1, "Hola.")]), [:], "two names for one")
        XCTAssertEqual(names("es", [(0, "Soy Ana, y hablo sola.")]), [:], "nobody to tell apart")
    }

    func testDocument() {
        var document = Transcription(title: "Reunión", text: "", language: "es", segments: segments([(0, "Soy Marta."), (1, "Soy Luis."), (2, "Y yo soy Eva.")]))
        document.speakerNames = ["0": "Yo", "2": "luis"]
        XCTAssertEqual(SpokenNames.names(in: document), [:], "who has a name keeps it, and nobody else gets the same")
        document.speakerNames = ["0": "Yo"]
        XCTAssertEqual(SpokenNames.names(in: document).mapValues(\.name), ["1": "Luis", "2": "Eva"])
        document.language = "fr"
        XCTAssertEqual(SpokenNames.names(in: document), [:])
    }

    func testTheUserTakesThemAwayOrKeepsThem() {
        var document = Transcription(title: "Reunión", text: "", language: "es", segments: segments([(0, "Soy Marta."), (1, "Hola.")]))
        document.speakerNames = ["0": "Marta", "1": "Yo"]
        document.spokenNames = ["0": SpokenName(name: "Marta", quote: "Soy Marta.", time: 0)]
        let editor = DocumentEditor(document: document)
        let undo = UndoManager()
        editor.undoManager = undo
        XCTAssertEqual(editor.spokenNames.keys.sorted(), [0])
        editor.removeSpokenNames()
        XCTAssertEqual(editor.document.speakerNames, ["1": "Yo"])
        XCTAssertTrue(editor.spokenNames.isEmpty)
        undo.undo()
        XCTAssertEqual(editor.document.speakerNames?["0"], "Marta")
        editor.keepSpokenNames()
        XCTAssertTrue(editor.spokenNames.isEmpty)
        XCTAssertEqual(editor.document.speakerNames?["0"], "Marta")
    }

    func testDocumentsFromBeforeStillOpen() throws {
        let old = try JSONEncoder().encode(Transcription(title: "Antes", text: "Hola"))
        XCTAssertNil(try JSONDecoder().decode(Transcription.self, from: old).spokenNames)
    }

    func testTheSummaryIsOffUntilTheUserTurnsItOn() {
        let saved = UserDefaults.standard.object(forKey: AIController.summarisesAlwaysKey)
        defer { UserDefaults.standard.set(saved, forKey: AIController.summarisesAlwaysKey) }
        UserDefaults.standard.removeObject(forKey: AIController.summarisesAlwaysKey)
        XCTAssertFalse(AIController.summarisesAlways)
    }

    func testTheSummaryHasNoMarks() {
        let lines = SummaryText.lines(of: "## Acuerdos\n- **Marta** envía el informe\n  - antes del viernes\n\n**Plazos**\nEl *lunes*")
        XCTAssertEqual(lines.map(\.kind), [.heading, .item(level: 0), .item(level: 1), .heading, .text])
        XCTAssertEqual(lines.map { String($0.text.characters) }, ["Acuerdos", "Marta envía el informe", "antes del viernes", "Plazos", "El lunes"])
    }
}
