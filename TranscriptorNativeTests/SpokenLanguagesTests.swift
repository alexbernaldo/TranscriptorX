import AVFoundation
import CoreML
import XCTest
@testable import TranscriptorNative

final class SpokenLanguagesTests: XCTestCase {
    private let spanish = Locale(identifier: "es")
    private let english = Locale(identifier: "en")

    // MARK: - The list

    func testTheListHasEveryLanguageOnce() {
        XCTAssertGreaterThan(SpokenLanguages.count(Set(SpokenLanguages.all.map(\.code))), 1_600)
        XCTAssertEqual(Set(SpokenLanguages.all.map(\.code)).count, SpokenLanguages.all.count)
        XCTAssertEqual(Set(SpokenLanguages.all.compactMap(\.whisperCode)).count, 100)
        XCTAssertTrue(SpokenLanguages.all.allSatisfy { $0.isInOmnilingual || $0.whisperCode != nil })
        XCTAssertTrue(SpokenLanguages.common.allSatisfy { SpokenLanguages.language($0) != nil })
        XCTAssertTrue(SpokenLanguageListener.labels.allSatisfy { SpokenLanguages.language($0) != nil })
        XCTAssertEqual(Set(SpokenLanguageListener.labels).count, 107)
    }

    func testEveryLanguageOfTheOtherModelsIsInTheList() {
        for model in ModelCatalog.all {
            XCTAssertTrue(model.languages.allSatisfy { SpokenLanguages.language($0) != nil }, model.id)
        }
    }

    func testEveryLanguageHasANameInBothLanguagesOfTheApp() {
        for locale in [spanish, english] {
            for language in SpokenLanguages.all {
                let name = SpokenLanguages.name(language.code, in: locale)
                XCTAssertFalse(name.isEmpty || name == language.code, "\(language.code) \(locale.identifier)")
            }
            XCTAssertEqual(Set(SpokenLanguages.sorted(in: locale).map(\.code)).count, SpokenLanguages.all.count)
        }
        XCTAssertEqual(SpokenLanguages.name("es", in: spanish), "español")
        XCTAssertEqual(SpokenLanguages.name("az-Cyrl", in: spanish), "azerbaiyano (cirílico)")
        XCTAssertEqual(SpokenLanguages.name("az", in: english), "Azerbaijani")
    }

    func testCodesWrittenInOtherWays() {
        XCTAssertEqual(SpokenLanguages.base("pt-BR"), "pt")
        XCTAssertEqual(SpokenLanguages.base("ES_es"), "es")
        XCTAssertEqual(SpokenLanguages.base("jw"), "jv")
        XCTAssertEqual(SpokenLanguages.base("AZ-cyrl"), "az-Cyrl")
        XCTAssertEqual(SpokenLanguages.base("ast"), "ast")
        XCTAssertNil(SpokenLanguages.base("auto"))
        XCTAssertNil(SpokenLanguages.base(""))
        XCTAssertEqual(SpokenLanguages.language("jv")?.whisperCode, "jw")
        XCTAssertEqual(SpokenLanguages.language("fil")?.whisperCode, "tl")
    }

    func testSearchesByAnyOfItsNames() {
        XCTAssertEqual(SpokenLanguages.search("aleman", in: spanish).first?.code, "de")
        XCTAssertEqual(SpokenLanguages.search("German", in: spanish).first?.code, "de")
        XCTAssertEqual(SpokenLanguages.search("euskara", in: english).first?.code, "eu")
        XCTAssertGreaterThan(SpokenLanguages.search("quechua", in: spanish).count, 5)
        XCTAssertTrue(SpokenLanguages.search("xxxx", in: spanish).isEmpty)
        XCTAssertEqual(SpokenLanguages.search(" ", in: spanish).count, SpokenLanguages.all.count)
    }

    // MARK: - Letters

