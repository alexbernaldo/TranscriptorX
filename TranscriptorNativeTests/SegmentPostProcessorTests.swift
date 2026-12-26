import XCTest
@testable import TranscriptorNative

final class SegmentPostProcessorTests: XCTestCase {
    typealias Word = TranscriptionSegment.WordTimestamp

    private var suiteName: String!
    private var testDefaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "tests.cleanup.\(UUID().uuidString)"
        testDefaults = UserDefaults(suiteName: suiteName)!
        TextCleanupPreferences.store = testDefaults
    }

    override func tearDown() {
        testDefaults.removePersistentDomain(forName: suiteName)
        TextCleanupPreferences.store = .standard
        super.tearDown()
    }

    private func seg(_ text: String, _ start: TimeInterval = 0.0, _ end: TimeInterval = 1.0, words: [Word]? = nil) -> TranscriptionSegment {
        TranscriptionSegment(startTime: start, endTime: end, text: text, words: words)
    }

    // MARK: - Hallucinations & Ignored Filtering

    func testIgnoresHallucinationsCaseInsensitive() {
        let p = SegmentPostProcessor(ignored: ["Thank you for watching."], replacements: [], caseSensitive: false, wholeWords: true, removeLeadingDash: true)
        let out = p.process([seg("  thank YOU for watching. "), seg("Hola")])
        XCTAssertEqual(out.map(\.text), ["Hola"])
    }

    func testDropsEmptySegments() {
        let p = SegmentPostProcessor(ignored: [], replacements: [], caseSensitive: false, wholeWords: true, removeLeadingDash: true)
        let out = p.process([seg("   "), seg("\n\t"), seg("Valido")])
        XCTAssertEqual(out.map(\.text), ["Valido"])
    }

    // MARK: - Duplicate Removal & Collapsing

    func testDropsConsecutiveDuplicateWithSameDurationOnly() {
        let p = SegmentPostProcessor(ignored: [], replacements: [], caseSensitive: false, wholeWords: true, removeLeadingDash: false)

        // ("A",0-2) ("A",2-4) -> same duration (2s), same text -> drops second -> 1 segment
        let sameDur = p.process([seg("A", 0, 2), seg("A", 2, 4)])
        XCTAssertEqual(sameDur.count, 1)
        XCTAssertEqual(sameDur[0].startTime, 0)
        XCTAssertEqual(sameDur[0].endTime, 2)

        // ("A",0-2) ("A",2-5) -> diff duration (2s vs 3s) -> keeps both -> 2 segments
        let diffDur = p.process([seg("A", 0, 2), seg("A", 2, 5)])
        XCTAssertEqual(diffDur.count, 2)
        XCTAssertEqual(diffDur[0].endTime, 2)
        XCTAssertEqual(diffDur[1].endTime, 5)
    }

    func testCollapsesRunOfThreeIdenticalSegments() {
        let p = SegmentPostProcessor(ignored: [], replacements: [], caseSensitive: false, wholeWords: true, removeLeadingDash: false)
        // ("A",0-1)("A",1-3)("A",3-4) -> [("A",0-4)]
        let out = p.process([seg("A", 0, 1), seg("A", 1, 3), seg("A", 3, 4)])
        XCTAssertEqual(out.count, 1)
        XCTAssertEqual(out[0].text, "A")
        XCTAssertEqual(out[0].startTime, 0)
        XCTAssertEqual(out[0].endTime, 4)
    }

    // MARK: - Replacements

    func testWholeWordReplacementKeepsSubstrings() {
        let p = SegmentPostProcessor(ignored: [], replacements: [GlobalReplaceItem(original: "IA", replacement: "AI")], caseSensitive: true, wholeWords: true, removeLeadingDash: false)
        XCTAssertEqual(p.applyReplacements(to: "La IA y la MIA"), "La AI y la MIA")
    }

    func testReplacementWithDollarSignIsLiteral() {
        let p = SegmentPostProcessor(ignored: [], replacements: [GlobalReplaceItem(original: "precio", replacement: "$1")], caseSensitive: false, wholeWords: true, removeLeadingDash: false)
        XCTAssertEqual(p.applyReplacements(to: "El precio total"), "El $1 total")
    }

    // MARK: - Word Timestamps & Leading Dash

    func testLeadingDashRemovedAndWordsKept() {
        let words = [
            Word(start: 0.0, end: 0.1, text: " -"),
            Word(start: 0.2, end: 0.5, text: " Hola"),
            Word(start: 0.6, end: 1.0, text: " mundo")
        ]
        let p = SegmentPostProcessor(ignored: [], replacements: [], caseSensitive: false, wholeWords: true, removeLeadingDash: true)
        let out = p.process([seg("- Hola mundo", 0, 1.0, words: words)])
        XCTAssertEqual(out.count, 1)
        XCTAssertEqual(out[0].text, "Hola mundo")
        XCTAssertEqual(out[0].words?.count, 2)
        XCTAssertEqual(out[0].words?.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }, ["Hola", "mundo"])
    }

    func testReplacementInvalidatesMismatchedWords() {
        let words = [
            Word(start: 0.0, end: 0.5, text: "Hola"),
            Word(start: 0.6, end: 1.0, text: "mundo")
        ]
        let p = SegmentPostProcessor(ignored: [], replacements: [GlobalReplaceItem(original: "mundo", replacement: "mundo entero")], caseSensitive: false, wholeWords: true, removeLeadingDash: false)
        let out = p.process([seg("Hola mundo", 0, 1.0, words: words)])
        XCTAssertEqual(out.count, 1)
        XCTAssertEqual(out[0].text, "Hola mundo entero")
        XCTAssertNil(out[0].words)
    }

    // MARK: - TranscriptionResult Processing

    func testProcessResultRebuildsPlainText() {
        let p = SegmentPostProcessor(
            ignored: ["[BLANK_AUDIO]"],
            replacements: [],
            caseSensitive: false,
            wholeWords: true,
            removeLeadingDash: true
        )
        var result = TranscriptionResult(segments: [
            seg("[BLANK_AUDIO]", 0, 1),
            seg("Hola", 1, 2),
            seg("mundo", 2, 3)
        ])
        result.speakerDetectionError = "Diarization failed"
        let processed = p.process(result)
        XCTAssertEqual(processed.plainText, "Hola mundo")
        XCTAssertEqual(processed.segments.count, 2)
        XCTAssertEqual(processed.speakerDetectionError, "Diarization failed")
    }

    func testProcessTranscriptionResultRecalculatesPlainText() {
        let p = SegmentPostProcessor(ignored: ["[BLANK_AUDIO]"], replacements: [GlobalReplaceItem(original: "test", replacement: "prueba")], caseSensitive: false, wholeWords: true, removeLeadingDash: true)
        let res = TranscriptionResult(segments: [
            seg("Primer test", 0, 2),
            seg("[BLANK_AUDIO]", 2, 4),
            seg("- Segundo test", 4, 6)
        ])
        let processed = p.process(res)
        XCTAssertEqual(processed.segments.count, 2)
        XCTAssertEqual(processed.plainText, "Primer prueba Segundo prueba")
    }

    func testProcessTranscriptionResultEmptySegmentsAppliesReplacementsToPlainText() {
        let p = SegmentPostProcessor(ignored: [], replacements: [GlobalReplaceItem(original: "hola", replacement: "adios")], caseSensitive: false, wholeWords: true, removeLeadingDash: true)
        let res = TranscriptionResult(plainText: "hola a todos")
        let processed = p.process(res)
        XCTAssertEqual(processed.plainText, "adios a todos")
    }

    // MARK: - Import / Export & Preferences

    func testImportAcceptsOtherFormatsAndDeduplicates() throws {
        // The format of other apps, with id, duplicate original with different casing, and empty original
        let json = """
        [
            {"id": "E621E1F8-C36C-495A-93FC-0C247A3E6E5F", "original": "IA", "replacement": "Old AI"},
            {"original": "", "replacement": "discard me"},
            {"original": "ia", "replacement": "New AI"},
            {"original": "ML", "replacement": "Machine Learning"}
        ]
        """.data(using: .utf8)!

        let items = try TextCleanupPreferences.importReplacements(json)
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items.first(where: { $0.original.caseInsensitiveCompare("ia") == .orderedSame })?.replacement, "New AI")
        XCTAssertEqual(items.first(where: { $0.original == "ML" })?.replacement, "Machine Learning")
    }

    func testExportReplacementsFormat() throws {
        let items = [
            GlobalReplaceItem(original: "Beta", replacement: "B"),
            GlobalReplaceItem(original: "Alpha", replacement: "A")
        ]
        let data = try TextCleanupPreferences.exportReplacements(items)
        let jsonString = String(data: data, encoding: .utf8)!
        XCTAssertTrue(jsonString.contains("\"original\" : \"Beta\"") || jsonString.contains("\"original\": \"Beta\""))
        XCTAssertFalse(jsonString.contains("\"id\""))
    }

    func testEffectiveIgnoredHonoursRejectedDefaults() {
        TextCleanupPreferences.registerDefaults()
        let initialEffective = TextCleanupPreferences.effectiveIgnored
        XCTAssertTrue(initialEffective.contains("[BLANK_AUDIO]"))

        // Reject default
        TextCleanupPreferences.rejectedDefaults = ["[BLANK_AUDIO]"]
        TextCleanupPreferences.userIgnored = ["Custom Hallucination"]

        let updated = TextCleanupPreferences.effectiveIgnored
        XCTAssertFalse(updated.contains("[BLANK_AUDIO]"))
        XCTAssertTrue(updated.contains("Custom Hallucination"))
    }

    func testCurrentProcessorRespectsEnabledPreference() {
        TextCleanupPreferences.registerDefaults()
        TextCleanupPreferences.enabled = true
        XCTAssertNotNil(SegmentPostProcessor.current())

        TextCleanupPreferences.enabled = false
        XCTAssertNil(SegmentPostProcessor.current())
    }

    func testInventedPhrasesAreDroppedOnlyInWhisper() {
        TextCleanupPreferences.registerDefaults()
        TextCleanupPreferences.userIgnored = ["Mi frase."]
        func texts(_ engine: ModelEngineKind, _ style: TranscriptStyle = .clean) -> [String]? {
            SegmentPostProcessor.current(engine: engine, style: style)?
                .process([seg("Gracias por ver el vídeo.", 0, 1), seg("Mi frase.", 1, 3), seg("Sí.", 3, 4), seg("Sí.", 4, 5)]).map(\.text)
        }
        XCTAssertEqual(texts(.whisper), ["Sí."])
        XCTAssertEqual(texts(.cohere), ["Gracias por ver el vídeo.", "Sí.", "Sí."])
        XCTAssertEqual(texts(.parakeet), ["Gracias por ver el vídeo.", "Sí.", "Sí."])
        XCTAssertEqual(texts(.cohere, .literal), ["Gracias por ver el vídeo.", "Mi frase.", "Sí.", "Sí."])
    }

    func testLiteralKeepsRepetitionsAndAppliesReplacements() {
        TextCleanupPreferences.registerDefaults()
        TextCleanupPreferences.replacements = [GlobalReplaceItem(original: "no", replacement: "NO")]
        let segments = [seg("no", 0, 1), seg("no", 1, 2), seg("no", 2, 3)]
        XCTAssertEqual(SegmentPostProcessor.current(engine: .parakeet, style: .literal)?.process(segments).map(\.text), ["NO", "NO", "NO"])
        XCTAssertEqual(SegmentPostProcessor.current(engine: .parakeet)?.process(segments).map(\.text), ["NO"])
    }

    func testWhatWhisperInventsIsDroppedWithAnyMarks() {
        var processor = SegmentPostProcessor(ignored: TextCleanupPreferences.defaultIgnored.filter { $0 != "[Risas]" })
        processor.dropsSounds = true
        processor.keptSounds = ["[risas]"]
        let invented = ["Thanks for watching", "¡Gracias por ver el vídeo!", "ご視聴ありがとうございました。", "[MUSIC PLAYING]", "( retirement bell rang )", "*crickets*", "♪ ♪", "(C) TV GELDERLAND 2021"]
        let said = ["[Risas]", "Gracias.", "Thank you.", "(1) Primero", "Hola (a todos)", "(esto lo dijo una persona entre paréntesis)", "El canal es suyo."]
        let segments = (invented + said).enumerated().map { TranscriptionSegment(startTime: Double($0) * 2, endTime: Double($0) * 2 + 1 + Double($0) / 100, text: $1) }
        XCTAssertEqual(processor.process(segments).map(\.text), said)
    }

    func testTheListOfInventedPhrasesHasNoRepeats() {
        let keys = TextCleanupPreferences.defaultIgnored.map(SegmentPostProcessor.key)
        XCTAssertEqual(Dictionary(grouping: keys) { $0 }.filter { $0.value.count > 1 }.map(\.key), [])
    }
}
