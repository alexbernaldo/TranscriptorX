import XCTest
@testable import TranscriptorNative

@MainActor
final class SegmentTranslationTests: XCTestCase {

    func testLegacySegmentJSONDecodesWithoutNewFields() throws {
        let json = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","startTime":0,"endTime":1,"text":"Hola"}"#
        let s = try JSONDecoder().decode(TranscriptionSegment.self, from: Data(json.utf8))
        XCTAssertNil(s.translations)
        XCTAssertFalse(s.isFavorite)
    }

    func testStoreSegmentTranslationsMatchesByIdAndSkipsMissing() {
        let id1 = UUID()
        let id2 = UUID()
        let missingId = UUID()
        let seg1 = TranscriptionSegment(id: id1, startTime: 0, endTime: 1, text: "Hola")
        let seg2 = TranscriptionSegment(id: id2, startTime: 1, endTime: 2, text: "Mundo")
        let doc = Transcription(title: "Test", text: "Hola\nMundo", segments: [seg1, seg2])
        let editor = DocumentEditor(document: doc)

        editor.storeSegmentTranslations([id1: "Hello", missingId: "Ignored"], language: "en")

        XCTAssertEqual(editor.document.segments?[0].translations?["en"], "Hello")
        XCTAssertNil(editor.document.segments?[1].translations)
        XCTAssertEqual(editor.document.fullTextTranslations?["en"], "Hello")
    }

    func testMergeKeepsOnlyLanguagesPresentInAll() throws {
        var seg1 = TranscriptionSegment(startTime: 0, endTime: 1, text: "Hola")
        seg1.translations = ["en": "Hello", "fr": "Bonjour", "de": "Hallo"]
        var seg2 = TranscriptionSegment(startTime: 1, endTime: 2, text: "mundo")
        seg2.translations = ["en": "world", "fr": "monde", "it": "mondo"]

        let merged = try XCTUnwrap(EditorOperations.merge([seg1, seg2]))
        XCTAssertEqual(merged.text, "Hola mundo")
        XCTAssertEqual(merged.translations?["en"], "Hello world")
        XCTAssertEqual(merged.translations?["fr"], "Bonjour monde")
        XCTAssertNil(merged.translations?["de"])
        XCTAssertNil(merged.translations?["it"])

        // Also test mergeSegments alias
        let mergedAlias = try XCTUnwrap(EditorOperations.mergeSegments([seg1, seg2]))
        XCTAssertEqual(mergedAlias.translations?["en"], "Hello world")

        // Missing in one segment -> omitted
        var seg3 = TranscriptionSegment(startTime: 2, endTime: 3, text: "!")
        seg3.translations = nil
        let mergedNoCommon = try XCTUnwrap(EditorOperations.merge([seg1, seg3]))
        XCTAssertNil(mergedNoCommon.translations)
    }

    func testSplitDropsTranslations() throws {
        var seg = TranscriptionSegment(startTime: 0, endTime: 2, text: "Hola mundo")
        seg.translations = ["en": "Hello world", "fr": "Bonjour monde"]

        let result = try XCTUnwrap(EditorOperations.split(seg, atCharacterOffset: 5))
        XCTAssertNil(result.left.translations)
        XCTAssertNil(result.right.translations)

        let resultAlias = try XCTUnwrap(EditorOperations.splitSegment(seg, atCharacterOffset: 5))
        XCTAssertNil(resultAlias.left.translations)
        XCTAssertNil(resultAlias.right.translations)
    }