    func testAScriptOnlyWritesItsLetters() {
        let latin = WritingScript(code: "Latn")
        XCTAssertTrue(["a", "ñ", "Ụ", "7", ",", " ", "¿"].allSatisfy(latin.writes))
        XCTAssertFalse(["я", "ا", "你", "क"].contains(where: latin.writes))
        XCTAssertTrue(WritingScript(code: "Beng").writes("।"))
        XCTAssertFalse(WritingScript(code: "Beng").writes("क"))
        XCTAssertTrue(["の", "カ", "漢", "ー"].allSatisfy(WritingScript(code: "Jpan").writes))
        XCTAssertTrue(WritingScript(code: "Hant").writes("漢"))
    }

    func testTheFirstLetterTellsTheReadingDirection() {
        XCTAssertTrue(WritingScript.isRightToLeft("«مرحبا» hello"))
        XCTAssertTrue(WritingScript.isRightToLeft("12: שלום"))
        XCTAssertFalse(WritingScript.isRightToLeft("Hola, مرحبا"))
        XCTAssertFalse(WritingScript.isRightToLeft("123"))
    }

    func testExportsAnArabicTextFromTheRight() throws {
        let segments = [TranscriptionSegment(startTime: 0, endTime: 2, text: "مرحبا بكم في الاجتماع", speaker: 1)]
        func html(_ segments: [TranscriptionSegment], _ language: String) throws -> String {
            let transcription = Transcription(title: "x", text: segments.map(\.text).joined(separator: " "), language: language,
                                              duration: 2, segments: segments)
            return HTMLExportGenerator().buildHTML(from: ExportDocument.from(
                transcription: transcription, result: nil, settings: .default, fileName: nil))
        }
        XCTAssertTrue(try html(segments, "ar").contains("lang=\"ar\" dir=\"rtl\""))
        XCTAssertTrue(try html([TranscriptionSegment(startTime: 0, endTime: 2, text: "hola")], "es").contains("dir=\"ltr\""))
    }

    func testEveryScriptOfTheListHasLetters() {
        for script in Set(SpokenLanguages.all.map(\.script)) {
            XCTAssertTrue(script.isKnown, script.code)
        }
    }

    // MARK: - «Más idiomas»

    func testRepeatedTokensAreOneCharacterAndTheBlankSeparates() throws {
        let characters: [String?] = [nil, "a", "b", " ", "я"]
        // a a _ a b ␣ я (or b, without Cyrillic)
        let logits = try matrix([[0, 9, 0, 0, 0], [0, 9, 0, 0, 0], [9, 0, 0, 0, 0], [0, 9, 0, 0, 0],
                                 [0, 0, 9, 0, 0], [0, 0, 0, 9, 0], [0, 0, 7, 0, 9]])
        let free = OmnilingualModel.decode(logits, frames: 7, penalties: nil, characters: characters)
        XCTAssertEqual(free.map(\.character), ["a", "a", "b", " ", "я"])
        XCTAssertEqual(free[0].start, 0)
        XCTAssertEqual(free[0].end, 0.04, accuracy: 0.0001)
        let latin = OmnilingualModel.decode(logits, frames: 7, penalties: [0, 0, 0, 0, -.infinity], characters: characters)
        XCTAssertEqual(latin.map(\.character).last, "b")
        XCTAssertEqual(OmnilingualModel.decode(logits, frames: 1, penalties: nil, characters: characters).count, 1)
        XCTAssertGreaterThan(try XCTUnwrap(free.first?.probability), 0.99)
    }

    func testCharactersBecomeWordsWithTimes() {
        let words = OmnilingualEngine.words(from: heard("hola  qué tal"))
        XCTAssertEqual(words.map(\.text), ["hola", "qué", "tal"])
        XCTAssertEqual(words[1].start, 0.6, accuracy: 0.001)
        XCTAssertEqual(OmnilingualEngine.words(from: heard("今天 好。")).map(\.text), ["今", "天", "好。"])
        XCTAssertTrue(OmnilingualEngine.words(from: heard(" ")).isEmpty)
    }

