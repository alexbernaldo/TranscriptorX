import XCTest
@testable import TranscriptorNative

@MainActor
final class VocabularySuggestionsTests: XCTestCase {
    override func tearDown() async throws {
        UserDefaults.standard.removeVolatileDomain(forName: UserDefaults.argumentDomain)
    }

    private func use(_ preferences: [String: Any]) {
        UserDefaults.standard.setVolatileDomain(preferences.merging(
            ["dictation.customWords": [String](), VocabularySuggestions.offeredKey: [String: Int](), "app_ui_language": "es"]) { first, _ in first },
            forName: UserDefaults.argumentDomain)
    }

    private func terms(_ written: String, _ corrected: String, _ language: String = "es") -> [String] {
        CorrectionFinder.terms(from: written, to: corrected) { CorrectionFinder.isWord($0, language: language) }
    }

    // MARK: - What is worth learning

    func testAMisheardNameOrTermIsWorthLearning() {
        XCTAssertEqual(terms("Falta validar Kubernetis en pruebas.", "Falta validar Kubernetes en pruebas."), ["Kubernetes"])
        XCTAssertEqual(terms("Lo lanzamos con eslurm hoy.", "Lo lanzamos con SLURM hoy."), ["SLURM"])
        XCTAssertEqual(terms("El equipo de con Lumen ganó.", "El equipo de Conlumen ganó."), ["Conlumen"])
        XCTAssertEqual(terms("Hablé con andres molinas ayer.", "Hablé con Andrés Molina ayer."), ["Andrés Molina"])
        XCTAssertEqual(terms("We use gwen here.", "We use Qwen here.", "en"), ["Qwen"])
    }

    func testOrdinaryChangesAreNotWorthLearning() {
        XCTAssertEqual(terms("La casa es grande.", "La caza es grande."), [])
        XCTAssertEqual(terms("hola a todos", "Hola a todos"), [])
        XCTAssertEqual(terms("Vamos al lunes.", "Vamos el lunes."), [])
        // Written again, and not corrected.
        XCTAssertEqual(terms("Lo vemos mañana.", "Lo vemos con Marta en Madrid."), [])
        XCTAssertEqual(terms("Lo vemos el martes.", "Lo vemos con Kubernetes."), [])
        XCTAssertEqual(terms("Igual.", "Igual."), [])
        XCTAssertEqual(terms("", "Kubernetes"), [])
    }

    func testAnUnknownLanguageOnlyTeachesNames() {
        XCTAssertEqual(terms("a kubernetis b", "a Kubernetes b", "ilo"), ["Kubernetes"])
        XCTAssertEqual(terms("a naimbagx b", "a naimbag b", "ilo"), [])
    }

    func testFindsEachChange() {
        let changes = CorrectionFinder.changes(from: ["a", "b", "c", "d", "e"], to: ["a", "x", "c", "d", "y", "z"])
        XCTAssertEqual(changes.map(\.old), [1..<2, 4..<5])
        XCTAssertEqual(changes.map(\.new), [1..<2, 4..<6])
        XCTAssertTrue(CorrectionFinder.changes(from: ["a"], to: ["a"]).isEmpty)
        XCTAssertTrue(CorrectionFinder.changes(from: [], to: []).isEmpty)
    }

    func testNamesOfPeopleAndNotTheirRoles() {
        for name in ["Marta", "Andrés Molina", "Laura"] { XCTAssertTrue(ContextTerms.isPerson(name), name) }
        for name in ["Hablante 2", "Speaker 1", "yo", "", "Profesor"] { XCTAssertFalse(ContextTerms.isPerson(name), name) }
    }

    // MARK: - When it asks

    func testNeverAsksAboutWhatIsSavedOrWasLetPass() {
        let edit = ("Falta Kubernetis ya.", "Falta Kubernetes ya.")
        use([:])
        XCTAssertEqual(VocabularySuggestions.terms(from: edit.0, to: edit.1, language: "es"), ["Kubernetes"])
        use(["dictation.customWords": ["kubernetes"]])
        XCTAssertEqual(VocabularySuggestions.terms(from: edit.0, to: edit.1, language: "es"), [])
        use([VocabularySuggestions.offeredKey: ["kubernetes": VocabularySuggestions.maximumOffers]])
        XCTAssertEqual(VocabularySuggestions.terms(from: edit.0, to: edit.1, language: "es"), [])
        use([VocabularySuggestions.key: false])
        XCTAssertEqual(VocabularySuggestions.terms(from: edit.0, to: edit.1, language: "es"), [])
        XCTAssertEqual(VocabularySuggestions.terms(named: "Marta"), [])
    }

    func testTheQuestionNamesTheWords() {
        use([:])
        XCTAssertEqual(VocabularySuggestions.question(["Kubernetes", "SLURM"]), "¿Guardar «Kubernetes», «SLURM» en el vocabulario?")
        use(["app_ui_language": "en"])
        XCTAssertEqual(VocabularySuggestions.question(["Kubernetes"]), "Save “Kubernetes” in the vocabulary?")
    }

    // MARK: - After a dictation

    func testOnlyLooksAtAFieldThatHasTheDictation() throws {
        XCTAssertNil(PastedText(field: "otra cosa", pasted: "hola"))
        XCTAssertNil(PastedText(field: "hola", pasted: " "))
        XCTAssertNil(PastedText(field: String(repeating: "a", count: PastedText.maximumLength) + "hola", pasted: "hola"))
        let pasted = try XCTUnwrap(PastedText(field: "Hola, Ana. Falta Kubernetis ya.", pasted: "Falta Kubernetis ya. "))
        XCTAssertEqual(pasted.change(to: "Hola, Ana. Falta Kubernetis ya."), .same)
        XCTAssertEqual(pasted.change(to: "Hola, Ana. Falta Kubernetes ya."), .edited("Hola, Ana. Falta Kubernetes ya."))
        // The message was sent, or a password is being written somewhere.
        XCTAssertEqual(pasted.change(to: ""), .gone)
        XCTAssertEqual(pasted.change(to: nil), .gone)
    }
}