    func testTranslatedCopyFallsBackToOriginalText() {
        let word = TranscriptionSegment.WordTimestamp(start: 0, end: 0.5, text: "Hola")
        var seg1 = TranscriptionSegment(startTime: 0, endTime: 1, text: "Hola", words: [word])
        seg1.translations = ["en": "Hello"]
        let seg2 = TranscriptionSegment(startTime: 1, endTime: 2, text: "Mundo")

        let doc = Transcription(title: "Test", text: "Original", segments: [seg1, seg2])
        let translated = doc.translated(to: "en")

        XCTAssertEqual(translated.language, "en")
        XCTAssertEqual(translated.segments?[0].text, "Hello")
        XCTAssertNil(translated.segments?[0].words)
        XCTAssertEqual(translated.segments?[1].text, "Mundo")
        XCTAssertNil(translated.segments?[1].words)
        XCTAssertEqual(translated.text, "Hello\nMundo")

        // If fullTextTranslations is present, translated.text uses it
        let docWithFull = Transcription(
            title: "Test",
            text: "Original",
            segments: [seg1, seg2],
            fullTextTranslations: ["en": "Custom Full Translation"]
        )
        let translatedWithFull = docWithFull.translated(to: "en")
        XCTAssertEqual(translatedWithFull.text, "Custom Full Translation")
    }

    func testTranslationLanguagesCombinesSegmentsAndFullText() {
        var seg1 = TranscriptionSegment(startTime: 0, endTime: 1, text: "Uno")
        seg1.translations = ["en": "One", "fr": "Un"]
        var seg2 = TranscriptionSegment(startTime: 1, endTime: 2, text: "Dos")
        seg2.translations = ["it": "Due"]

        let doc = Transcription(
            title: "Test",
            text: "Uno\nDos",
            segments: [seg1, seg2],
            fullTextTranslations: ["de": "Eins\nZwei", "en": "One\nTwo"]
        )

        XCTAssertEqual(doc.translationLanguages, ["de", "en", "fr", "it"])
    }

    func testParseNumberedLinesAcceptsBothFormats() {
        let pipeFormat = "1|Hello\n2|World"
        XCTAssertEqual(TranslationController.parseNumberedLines(pipeFormat, expected: 2), ["Hello", "World"])

        let dotFormat = "1. Hello\n2. World"
        XCTAssertEqual(TranslationController.parseNumberedLines(dotFormat, expected: 2), ["Hello", "World"])
    }

    func testParseNumberedLinesRejectsMissingNumber() {
        let missingTwo = "1|Hello\n3|World"
        XCTAssertNil(TranslationController.parseNumberedLines(missingTwo, expected: 2))
        XCTAssertNil(TranslationController.parseNumberedLines(missingTwo, expected: 3))
    }

    func testParseNumberedLinesIgnoresBlankAndCommentLines() {
        let input = """
        # Header comment
        // Another comment
        Some introductory note

        1|Hello

           
        2. World
        // Trailing comment
        """
        XCTAssertEqual(TranslationController.parseNumberedLines(input, expected: 2), ["Hello", "World"])
    }

    func testAppleFinishedStoresPerSegmentWhenIdsMatch() {
        let id1 = UUID()
        let id2 = UUID()
        let seg1 = TranscriptionSegment(id: id1, startTime: 0, endTime: 1, text: "Hola")
        let seg2 = TranscriptionSegment(id: id2, startTime: 1, endTime: 2, text: "Mundo")
        let doc = Transcription(title: "Test", text: "Hola\nMundo", segments: [seg1, seg2])
        let editor = DocumentEditor(document: doc)

        let controller = TranslationController()
        controller.requestApple(editor: editor, segments: [seg1, seg2], source: "es", target: "en")
        guard let req = controller.appleRequest else {
            XCTFail("Missing appleRequest")
            return
        }
        XCTAssertEqual(req.ids, [id1, id2])
        XCTAssertEqual(req.texts, ["Hola", "Mundo"])

        controller.appleFinished(req, output: ["Hello", "World"])

        XCTAssertEqual(editor.document.segments?[0].translations?["en"], "Hello")
        XCTAssertEqual(editor.document.segments?[1].translations?["en"], "World")
        XCTAssertEqual(editor.document.fullTextTranslations?["en"], "Hello\nWorld")
    }

