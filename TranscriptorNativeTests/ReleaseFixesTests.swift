import PDFKit
import XCTest
@testable import TranscriptorNative

/// What the review of version 5.0.0 found.
@MainActor
final class ReleaseFixesTests: XCTestCase {
    private var folder: URL!
    private let emoji = try! NSRegularExpression(pattern: "[\\p{Emoji_Presentation}\\x{FE0F}]")

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        UserDefaults.standard.removeVolatileDomain(forName: UserDefaults.argumentDomain)
        try FileManager.default.removeItem(at: folder)
    }

    /// The preferences of the user are never written.
    private func use(_ preferences: [String: Any]) {
        UserDefaults.standard.setVolatileDomain(preferences, forName: UserDefaults.argumentDomain)
    }

    private func hasEmoji(_ text: String) -> Bool {
        emoji.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    private func document(minutes: Int = 1) -> Transcription {
        var document = HistoryPerformanceTests.document(minutes: minutes, index: 3)
        document.modelId = ModelResolver.fastPlus
        return document
    }

    // MARK: Exports

    func testThePDFHasEveryPageOnWhite() async throws {
        let long = document(minutes: 75)
        let data = try await ExportEngine.data(for: long, kind: .pdf, options: ExportKindOptions())
        let pdf = try XCTUnwrap(PDFDocument(data: data))
        XCTAssertGreaterThan(pdf.pageCount, 10)
        func words(_ text: String) -> Int { text.split(whereSeparator: \.isWhitespace).count }
        let text = try XCTUnwrap(pdf.string)
        XCTAssertGreaterThanOrEqual(words(text), words((long.segments ?? []).map(\.text).joined(separator: " ")))
        XCTAssertTrue(try XCTUnwrap(pdf.page(at: pdf.pageCount - 1)?.string).contains("\(pdf.pageCount) / \(pdf.pageCount)"))

        let page = try XCTUnwrap(pdf.page(at: 0))
        let picture = NSBitmapImageRep(data: try XCTUnwrap(page.thumbnail(of: NSSize(width: 200, height: 283), for: .mediaBox).tiffRepresentation))
        XCTAssertGreaterThan(try XCTUnwrap(picture?.colorAt(x: 3, y: 3)?.usingColorSpace(.deviceRGB)).brightnessComponent, 0.98)
    }

    func testASpeakerIsNotAloneAtTheEndOfAPage() throws {
        let segments = (0..<240).map {
            TranscriptionSegment(startTime: Double($0) * 5, endTime: Double($0) * 5 + 4, text: "Frase número \($0).", speaker: $0 % 2)
        }
        let turns = Transcription(title: "Turnos", text: "", segments: segments)
        let source = ExportDocument.from(transcription: turns, result: nil, settings: .default, fileName: nil)
        let pdf = try XCTUnwrap(PDFDocument(data: PDFExportGenerator().generate(from: source)))
        XCTAssertGreaterThan(pdf.pageCount, 3)
        for index in 0..<pdf.pageCount {
            let lines = (pdf.page(at: index)?.string ?? "").split(separator: "\n").map(String.init).filter { !$0.contains(" / ") && $0 != "Turnos" }
            XCTAssertTrue(try XCTUnwrap(lines.last).contains("Frase"), "page \(index + 1) ends with «\(lines.last ?? "")»")
        }
    }

    func testExportsAreInBothLanguagesAndWithoutEmoji() async throws {
        for (language, words) in [("es", ["Fecha:", "Duración:", "Idioma:", "Modelo: Rápido"]), ("en", ["Date:", "Duration:", "Language:", "Model: Fast"])] {
            use(["app_ui_language": language])
            for kind in ExportKind.allCases where kind != .project {
                let url = try await ExportEngine.write(document(), kind: kind, options: ExportKindOptions(), folder: folder, baseName: "\(language)-\(kind.rawValue)")
                let text: String
                switch kind {
                case .pdf: text = try XCTUnwrap(PDFDocument(url: url)?.string)
                case .docx: text = try await ProcessRunner.run(URL(fileURLWithPath: "/usr/bin/unzip"), ["-p", url.path, "word/document.xml"]).text
                default: text = try String(contentsOf: url, encoding: .utf8)
                }
                XCTAssertFalse(hasEmoji(text), "\(kind)")
                if kind == .csv { XCTAssertTrue(text.contains(language == "es" ? "Inicio,Fin,Duración" : "Start,End,Duration")) }
                guard [.pdf, .docx, .html].contains(kind) else { continue }
                for word in words { XCTAssertTrue(text.contains(word), "\(kind) has no «\(word)»") }
            }
        }
    }

    func testTheModelIsTheOneOfTheDocument() throws {
        var old = document()
        old.modelId = nil
        let source = ExportDocument.from(transcription: old, result: nil, settings: .default, fileName: nil)
        XCTAssertNil(source.modelId)
        XCTAssertFalse(source.details.contains { $0.contains("auto") })
    }

    // MARK: Projects

    func testAProjectKeepsItsAudio() async throws {
        let audio = folder.appendingPathComponent("reunión.aiff")
        try Data("audio".utf8).write(to: audio)
        var original = document()
        original.sourceURL = audio
        original.recordingURL = URL(fileURLWithPath: "/private/recording.wav")
        let package = folder.appendingPathComponent("a.transcriptor")
        try await ProjectPackage.save(transcription: original, to: package)
        try FileManager.default.removeItem(at: audio)

        let opened = try await ProjectPackage.open(from: package)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(opened.media)), Data("audio".utf8))
        XCTAssertEqual(opened.media?.pathExtension, "aiff")
        XCTAssertNil(opened.transcription.recordingURL)
        opened.discard()
        XCTAssertFalse(FileManager.default.fileExists(atPath: try XCTUnwrap(opened.media).path))
    }

    func testAnExistingDocumentIsOnlyReplacedWhenTheUserSaysSo() async throws {
        let storage = TranscriptionStorage.shared
        let audio = folder.appendingPathComponent("a.caf")
        try Data("audio".utf8).write(to: audio)
        var original = document()
        original.sourceURL = audio
        let package = folder.appendingPathComponent("a.transcriptor")
        try await ProjectPackage.save(transcription: original, to: package)
        var newer = original
        newer.title = "Con cambios"
        let opened = try await ProjectPackage.open(from: package)
        defer { opened.discard() }

        for (choice, title, copies) in [(ProjectAlerts.Choice.cancel, "Con cambios", 0), (.keepBoth, "Con cambios", 1), (.replace, original.title, 0)] {
            storage.saveTranscription(newer)
            let result = WorkspaceState.shared.addProject(opened) { _ in choice }
            XCTAssertEqual(storage.find(id: original.id)?.title, title)
            XCTAssertEqual(result == nil, choice == .cancel)
            if let result {
                XCTAssertEqual(result.id != original.id, copies == 1)
                XCTAssertEqual(try Data(contentsOf: XCTUnwrap(result.sourceURL)), Data("audio".utf8))
                storage.deleteForever(id: result.id)
                XCTAssertFalse(FileManager.default.fileExists(atPath: try XCTUnwrap(result.sourceURL).path))
            }
        }
        storage.deleteForever(id: original.id)
    }

    // MARK: History

    func testDeletingForeverTakesTheAudioOfAnyFormat() throws {
        let storage = TranscriptionStorage.shared
        for format in ["aiff", "caf", "m4v", "opus", "wma", "mp3"] {
            let source = folder.appendingPathComponent("a.\(format)")
            try Data("x".utf8).write(to: source)
            var document = self.document()
            document.sourceURL = storage.persistAudioFile(from: source, for: document.id)
            storage.saveTranscription(document)
            storage.deleteForever(id: document.id)
            XCTAssertFalse(FileManager.default.fileExists(atPath: try XCTUnwrap(document.sourceURL).path), format)
        }
    }

    func testSearchFindsUnfinishedWords() throws {
        let database = TranscriptionDatabase(storageDirectory: folder)
        let one = Transcription(title: "Reunión de datos", text: "Cómo va la migración de los permisos.")
        database.upsert(one)
        for query in ["migr", "migracion de los per", "reuni", "PERMISOS"] {
            XCTAssertEqual(database.search(matching: query).map(\.item.id), [one.id], query)
        }
        XCTAssertTrue(database.search(matching: "permisox").isEmpty)
    }

    // MARK: Links

    func testChoosesTheSubtitlesOfTheVideo() throws {
        func video(_ language: String?, written: [String], automatic: [String]) throws -> VideoInfo {
            func tracks(_ names: [String]) -> [String: Any] { Dictionary(uniqueKeysWithValues: names.map { ($0, [["ext": $0 == "live_chat" ? "json" : "json3"]]) }) }
            var info: [String: Any] = ["title": "x", "subtitles": tracks(written), "automatic_captions": tracks(automatic)]
            info["language"] = language
            return try JSONDecoder().decode(VideoInfo.self, from: JSONSerialization.data(withJSONObject: info))
        }
        func name(_ video: VideoInfo, _ language: String) -> String? {
            SubtitleTrack.best(in: video, for: language).map { ($0.isAutomatic ? "auto " : "") + $0.name }
        }
        let both = try video("en", written: ["de", "en", "es-419"], automatic: ["en", "en-orig", "es", "fr"])
        XCTAssertEqual(name(both, "auto"), "en")
        XCTAssertEqual(name(both, "es"), "es-419")
        XCTAssertEqual(name(both, "fr"), "en", "the machine translation is not used")
        let spoken = try video("es-ES", written: ["live_chat"], automatic: ["en", "es", "es-orig"])
        XCTAssertEqual(name(spoken, "auto"), "auto es-orig")
        XCTAssertEqual(name(spoken, "en"), "auto es-orig")
        XCTAssertEqual(name(try video(nil, written: [], automatic: ["it", "pt-orig"]), "auto"), "auto pt-orig")
        XCTAssertEqual(name(try video(nil, written: ["de", "en"], automatic: ["de", "en"]), "auto"), "en")
        XCTAssertNil(name(try video("en", written: [], automatic: []), "auto"))
    }

    /// `TX_SUBTITLES=<address>`: the real thing.
    func testFetchesTheSubtitlesOfALink() async throws {
        guard let link = ProcessInfo.processInfo.environment["TX_SUBTITLES"] else { throw XCTSkip("needs TX_SUBTITLES") }
        let subtitles = await URLTranscriptionService.shared.subtitles(of: link, language: "auto")
        XCTAssertNil(URLTranscriptionService.shared.error)
        XCTAssertFalse(try XCTUnwrap(subtitles).segments.isEmpty)
        XCTAssertNotNil(subtitles?.title)
    }

    // MARK: Documents and AI

    func testTranslationNeverAimsAtTheLanguageOfTheDocument() {
        for (app, targets) in [("es", ["es": "en", "en": "es", "fr": "es"]), ("en", ["es": "en", "en": "es", "fr": "en"])] {
            use(["app_ui_language": app])
            for (document, target) in targets { XCTAssertEqual(TranslationTab.target(for: document), target, "\(app): \(document)") }
        }
    }

    func testTextsOfTheAIHaveNoEmoji() async throws {
        struct Client: LocalLLMClient {
            let kind = AIProviderKind.ollama, displayName = "x", answer: String
            func isAvailable() async -> Bool { true }
            func chat(system: String, user: String, temperature: Double) async throws -> String { answer }
        }
        func generate(_ answer: String) async throws -> String {
            try await AISummaryService.shared.generate(.longSummary, transcript: "x", language: "es", using: Client(answer: answer))
        }
        let clean = try await generate("🎯 Objetivo\n- Cerrar ✅ la fecha\n- 3 tareas #1 ❤️")
        XCTAssertEqual(clean, "Objetivo\n- Cerrar la fecha\n- 3 tareas #1")
        let untouched = try await generate("  - Punto 1 · 50 % ™\n\n- Dos")
        XCTAssertEqual(untouched, "  - Punto 1 · 50 % ™\n\n- Dos")
    }

    func testAWaitingJobSaysTheNameOfItsModel() {
        var settings = TranscriptionSettings.default
        settings.selectedModelId = "medium"
        var job = TranscriptionJob(fileURL: URL(fileURLWithPath: "/tmp/a.m4a"), fileName: "a.m4a", settings: settings)
        job.status = .waitingModel
        XCTAssertFalse(JobPresentation(job).phaseText.contains("medium"))
        job.linkTitle = "Me at the zoo"
        XCTAssertEqual(job.displayTitle, "Me at the zoo")
    }

    // MARK: Language

    /// Only in memory: macOS loses now and then what is written in a store that has just been made.
    private final class MemoryDefaults: UserDefaults {
        private(set) var values: [String: Any] = [:]
        override func set(_ value: Any?, forKey key: String) { values[key] = value }
        override func object(forKey key: String) -> Any? { values[key] }
        override func string(forKey key: String) -> String? { values[key] as? String }
    }

    func testEnglishUntilTheUserChooses() {
        let defaults = MemoryDefaults()
        let manager = LocalizationManager(defaults: defaults)
        XCTAssertEqual(manager.appLanguage, .en)
        XCTAssertNil(defaults.string(forKey: "app_ui_language"), "nobody has chosen yet")
        for language in [AppLanguage.en, .es] {
            manager.setLanguage(language)
            XCTAssertEqual(defaults.string(forKey: "app_ui_language"), language.rawValue)
            XCTAssertEqual(LocalizationManager(defaults: defaults).appLanguage, language)
            XCTAssertEqual(defaults.values["AppleLanguages"] as? [String], [language.rawValue])
        }
    }

    func testTheFirstUseTellsTheTruth() async {
        for model in SimpleModels.ids {
            XCTAssertGreaterThan(ModelStorageService.shared.downloadBytes(of: model), 100_000_000, model)
        }
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "SUEnableAutomaticChecks") as? Bool, true, "it does not ask the second time")
        XCTAssertEqual(SimpleModels.id(for: "auto", chosen: .automatic), SimpleModels.ids[0], "tx before the assistant ends")
        XCTAssertEqual(SimpleModels.id(for: "auto", chosen: .model(CohereEngine.nanoId)), CohereEngine.nanoId)
        XCTAssertEqual(SimpleModels.id(for: "large-v3", chosen: .automatic), "large-v3")
        let wait = await CLIServer.wait(for: "large-v2")
        XCTAssertNotNil(wait.failure, "nobody is downloading it: tx does not wait forever")
    }

    func testPermissionsAreInBothLanguages() throws {
        for key in ["NSMicrophoneUsageDescription", "NSAudioCaptureUsageDescription", "NSCalendarsUsageDescription", "NSCalendarsFullAccessUsageDescription"] {
            let texts = try ["en", "es"].map { language in
                let bundle = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:)))
                return bundle.localizedString(forKey: key, value: nil, table: "InfoPlist")
            }
            XCTAssertNotEqual(texts[0], texts[1], key)
            XCTAssertFalse(texts.contains(key))
        }
        XCTAssertEqual(Bundle.main.developmentLocalization, "en")
    }

    func testTheVersionOfMacOSHasNoWords() {
        XCTAssertNotNil(AppLogger.macOSVersion.wholeMatch(of: /[\d.]+ \(\w+\)/), AppLogger.macOSVersion)
    }

    // MARK: Simple mode

    func testNewPeopleStartInTheSimpleMode() {
        for (saved, isFirstTime) in [([:], true), (["transcription_settings": Data()], false), (["app_ui_language": "es"], false)] as [([String: Any], Bool)] {
            XCTAssertEqual(SimpleModels.isFirstTime { saved[$0] }, isFirstTime, "\(saved.keys)")
        }
    }

    func testTheSimpleModeHasThreeModels() {
        use([SimpleModels.key: true, "app_ui_language": "es"])
        XCTAssertEqual(ModelCatalog.eligible(for: .files, showExperimental: true).map(\.displayName), ["Rápido", "Calidad", "Calidad máxima"])
        XCTAssertEqual(ModelCatalog.eligible(for: .dictation, showExperimental: true).count, 3)
        XCTAssertTrue(ModelCatalog.eligible(for: .liveCaptions, showExperimental: false).allSatisfy(\.supportsStreaming))
        XCTAssertEqual(ModelEngineSettings.fastModelId, ModelResolver.fastPlus)
        XCTAssertTrue(SimpleModels.all.allSatisfy { SimpleModels.originalName(of: $0.id) != $0.id && ModelMeasure.all[$0.id] != nil })
        use([SimpleModels.key: false, "app_ui_language": "en"])
        XCTAssertEqual(ModelCatalog.eligible(for: .files, showExperimental: true).prefix(3).map(\.displayName), ["Fast", "Quality", "Best quality"])
        XCTAssertGreaterThan(ModelCatalog.eligible(for: .files, showExperimental: true).count, 10)
    }

    func testTheSimpleModeUsesUniversalForOtherLanguages() {
        var context = ModelResolverContext(installed: Set(ModelCatalog.all.map(\.id)), osMajor: 27, language: "ru")
        context.fastModelId = ModelResolver.fastPlus
        context.isSimple = true
        func used(_ id: String) -> String? { ModelResolver.resolve(task: .files, assignment: .model(id), in: context).model?.id }
        XCTAssertEqual(used(CohereEngine.nanoId), SimpleModels.fallbackId)
        XCTAssertEqual(used(ModelResolver.fastPlus), ModelResolver.fastPlus)
        context.language = "ja"
        XCTAssertEqual(used(ModelResolver.fastPlus), SimpleModels.fallbackId)
        context.language = "es"
        XCTAssertEqual(SimpleModels.ids.map(used), SimpleModels.ids)
        context.translateToEnglish = true
        XCTAssertEqual(used(CohereEngine.fullId), SimpleModels.fallbackId)
    }

    func testNamesOfModelsAreNotRepeated() {
        for language in ["es", "en"] {
            use(["app_ui_language": language])
            let names = ModelCatalog.all.map(\.displayName)
            XCTAssertEqual(Set(names).count, names.count, language)
        }
    }
}
