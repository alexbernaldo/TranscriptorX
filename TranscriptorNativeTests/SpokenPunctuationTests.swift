import XCTest
@testable import TranscriptorNative

final class SpokenPunctuationTests: XCTestCase {

    func testEnglishCommandsAndSpacing() {
        XCTAssertEqual(SpokenPunctuation.apply("hello comma how are you question mark", language: "en"), "Hello, how are you?")
        XCTAssertEqual(SpokenPunctuation.apply("open parenthesis note close parenthesis new line done", language: "en"), "(note)\nDone")
    }

    func testSpanishCommands() {
        XCTAssertEqual(SpokenPunctuation.apply("abrir interrogación vienes cerrar interrogación", language: "es"), "¿Vienes?")
        XCTAssertEqual(SpokenPunctuation.apply("hola coma qué tal punto y aparte adiós", language: "es"), "Hola, qué tal.\n\nAdiós")
    }

    func testSpanishPuntoAfterPrepositionIsKept() {
        XCTAssertEqual(SpokenPunctuation.apply("llego a las cinco en punto", language: "es"), "Llego a las cinco en punto")
        XCTAssertEqual(SpokenPunctuation.apply("estoy a punto de salir", language: "es"), "Estoy a punto de salir")
    }

    func testAbsorbsWhisperPunctuationAroundCommand() {
        XCTAssertEqual(SpokenPunctuation.apply("Hola, coma, qué tal.", language: "es"), "Hola, qué tal.")
    }

    func testAccentedPhraseWordBoundaries() {
        XCTAssertEqual(SpokenPunctuation.apply("nueva línea siguiente frase", language: "es"), "\nSiguiente frase")
        XCTAssertEqual(SpokenPunctuation.apply("la comadreja es rápida", language: "es"), "La comadreja es rápida")
    }

    func testEnglishPeriodProtections() {
        XCTAssertEqual(SpokenPunctuation.apply("for a period of time", language: "en"), "For a period of time")
        XCTAssertEqual(SpokenPunctuation.apply("during the grace period", language: "en"), "During the grace period")
        XCTAssertEqual(SpokenPunctuation.apply("trial period ends now", language: "en"), "Trial period ends now")
        XCTAssertEqual(SpokenPunctuation.apply("done period next sentence", language: "en"), "Done. Next sentence")
    }

    func testSpanishComaProtections() {
        XCTAssertEqual(SpokenPunctuation.apply("está en coma profundo", language: "es"), "Está en coma profundo")
        XCTAssertEqual(SpokenPunctuation.apply("bueno coma vamos a ver", language: "es"), "Bueno, vamos a ver")
    }

    func testAutoLanguageAppliesBoth() {
        XCTAssertEqual(SpokenPunctuation.apply("hello comma how are you", language: "auto"), "Hello, how are you")
        XCTAssertEqual(SpokenPunctuation.apply("hola coma qué tal", language: "auto"), "Hola, qué tal")
    }

    func testDictationTextIntegration() {
        let raw = "Eh, hello comma world"
        let cleanedWithoutSpoken = DictationText.clean(raw, language: "en", removeFillers: true, spokenPunctuation: false)
        XCTAssertEqual(cleanedWithoutSpoken, "Hello comma world")

        let cleanedWithSpoken = DictationText.clean(raw, language: "en", removeFillers: true, spokenPunctuation: true)
        XCTAssertEqual(cleanedWithSpoken, "Hello, world")
    }

    // MARK: - Polisher Tests

    private struct EchoEchoEchoClient: LocalLLMClient {
        let kind = AIProviderKind.ollama
        let displayName = "Echo 3x"
        func isAvailable() async -> Bool { true }
        func chat(system: String, user: String, temperature: Double) async throws -> String {
            "\(user) \(user) \(user)"
        }
    }

    private struct TooShortClient: LocalLLMClient {
        let kind = AIProviderKind.ollama
        let displayName = "Too Short"
        func isAvailable() async -> Bool { true }
        func chat(system: String, user: String, temperature: Double) async throws -> String {
            "x"
        }
    }

    private struct ValidPolishClient: LocalLLMClient {
        let kind = AIProviderKind.ollama
        let displayName = "Valid Polish"
        func isAvailable() async -> Bool { true }
        func chat(system: String, user: String, temperature: Double) async throws -> String {
            "Hola, mundo."
        }
    }

    private struct SleepingClient: LocalLLMClient {
        let kind = AIProviderKind.ollama
        let displayName = "Sleeping"
        func isAvailable() async -> Bool { true }
        func chat(system: String, user: String, temperature: Double) async throws -> String {
            try await Task.sleep(nanoseconds: 200_000_000)
            return "Too late"
        }
    }