    func testAppleFinishedFallsBackToFullTextWhenEmptySegments() {
        let doc = Transcription(title: "Test", text: "Hola Mundo", segments: [])
        let editor = DocumentEditor(document: doc)

        let controller = TranslationController()
        controller.requestApple(editor: editor, segments: [], source: "es", target: "en")
        guard let req = controller.appleRequest else {
            XCTFail("Missing appleRequest")
            return
        }
        XCTAssertTrue(req.ids.isEmpty)
        XCTAssertEqual(req.texts, ["Hola Mundo"])

        controller.appleFinished(req, output: ["Hello World"])

        XCTAssertEqual(editor.document.fullTextTranslations?["en"], "Hello World")
    }

    func testTranslationDisplayEquality() {
        XCTAssertEqual(TranslationDisplay.original, TranslationDisplay.original)
        XCTAssertEqual(TranslationDisplay.translated("en"), TranslationDisplay.translated("en"))
        XCTAssertNotEqual(TranslationDisplay.translated("en"), TranslationDisplay.translated("fr"))
        XCTAssertEqual(TranslationDisplay.bilingual("en"), TranslationDisplay.bilingual("en"))
        XCTAssertNotEqual(TranslationDisplay.bilingual("en"), TranslationDisplay.translated("en"))
        XCTAssertNotEqual(TranslationDisplay.bilingual("en"), TranslationDisplay.original)
    }

    private func row(_ segment: TranscriptionSegment, in editor: DocumentEditor, display: TranslationDisplay) -> SegmentRow {
        let model = SegmentRowModel(
            segment: segment, showsSpeaker: false, speakerName: nil, stackedTimestamp: false, style: TX.TranscriptSize.normal.style,
            display: display, documentDuration: 2, isSelected: false, hasFocus: false, isEditing: false,
            isPlaying: false, matches: [], currentMatch: nil, saveFailed: false, isStartEstimated: false, flashes: false, isUnderlined: false, showsTimes: false)
        return SegmentRow(editor: editor, model: model, timesPopoverFor: .constant(nil))
    }

    func testSegmentRowAccessibilityLabelsForDisplayModes() {
        var seg = TranscriptionSegment(startTime: 0, endTime: 2, text: "Hola mundo")
        seg.translations = ["en": "Hello world"]
        let doc = Transcription(title: "Test", text: "Hola mundo", segments: [seg])
        let editor = DocumentEditor(document: doc)

        // Original display
        let rowOriginal = row(seg, in: editor, display: .original)
        XCTAssertTrue(rowOriginal.accessibilityLabel.contains("Hola mundo"))
        XCTAssertFalse(rowOriginal.accessibilityLabel.contains("Hello world"))

        // Translated display
        let rowTranslated = row(seg, in: editor, display: .translated("en"))
        XCTAssertTrue(rowTranslated.accessibilityLabel.contains("Hello world"))
        XCTAssertFalse(rowTranslated.accessibilityLabel.contains("Hola mundo"))

        // Bilingual display
        let rowBilingual = row(seg, in: editor, display: .bilingual("en"))
        XCTAssertTrue(rowBilingual.accessibilityLabel.contains("Hola mundo"))
        XCTAssertTrue(rowBilingual.accessibilityLabel.contains("Hello world"))
        XCTAssertTrue(rowBilingual.accessibilityLabel.contains(TXL.t("segment.a11y.translation", "Traducción:")))

        // Bilingual with missing translation falls back to original only
        let rowBilingualMissing = row(seg, in: editor, display: .bilingual("fr"))
        XCTAssertTrue(rowBilingualMissing.accessibilityLabel.contains("Hola mundo"))
        XCTAssertFalse(rowBilingualMissing.accessibilityLabel.contains("Traducción:"))
    }