    func testNoWindowIsLongerThanTheModelHears() {
        let samples = (0..<(16_000 * 47)).map { Float(sin(Double($0) / 40)) }
        let windows = OmnilingualEngine.windows(samples)
        XCTAssertTrue(windows.allSatisfy { $0.count <= 160_000 && !$0.isEmpty })
        XCTAssertEqual(windows.reduce(0) { $0 + $1.count }, samples.count)
        XCTAssertTrue(OmnilingualEngine.windows([Float](repeating: 0, count: 160_000)).isEmpty)
    }

    func testAPauseStartsAnotherSegmentWhenThereAreNoFullStops() {
        let words: [WordSentenceGrouping.TimedWord] = [
            .init(start: 0, end: 0.4, text: "hola"), .init(start: 0.5, end: 0.9, text: "ana"), .init(start: 1.7, end: 2, text: "adiós")]
        let pause = OmnilingualEngine.sentencePause
        XCTAssertEqual(TranscriptAssembler.segments(from: words, language: "ast", style: .clean, pause: pause).map(\.text), ["hola ana", "adiós"])
        XCTAssertEqual(TranscriptAssembler.segments(from: words, language: "es", style: .clean).count, 1)
    }

    // MARK: - Which model

    private func context(_ language: String, translate: Bool = false, simple: Bool = false) -> ModelResolverContext {
        var context = ModelResolverContext(
            installed: Set(ModelCatalog.all.map(\.id)), osMajor: 27, language: language, translateToEnglish: translate)
        context.isSimple = simple
        return context
    }

    func testOnlyMoreLanguagesHearsWhatWhisperDoesNotKnow() {
        for simple in [true, false] {
            let used = ModelResolver.resolve(task: .files, assignment: .model(ModelResolver.fastPlus), in: context("ilo", simple: simple))
            XCTAssertEqual(used.model?.id, OmnilingualEngine.modelId)
            XCTAssertEqual(used.notice, .incompatible(requested: ModelResolver.fastPlus, used: OmnilingualEngine.modelId, reason: .language))
            XCTAssertEqual(
                ModelResolver.resolve(task: .dictation, assignment: .automatic, in: context("ilo", simple: simple)).model?.id,
                OmnilingualEngine.modelId)
        }
        var missing = context("ilo")
        missing.installed.remove(OmnilingualEngine.modelId)
        let resolution = ModelResolver.resolve(task: .files, assignment: .automatic, in: missing)
        XCTAssertNil(resolution.model)
        XCTAssertEqual(resolution.needsDownload?.id, OmnilingualEngine.modelId)
    }

    func testTheMeasuresDecideWhenBothHearIt() {
        for (code, model) in [("hi", OmnilingualEngine.modelId), ("ka", OmnilingualEngine.modelId), ("ja", SimpleModels.fallbackId),
                              ("ca", SimpleModels.fallbackId), ("eu", SimpleModels.fallbackId), ("en", SimpleModels.fallbackId)] {
            XCTAssertEqual(
                ModelResolver.resolve(task: .files, assignment: .automatic, in: context(code, simple: true)).model?.id, model, code)
        }
        // Without it, Universal is better than nothing.
        var missing = context("hi", simple: true)
        missing.installed.remove(OmnilingualEngine.modelId)
        XCTAssertEqual(
            ModelResolver.resolve(task: .files, assignment: .model(ModelResolver.fastPlus), in: missing).model?.engine, .whisper)
        XCTAssertGreaterThan(SpokenLanguages.all.filter(\.isMeasured).count, 100)
    }

    func testTheCommonLanguagesStayWhereTheyWere() {
        for code in ["es", "en", "fr", "de", "it", "pt"] {
            XCTAssertEqual(ModelResolver.resolve(task: .files, assignment: .automatic, in: context(code)).model?.id, ModelResolver.fast)
        }
        for code in ["ja", "zh"] {
            XCTAssertEqual(ModelResolver.resolve(task: .files, assignment: .automatic, in: context(code)).model?.id, ModelResolver.turbo)
        }
    }