    private struct ErrorClient: LocalLLMClient {
        let kind = AIProviderKind.ollama
        let displayName = "Error"
        func isAvailable() async -> Bool { true }
        func chat(system: String, user: String, temperature: Double) async throws -> String {
            throw NSError(domain: "test", code: 1)
        }
    }

    private struct EmptyClient: LocalLLMClient {
        let kind = AIProviderKind.ollama
        let displayName = "Empty"
        func isAvailable() async -> Bool { true }
        func chat(system: String, user: String, temperature: Double) async throws -> String {
            "   \n  "
        }
    }

    func testPolisherRejectsWildLengthChanges() async {
        let original = "esto es una prueba de dictado"
        let tripled = await DictationPolisher.polish(original, language: "es", client: EchoEchoEchoClient())
        XCTAssertEqual(tripled, original, "Polisher should reject responses > 1.6x length")

        let tooShort = await DictationPolisher.polish(original, language: "es", client: TooShortClient())
        XCTAssertEqual(tooShort, original, "Polisher should reject responses < 0.5x length")
    }

    func testPolisherAcceptsValidPolishedText() async {
        let original = "hola mundo"
        let polished = await DictationPolisher.polish(original, language: "es", client: ValidPolishClient())
        XCTAssertEqual(polished, "Hola, mundo.", "Polisher should return polished text within length bounds")
    }

    func testPolisherReturnsOriginalOnTimeout() async {
        let original = "texto que tarda demasiado"
        let timeoutResult = await DictationPolisher.polish(original, language: "es", client: SleepingClient(), timeout: 0.05)
        XCTAssertEqual(timeoutResult, original, "Polisher should return original text on timeout")

        let errorResult = await DictationPolisher.polish(original, language: "es", client: ErrorClient())
        XCTAssertEqual(errorResult, original, "Polisher should return original text on client error")

        let emptyResult = await DictationPolisher.polish(original, language: "es", client: EmptyClient())
        XCTAssertEqual(emptyResult, original, "Polisher should return original text on empty response")
    }

    func testDictationPreferencesPolishWithAI() {
        let previous = DictationPreferences.polishWithAI
        defer { DictationPreferences.polishWithAI = previous }

        DictationPreferences.polishWithAI = true
        XCTAssertTrue(DictationPreferences.polishWithAI)
        DictationPreferences.polishWithAI = false
        XCTAssertFalse(DictationPreferences.polishWithAI)
    }

    func testTheNamesOfTheSignsCanBeSaid() {
        for (text, expected) in [("me gusta el punto de cruz", "Me gusta el punto de cruz"), ("una nueva línea de productos", "Una nueva línea de productos"),
                                 ("perdimos por dos puntos", "Perdimos por dos puntos"), ("quiere que coma algo", "Quiere que coma algo")] {
            XCTAssertEqual(SpokenPunctuation.apply(text, language: "es"), expected)
        }
        XCTAssertEqual(SpokenPunctuation.apply("a new line of clothes", language: "en"), "A new line of clothes")
        for text in ["Within a short period of time", "In that time period, it grew", "There is a quote from him"] { XCTAssertEqual(SpokenPunctuation.apply(text, language: "en"), text) }
        XCTAssertEqual(SpokenPunctuation.apply("por otro punto, tenemos esto", language: "es"), "Por otro punto, tenemos esto")
    }

    func testQuotesAndHyphens() {
        XCTAssertEqual(SpokenPunctuation.apply("he said quote stop quote and left", language: "en"), "He said \"stop\" and left")
        XCTAssertEqual(SpokenPunctuation.apply("he said open quote stop close quote and left", language: "en"), "He said \"stop\" and left")
        XCTAssertEqual(SpokenPunctuation.apply("teórico guion práctico", language: "es"), "Teórico-práctico")
        XCTAssertEqual(SpokenPunctuation.apply("lista nueva línea guion pan nueva línea guion leche", language: "es"), "Lista\n- Pan\n- Leche")
    }

    func testAQuestionAfterACommaKeepsItsSmallLetter() {
        XCTAssertEqual(SpokenPunctuation.apply("hola coma abrir interrogación vienes cerrar interrogación sí", language: "es"), "Hola, ¿vienes? Sí")
    }

    func testAnAbbreviationDoesNotPutACapital() {
        XCTAssertEqual(SpokenPunctuation.apply("lo dijo el sr. alcalde", language: "es"), "Lo dijo el sr. alcalde")
    }
}