    func testSRTExportUsesTranslatedTextAndKeepsTimes() async throws {
        var seg1 = TranscriptionSegment(startTime: 0.0, endTime: 1.0, text: "Hola")
        seg1.translations = ["en": "Hello"]
        var seg2 = TranscriptionSegment(startTime: 1.5, endTime: 3.0, text: "Mundo")
        seg2.translations = ["en": "World"]

        let doc = Transcription(
            title: "Test",
            text: "Hola\nMundo",
            language: "es",
            segments: [seg1, seg2]
        )

        let options = ExportKindOptions()

        // Export to SRT with textLanguage: "en"
        let enData = try await ExportEngine.data(for: doc, kind: .srt, options: options, textLanguage: "en")
        let enSRT = String(decoding: enData, as: UTF8.self)

        XCTAssertTrue(enSRT.contains("00:00:00,000 --> 00:00:01,000"))
        XCTAssertTrue(enSRT.contains("00:00:01,500 --> 00:00:03,000"))
        XCTAssertTrue(enSRT.contains("Hello"))
        XCTAssertTrue(enSRT.contains("World"))
        XCTAssertFalse(enSRT.contains("Hola"))
        XCTAssertFalse(enSRT.contains("Mundo"))

        // Export to SRT without textLanguage (or nil)
        let origData = try await ExportEngine.data(for: doc, kind: .srt, options: options, textLanguage: nil as String?)
        let origSRT = String(decoding: origData, as: UTF8.self)

        XCTAssertTrue(origSRT.contains("00:00:00,000 --> 00:00:01,000"))
        XCTAssertTrue(origSRT.contains("00:00:01,500 --> 00:00:03,000"))
        XCTAssertTrue(origSRT.contains("Hola"))
        XCTAssertTrue(origSRT.contains("Mundo"))
        XCTAssertFalse(origSRT.contains("Hello"))
        XCTAssertFalse(origSRT.contains("World"))
    }

    func testTextAndMarkdownExportWithTranslatedLanguage() async throws {
        var seg1 = TranscriptionSegment(startTime: 0.0, endTime: 1.0, text: "Hola")
        seg1.translations = ["en": "Hello"]
        var seg2 = TranscriptionSegment(startTime: 1.5, endTime: 3.0, text: "Mundo")
        seg2.translations = ["en": "World"]

        let doc = Transcription(
            title: "TestDoc",
            text: "Hola\nMundo",
            language: "es",
            segments: [seg1, seg2],
            fullTextTranslations: ["en": "Hello World Full"]
        )

        var options = ExportKindOptions()
        options.style = .segments
        options.includeTimestamps = false
        options.showSpeakerNames = false

        // Test TXT with textLanguage: "en"
        let txtData = try await ExportEngine.data(for: doc, kind: .txt, options: options, textLanguage: "en")
        let txt = String(decoding: txtData, as: UTF8.self)
        XCTAssertTrue(txt.contains("Hello"))
        XCTAssertTrue(txt.contains("World"))
        XCTAssertFalse(txt.contains("Hola"))

        // Test MD with textLanguage: "en"
        let mdData = try await ExportEngine.data(for: doc, kind: .md, options: options, textLanguage: "en")
        let md = String(decoding: mdData, as: UTF8.self)
        XCTAssertTrue(md.contains("Hello"))
        XCTAssertTrue(md.contains("World"))
        XCTAssertFalse(md.contains("Hola"))

        // Test CSV with textLanguage: "en"
        let csvData = try await ExportEngine.data(for: doc, kind: .csv, options: options, textLanguage: "en")
        let csv = String(decoding: csvData, as: UTF8.self)
        XCTAssertTrue(csv.contains("Hello"))
        XCTAssertTrue(csv.contains("World"))
        XCTAssertFalse(csv.contains("Hola"))
    }

    func testWriteExportWithTranslatedLanguage() async throws {
        var seg1 = TranscriptionSegment(startTime: 0.0, endTime: 1.0, text: "Buenos días")
        seg1.translations = ["en": "Good morning"]
        let doc = Transcription(
            title: "Greeting",
            text: "Buenos días",
            language: "es",
            segments: [seg1]
        )

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let options = ExportKindOptions()
        let url = try await ExportEngine.write(doc, kind: .srt, options: options, folder: tempDir, baseName: "Greeting (English)", textLanguage: "en")

        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        let content = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(content.contains("Good morning"))
        XCTAssertFalse(content.contains("Buenos días"))
    }
}
