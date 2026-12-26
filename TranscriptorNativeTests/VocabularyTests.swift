import XCTest
@testable import TranscriptorNative

final class VocabularyTests: XCTestCase {
    private func correct(_ words: [(String, Float?)], _ terms: [String]) -> [WordSentenceGrouping.TimedWord] {
        VocabularyCorrector.correct(words.enumerated().map {
            .init(start: Double($0), end: Double($0) + 0.5, text: $1.0, confidence: $1.1)
        }, terms: terms)
    }

    func testCorrectsADoubtfulWordAndKeepsItsPunctuationAndTimes() {
        let words = correct([("con", 0.9), ("kubernetis,", 0.4), ("bien", 0.9)], ["Kubernetes"])
        XCTAssertEqual(words.map(\.text), ["con", "Kubernetes,", "bien"])
        XCTAssertEqual(words[1].start, 1)
        XCTAssertEqual(words[1].end, 1.5)
    }

    func testASureWordIsLeftAlone() {
        XCTAssertEqual(correct([("Marina", 0.95)], ["Marino"]).map(\.text), ["Marina"])
    }

    func testCapitalsAndAccentsAreAlwaysFixed() {
        XCTAssertEqual(correct([("github", 0.99), ("nunez.", nil)], ["GitHub", "Núñez"]).map(\.text), ["GitHub", "Núñez."])
    }

    func testTermsOfSeveralWords() {
        XCTAssertEqual(
            correct([("en", 0.9), ("transcritor", 0.5), ("equis", 0.9), ("hoy", 0.9)], ["Transcriptor equis"]).map(\.text),
            ["en", "Transcriptor", "equis", "hoy"])
    }

    func testATermHeardAsTwoWordsIsJoined() {
        let words = correct([("con", 0.9), ("Lumen.", 0.9), ("con", 0.9), ("Lumenal", 0.9)], ["Conlumen"])
        XCTAssertEqual(words.map(\.text), ["Conlumen.", "con", "Lumenal"])
        XCTAssertEqual(words[0].end, 1.5)
    }

    func testWithoutConfidenceOnlyVeryCloseWordsChange() {
        XCTAssertEqual(correct([("kubernetis", nil), ("casas", nil)], ["Kubernetes", "Cases"]).map(\.text), ["Kubernetes", "casas"])
    }

    func testTermsOfASentence() {
        XCTAssertEqual(
            ContextTerms.terms(in: "Reunión de Conlumen con el profesor. Hablamos de SLURM, Docker y Kubernetes en el clúster."),
            ["Conlumen", "SLURM", "Docker", "Kubernetes"])
        XCTAssertEqual(ContextTerms.terms(in: "Clase sobre redes neuronales. Usamos GPT-4 y iOS."), ["GPT-4", "iOS"])
        XCTAssertEqual(ContextTerms.terms(in: "Reunión semanal"), [])
        XCTAssertEqual(ContextTerms.terms(in: "Con Tramio."), ["Tramio"])
        XCTAssertEqual(ContextTerms.terms(in: "RESUMEN DE LA CLASE DE HOY POR LA TARDE"), [])
    }

    func testPeopleAlsoByOneOfTheirNames() {
        let terms = ContextTerms.terms(in: "Entrevista con Andrés Molina sobre su trabajo.")
        XCTAssertEqual(terms.first, "Andrés Molina")
        XCTAssertTrue(terms.contains("Andrés"), "\(terms)")
    }

    func testTermsOfAList() {
        XCTAssertEqual(ContextTerms.terms(in: "Nombres: Conlumen, Andrés Molina y clúster\nconlumen; Tramio"),
                       ["Conlumen", "Andrés Molina", "clúster", "Tramio"])
    }

    func testTheContextOfAnAudioGoesLastInThePrompt() {
        var settings = TranscriptionSettings.default
        settings.initialPrompt = "Clase."
        settings.context = "Con Tramio."
        XCTAssertTrue(settings.whisperPrompt.hasPrefix("Clase."))
        XCTAssertTrue(settings.whisperPrompt.hasSuffix("Con Tramio."))
        XCTAssertEqual(settings.terms.first, "Tramio")
    }

    func testPromptJoinsContextAndWords() {
        XCTAssertEqual(Vocabulary.prompt("Clase.", adding: ["Kubernetes", "Núñez"]), "Clase. Kubernetes, Núñez")
        XCTAssertEqual(Vocabulary.prompt("", adding: []), "")
    }
}