    func testTheEnglishTranslationIsOnlyForTheLanguagesOfWhisper() {
        XCTAssertEqual(
            ModelResolver.resolve(task: .files, assignment: .automatic, in: context("hi", translate: true)).model?.engine, .whisper)
        XCTAssertTrue(ModelSelection.context(language: "hi", translate: true).translateToEnglish)
        XCTAssertFalse(ModelSelection.context(language: "ilo", translate: true).translateToEnglish)
        XCTAssertTrue(ModelSelection.context(language: "auto", translate: true).translateToEnglish)
    }

    // MARK: - Detector

    func testAnotherModelNeedsAClearAnswer() {
        let fast = ModelCatalog.languagesParakeetV3
        func heard(_ probabilities: [String: Float], pieces: Int = 12) -> HeardLanguages { .init(probabilities: probabilities, pieces: pieces) }
        XCTAssertTrue(heard(["hi": 0.8, "ur": 0.15, "en": 0.05]).seemsOutside(fast))
        XCTAssertTrue(heard(["hi": 0.6, "ur": 0.4]).seemsOutside(fast))
        // Galician and Spanish sound alike: the chosen model stays.
        XCTAssertFalse(heard(["gl": 0.58, "es": 0.33, "ca": 0.09]).seemsOutside(fast))
        XCTAssertFalse(heard(["es": 0.9]).seemsOutside(fast))
        XCTAssertFalse(heard(["hi": 0.4, "ur": 0.4]).seemsOutside(fast))
        XCTAssertEqual(heard(["hi": 0.85]).certain, "hi")
        XCTAssertNil(heard(["gl": 0.69, "es": 0.21]).certain)
        // A short audio sounds like anything.
        XCTAssertNil(heard(["ca": 0.9], pieces: 1).certain)
    }

    func testTheLettersNeedNoExactLanguage() {
        XCTAssertEqual(HeardLanguages(probabilities: ["gl": 0.5, "es": 0.4], pieces: 5).sameLetters, "gl")
        XCTAssertNil(HeardLanguages(probabilities: ["hi": 0.53, "ur": 0.44], pieces: 5).sameLetters)
    }

    func testOnlyTheWindowsWithAVoiceCount() throws {
        func window(_ language: String, _ probability: Float) -> [Float] {
            SpokenLanguageListener.labels.map { $0 == language ? probability : 0 }
        }
        let heard = try XCTUnwrap(HeardLanguages(windows: [window("es", 0.9), window("la", 0.2), window("es", 0.7), window("es", 0.95)]))
        XCTAssertEqual(heard.certain, "es")
        XCTAssertEqual(heard.pieces, 3)
        XCTAssertEqual(heard.probabilities["es"] ?? 0, 0.85, accuracy: 0.001)
        XCTAssertNil(HeardLanguages(windows: [window("la", 0.2)]))
        XCTAssertNil(HeardLanguages(windows: []))
    }

    func testReadsPiecesOfTheWholeFile() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: file) }
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100 * 10))
        buffer.frameLength = buffer.frameCapacity
        for frame in (44_100 * 8)..<(44_100 * 10) { buffer.floatChannelData?[0][frame] = 0.5; buffer.floatChannelData?[1][frame] = 0.5 }
        try AVAudioFile(forWriting: file, settings: format.settings).write(from: buffer)
        let pieces = try AudioLoader.excerpts(from: file, seconds: 2, count: 3)
        XCTAssertEqual(pieces.count, 3)
        XCTAssertTrue(pieces.allSatisfy { abs($0.count - 32_000) < 400 })
        XCTAssertEqual(SpokenLanguageDetector.loudest(pieces, count: 2).count, 1)
        XCTAssertEqual(try AudioLoader.excerpts(from: file, seconds: 60, count: 3).count, 1)
    }

    // MARK: - Helpers

    private func heard(_ text: String) -> [OmnilingualModel.Heard] {
        text.enumerated().map { .init(character: String($1), start: Double($0) * 0.1, end: Double($0) * 0.1 + 0.1, probability: 0.9) }
    }

    private func matrix(_ rows: [[Float]]) throws -> MLMultiArray {
        let array = try MLMultiArray(shape: [1, NSNumber(value: rows.count), NSNumber(value: rows[0].count)], dataType: .float32)
        for (index, value) in rows.joined().enumerated() { array[index] = NSNumber(value: value) }
        return array
    }
}

/// `TX_FLEURS=<folder>` with a WAV and a JSON per language (Tools/eval/languages), `TX_MODEL` and `TX_OUTPUT`.
final class LanguageBenchTests: XCTestCase {
    private struct Sentences: Decodable {
        struct Clip: Decodable {
            let start: TimeInterval
            let seconds: TimeInterval
        }

        let language: String
        let clips: [Clip]
    }

    func testTranscribesEveryLanguage() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let folder = environment["TX_FLEURS"], let output = environment["TX_OUTPUT"], let modelId = environment["TX_MODEL"] else {
            throw XCTSkip("needs TX_FLEURS, TX_MODEL and TX_OUTPUT")
        }
        let model = try XCTUnwrap(ModelCatalog.descriptor(id: modelId))
        let only = environment["TX_LANGUAGES"].map { Set($0.components(separatedBy: ",")) }
        var texts: [String: [String]] = [:]
        let files = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: folder), includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }.sorted { $0.path < $1.path }
        for file in files {
            let sentences = try JSONDecoder().decode(Sentences.self, from: Data(contentsOf: file))
            guard model.languages.contains(sentences.language), only?.contains(sentences.language) ?? true else { continue }
            var settings = TranscriptionSettings.default
            settings.language = sentences.language
            settings.enableDiarization = false
            settings.transcriptStyle = .literal
            let result = try await TranscriptionService.shared.transcribe(
                file: file.deletingPathExtension().appendingPathExtension("wav"), modelId: modelId, settings: settings, onProgress: { _ in })
            let words = result.segments.flatMap { $0.words ?? [] }
            texts[sentences.language] = sentences.clips.map { clip in
                words.filter { (clip.start - 0.7..<clip.start + clip.seconds + 0.7).contains(($0.start + $0.end) / 2) }.map(\.text).joined()
            }
            try JSONEncoder().encode(texts).write(to: URL(fileURLWithPath: output))
        }
        XCTAssertFalse(texts.isEmpty)
    }

    /// The whole files, as a job hears them. It downloads the model if it is missing.
    func testDetectsEveryLanguage() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let folder = environment["TX_DETECT"], let output = environment["TX_OUTPUT"] else { throw XCTSkip("needs TX_DETECT and TX_OUTPUT") }
        var rows: [String] = []
        let files = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: folder), includingPropertiesForKeys: nil)
            .filter { ["wav", "m4a", "mp3"].contains($0.pathExtension) }.sorted { $0.path < $1.path }
        for file in files {
            let start = Date()
            let heard = try await SpokenLanguageDetector.shared.languages(in: file)
            let best = heard?.probabilities.sorted { $0.value > $1.value }.prefix(3).map { "\($0.key) \(Int($0.value * 100))" } ?? []
            let leaves = heard?.seemsOutside(ModelCatalog.languagesParakeetV3) == true
            // What a job does before it changes the model, if there is a Whisper.
            var whisper = ""
            if leaves, let modelId = environment["TX_MODEL"] {
                whisper = try await WhisperEngine.shared.detectLanguage(file: file, modelId: modelId) ?? "-"
            }
            rows.append("\(whisper)\t\(file.deletingPathExtension().lastPathComponent)\t\(heard?.certain ?? "-")\t\(leaves)\t\(Int(Date().timeIntervalSince(start) * 1000)) ms\t\(best)")
        }
        try rows.joined(separator: "\n").write(toFile: output, atomically: true, encoding: .utf8)
    }
}
