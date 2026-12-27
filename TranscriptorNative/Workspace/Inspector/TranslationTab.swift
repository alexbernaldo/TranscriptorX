import SwiftUI
import Translation

/// Traducción (spec 6.19). Engines: Apple Translation (macOS 15+, pairs macOS supports),
/// whisper --translate (English only, a new job from the original audio), local LLM (any language).
/// Result: read-only text per language, stored with the document (existing format).
struct TranslationTab: View {
    @ObservedObject var editor: DocumentEditor
    @ObservedObject private var controller = TranslationController.shared
    @ObservedObject private var ai = AIController.shared
    @State private var source = ""
    @State private var engine: TranslationController.Engine = TranslationController.Engine.defaultEngine
    @State private var target = "en"
    @State private var showsMore = false
    @State private var appleStatus: [String: TranslationController.PairStatus] = [:]

    private var id: UUID { editor.id }
    private var segments: [TranscriptionSegment] { (editor.document.segments ?? []).filter { !$0.isDeleted } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: TX.Space.s16) {
                row(TXL.t("translation.to", "Traducir a")) {
                    Picker("", selection: $target) {
                        ForEach(targets, id: \.self) { code in
                            let unsupported = engine == .apple && appleStatus[code] == .unsupported
                            Text(unsupported ? TXL.f("translation.unsupportedPair", "%@ · No disponible con Apple Translation", TXFormat.languageName(code)) : TXFormat.languageName(code))
                                .tag(code)
                                .disabled(unsupported)
                        }
                    }
                    .labelsHidden()
                    .disabled(engine == .whisper)
                }
                actionArea
                engineNote
                ProcessingLine(work: .translation, place: engine == .llm ? ai.place : .thisMac)
                TXFoldButton(title: TXL.t("common.moreOptions", "Más opciones"), detail: engine.title, isOpen: $showsMore)
                    .font(TX.Typography.secondary)
                    .foregroundStyle(TX.Colors.textSecondary)
                if showsMore {
                    row(TXL.t("translation.source", "Origen")) {
                        SpokenLanguagePicker(
                            selection: $source, extras: [],
                            title: source == editor.document.language
                                ? TXL.f("translation.detected", "%@ (detectado)", TXFormat.languageName(source)) : nil)
                    }
                    row(TXL.t("translation.engine", "Motor")) {
                        Picker("", selection: $engine) {
                            ForEach(TranslationController.Engine.allCases) { e in
                                Text(e.title).tag(e).disabled(!e.isSupportedOnThisMac)
                            }
                        }
                        .labelsHidden()
                    }
                }
                let langs = editor.document.translationLanguages
                if !langs.isEmpty {
                    TXSeparator()
                    Text(TXL.f("translation.available", "Traducciones guardadas: %@", langs.map { TXFormat.languageName($0) }.joined(separator: ", ")))
                        .font(TX.Typography.secondary)
                        .foregroundStyle(TX.Colors.textSecondary)
                    Text(TXL.t("translation.view_hint", "Elige Original, la traducción o Ambos en la cabecera del documento."))
                        .font(TX.Typography.secondary)
                        .foregroundStyle(TX.Colors.textSecondary)
                }
            }
            .padding(TX.Space.s16)
        }
        .onAppear {
            source = editor.document.language == "auto" ? "es" : editor.document.language
            target = Self.target(for: source)
            if !engine.isSupportedOnThisMac { engine = .llm }
            refreshAppleStatus()
        }
        .txOnChange(of: source) { new in
            if engine != .whisper, target == new { target = Self.target(for: new) }
            refreshAppleStatus()
        }
        .txOnChange(of: engine) { e in
            if e == .whisper { target = "en" }
            refreshAppleStatus()
        }
    }

    /// The language of the app, or the other one when the document is already in it.
    static func target(for source: String) -> String {
        guard source.hasPrefix(TXL.languageCode) else { return TXL.languageCode }
        return TXL.isSpanish ? "en" : "es"
    }

    private var targets: [String] {
        switch engine {
        case .whisper: return ["en"]
        default: return SpokenLanguages.common.filter { $0 != source }
        }
    }

    @ViewBuilder private var engineNote: some View {
        switch engine {
        case .apple:
            if TranslationController.Engine.apple.isSupportedOnThisMac {
                note(TXL.t("translation.apple.note", "macOS puede pedirte que descargues el idioma"))
            } else {
                note(TXL.t("translation.apple.unsupported", "Necesita macOS 15 o posterior"))
            }
        case .whisper:
            if editor.document.sourceURL == nil || !(editor.document.sourceURL?.isFileURL ?? false) {
                note(TXL.t("translation.whisper.noAudio", "Necesita el audio original, y este documento no lo tiene"))
            } else {
                note(TXL.t("translation.whisper.note", "Solo traduce al inglés. Crea un trabajo nuevo desde el audio con un modelo multilingüe."))
            }
        case .llm:
            switch ai.availability {
            case .unavailable(let reason): note(reason, warning: true)
            default:
                note(TXL.f("translation.llm.note", "Usa %@ (Ajustes › IA). La calidad depende del modelo.", ai.providerName))
                if ai.doesNotKnow(source) || ai.doesNotKnow(target) {
                    note(TXL.f("translation.llm.unknown", "%@ no conoce uno de los dos idiomas.", ai.providerName), warning: true)
                }
                CloudPermissionNotice()
            }
        }
    }

    @ViewBuilder private var actionArea: some View {
        if let progress = controller.progress[id] {
            VStack(alignment: .leading, spacing: TX.Space.s8) {
                Text(progress.total > 0
                     ? TXL.f("translation.progress", "Traduciendo · %d de %d segmentos", progress.done, progress.total)
                     : TXL.t("translation.progress.indeterminate", "Traduciendo…"))
                    .font(TX.Typography.secondary.digits)
                    .foregroundStyle(TX.Colors.textSecondary)
                TXProgressLine(kind: progress.total > 0 ? .determinate(Double(progress.done) / Double(progress.total)) : .indeterminate)
                Button(TXL.t("ai.stop", "Detener")) { controller.cancel(id) }
                    .buttonStyle(TXBorderlessButtonStyle())
            }
        } else {
            if let error = controller.errors[id] {
                HStack(alignment: .firstTextBaseline, spacing: TX.Space.s8) {
                    Image(systemName: "exclamationmark.circle.fill").foregroundStyle(TX.Colors.error).accessibilityHidden(true)
                    Text(error).font(TX.Typography.secondary).foregroundStyle(TX.Colors.textPrimary).fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack {
                Spacer()
                Button(engine == .whisper ? TXL.t("translation.whisper.button", "Transcribir de nuevo en inglés") : TXL.t("translation.button", "Traducir")) {
                    start()
                }
                .buttonStyle(TXPrimaryButtonStyle())
                .disabled(!canStart)
            }
        }
    }

    private var canStart: Bool {
        guard !editor.document.text.isEmpty else { return false }
        switch engine {
        case .apple: return TranslationController.Engine.apple.isSupportedOnThisMac && appleStatus[target] != .unsupported
        case .whisper: return editor.document.sourceURL?.isFileURL == true && FileManager.default.fileExists(atPath: editor.document.sourceURL!.path)
        case .llm: return ai.isReady
        }
    }

    private func start() {
        switch engine {
        case .whisper:
            controller.startWhisper(editor: editor)
        case .llm:
            controller.startLLM(editor: editor, segments: segments, target: target)
        case .apple:
            controller.requestApple(editor: editor, segments: segments, source: source, target: target)
        }
    }

    private func refreshAppleStatus() {
        guard engine == .apple else { return }
        Task {
            var status: [String: TranslationController.PairStatus] = [:]
            for code in targets { status[code] = await TranslationController.pairStatus(from: source, to: code) }
            appleStatus = status
            if status[target] == .unsupported, let first = targets.first(where: { status[$0] != .unsupported }) { target = first }
        }
    }

    private func row<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: TX.Space.s4) {
            Text(label).font(TX.Typography.meta).foregroundStyle(TX.Colors.textSecondary)
            content()
        }
    }

    private func note(_ text: String, warning: Bool = false) -> some View {
        Text(text)
            .font(TX.Typography.secondary)
            .foregroundStyle(warning ? TX.Colors.warning : TX.Colors.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Runs and tracks translations; one at a time per document.
@MainActor
final class TranslationController: ObservableObject {
    static let shared = TranslationController()

    enum Engine: String, CaseIterable, Identifiable {
        case apple, whisper, llm
        var id: String { rawValue }
        var title: String {
            switch self {
            case .apple: return "Apple Translation"
            case .whisper: return "whisper"
            case .llm: return TXL.t("translation.engine.llm", "IA")
            }
        }
        var isSupportedOnThisMac: Bool {
            if self == .apple { return TranslationService.isSystemTranslationAvailable }
            return true
        }
        static var defaultEngine: Engine { Engine.apple.isSupportedOnThisMac ? .apple : .llm }
    }

    enum PairStatus { case supported, unsupported, unknown }

    struct Progress: Equatable { var done: Int; var total: Int }

    struct AppleRequest: Equatable {
        let id = UUID()
        let documentId: UUID
        let source: String
        let target: String
        let texts: [String]
        let ids: [UUID]
        static func == (a: Self, b: Self) -> Bool { a.id == b.id }
    }

    @Published private(set) var progress: [UUID: Progress] = [:]
    @Published private(set) var errors: [UUID: String] = [:]
    @Published var appleRequest: AppleRequest?
    private var tasks: [UUID: Task<Void, Never>] = [:]
    private weak var appleEditor: DocumentEditor?

    static func pairStatus(from source: String, to target: String) async -> PairStatus {
        if #available(macOS 15.0, *) {
            let status = await LanguageAvailability().status(from: Locale.Language(identifier: source), to: Locale.Language(identifier: target))
            switch status {
            case .installed, .supported: return .supported
            case .unsupported: return .unsupported
            @unknown default: return .unknown
            }
        }
        return .unsupported
    }

    static func parseNumberedLines(_ answer: String, expected: Int) -> [String]? {
        guard expected > 0 else { return [] }
        var parsed: [Int: String] = [:]
        let lines = answer.components(separatedBy: .newlines)
        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") || line.hasPrefix("//") {
                continue
            }
            let digits = line.prefix(while: { $0.isNumber })
            guard !digits.isEmpty, let num = Int(digits) else {
                continue
            }
            let remainder = line.dropFirst(digits.count)
            if remainder.hasPrefix("|") {
                let text = remainder.dropFirst().trimmingCharacters(in: .whitespaces)
                if parsed[num] == nil {
                    parsed[num] = text
                }
            } else if remainder.hasPrefix(".") {
                let text = remainder.dropFirst().trimmingCharacters(in: .whitespaces)
                if parsed[num] == nil {
                    parsed[num] = text
                }
            }
        }
        var result: [String] = []
        result.reserveCapacity(expected)
        for i in 1...expected {
            guard let text = parsed[i] else { return nil }
            result.append(text)
        }
        return result
    }

    func cancel(_ id: UUID) {
        tasks[id]?.cancel()
        tasks[id] = nil
        progress[id] = nil
        if appleRequest?.documentId == id { appleRequest = nil }
    }

    // whisper --translate: a new job from the original audio (cannot apply to an existing document).
    func startWhisper(editor: DocumentEditor) {
        guard let url = editor.document.sourceURL, url.isFileURL else { return }
        var settings = QuickSettingsModel.defaultSettings()
        settings.translate = true
        settings.language = editor.document.language
        if ModelCapabilities.isEnglishOnly(settings.selectedModelId) { settings.selectedModelId = "base" }
        let id = JobManager.shared.enqueue(fileURL: url, fileName: editor.document.title + " (English).\(url.pathExtension)",
                                            settings: settings, source: .file, userInitiated: true)
        WorkspaceState.shared.showToast(ToastItem(icon: .info, text: TXL.t("translation.whisper.queued", "Trabajo añadido a la cola"),
                                                  actionTitle: TXL.t("common.show", "Ver"),
                                                  action: { WorkspaceState.shared.open(job: id) }))
    }

    // Local LLM: chunks of segments, one per line, progress counted in segments.
    func startLLM(editor: DocumentEditor, segments: [TranscriptionSegment], target: String) {
        let id = editor.id
        if segments.isEmpty {
            let texts = [editor.document.text]
            progress[id] = Progress(done: 0, total: 0)
            errors[id] = nil
            let provider = AIController.shared.provider, model = AIController.shared.selectedModel
            tasks[id] = Task { [weak self, weak editor] in
                guard let client = await AISummaryService.shared.client(for: provider, model: model) else {
                    self?.fail(id, TXL.f("ai.failed.unavailable", "%@ no está disponible", AIController.name(provider)))
                    return
                }
                let languageName = Locale(identifier: "en").localizedString(forLanguageCode: target) ?? target
                var output: [String] = []
                var index = 0
                do {
                    while index < texts.count {
                        try Task.checkCancellation()
                        var chunk: [String] = []
                        var size = 0
                        while index < texts.count, size + texts[index].count < 3000 || chunk.isEmpty {
                            chunk.append(texts[index].replacingOccurrences(of: "\n", with: " "))
                            size += texts[index].count
                            index += 1
                        }
                        let answer = try await client.chat(
                            system: "You translate transcripts. Translate each input line to \(languageName). Output exactly one line per input line, same order, no numbering, no notes.",
                            user: chunk.joined(separator: "\n"), temperature: 0)
                        output.append(answer.trimmingCharacters(in: .whitespacesAndNewlines))
                        self?.progress[id]?.done = index
                    }
                    editor?.storeTranslation(output.joined(separator: "\n"), language: target)
                    self?.progress[id] = nil
                    WorkspaceState.shared.showToast(ToastItem(icon: .success, text: TXL.t("translation.ready", "Traducción lista")))
                } catch is CancellationError {
                    self?.progress[id] = nil
                } catch {
                    self?.fail(id, error.localizedDescription)
                }
            }
            return
        }

        let items: [(id: UUID, text: String)] = segments.map { ($0.id, $0.text) }
        progress[id] = Progress(done: 0, total: items.count)
        errors[id] = nil
        let provider = AIController.shared.provider, model = AIController.shared.selectedModel
        tasks[id] = Task { [weak self, weak editor] in
            guard let client = await AISummaryService.shared.client(for: provider, model: model) else {
                self?.fail(id, TXL.f("ai.failed.unavailable", "%@ no está disponible", AIController.name(provider)))
                return
            }
            let languageName = Locale(identifier: "en").localizedString(forLanguageCode: target) ?? target
            var translatedById: [UUID: String] = [:]
            var itemIndex = 0
            do {
                while itemIndex < items.count {
                    try Task.checkCancellation()
                    var chunk: [(id: UUID, text: String)] = []
                    var size = 0
                    while itemIndex < items.count, size + items[itemIndex].text.count < 3000 || chunk.isEmpty {
                        chunk.append(items[itemIndex])
                        size += items[itemIndex].text.count
                        itemIndex += 1
                    }

                    let userPrompt = chunk.enumerated().map { i, item in
                        "\(i + 1)|\(item.text.replacingOccurrences(of: "\n", with: " "))"
                    }.joined(separator: "\n")
                    let systemPrompt = "Translate each numbered line to \(languageName). Output exactly one line per input line as N|translation, same numbers, no notes."

                    let answer = try await client.chat(
                        system: systemPrompt,
                        user: userPrompt,
                        temperature: 0
                    )
                    var parsed = Self.parseNumberedLines(answer, expected: chunk.count)
                    if parsed == nil {
                        try Task.checkCancellation()
                        let retryAnswer = try await client.chat(
                            system: systemPrompt,
                            user: userPrompt,
                            temperature: 0
                        )
                        parsed = Self.parseNumberedLines(retryAnswer, expected: chunk.count)
                    }

                    if let parsed = parsed {
                        for (i, text) in parsed.enumerated() {
                            translatedById[chunk[i].id] = text
                        }
                    } else {
                        for item in chunk {
                            try Task.checkCancellation()
                            do {
                                let single = try await client.chat(
                                    system: "You translate transcripts. Output only the translation, no notes.",
                                    user: "Translate to \(languageName):\n\n\(item.text)",
                                    temperature: 0.0
                                )
                                translatedById[item.id] = single.trimmingCharacters(in: .whitespacesAndNewlines)
                            } catch is CancellationError {
                                throw CancellationError()
                            } catch {
                                AppLogger.shared.log("Failed to translate segment \(item.id): \(error)", level: .warning, category: .general)
                            }
                        }
                    }

                    self?.progress[id]?.done = itemIndex
                }
                editor?.storeSegmentTranslations(translatedById, language: target)
                self?.progress[id] = nil
                WorkspaceState.shared.showToast(ToastItem(icon: .success, text: TXL.t("translation.ready", "Traducción lista")))
            } catch is CancellationError {
                self?.progress[id] = nil
            } catch {
                self?.fail(id, error.localizedDescription)
            }
        }
    }

    // Apple Translation: the session only exists inside `.translationTask`; the driver view runs it.
    func requestApple(editor: DocumentEditor, segments: [TranscriptionSegment], source: String, target: String) {
        let texts: [String]
        let ids: [UUID]
        if segments.isEmpty {
            texts = [editor.document.text]
            ids = []
        } else {
            texts = segments.map(\.text)
            ids = segments.map(\.id)
        }
        appleEditor = editor
        progress[editor.id] = Progress(done: 0, total: segments.isEmpty ? 0 : texts.count)
        errors[editor.id] = nil
        appleRequest = AppleRequest(documentId: editor.id, source: source, target: target, texts: texts, ids: ids)
    }

    func appleProgress(_ id: UUID, done: Int) { progress[id]?.done = done }

    func appleFinished(_ request: AppleRequest, output: [String]) {
        if !request.ids.isEmpty && request.ids.count == output.count {
            var byId: [UUID: String] = [:]
            for (id, text) in zip(request.ids, output) {
                byId[id] = text
            }
            appleEditor?.storeSegmentTranslations(byId, language: request.target)
        } else {
            appleEditor?.storeTranslation(output.joined(separator: "\n"), language: request.target)
        }
        progress[request.documentId] = nil
        appleRequest = nil
        WorkspaceState.shared.showToast(ToastItem(icon: .success, text: TXL.t("translation.ready", "Traducción lista")))
    }

    func appleFailed(_ request: AppleRequest, _ message: String) {
        appleRequest = nil
        fail(request.documentId, message)
    }

    private func fail(_ id: UUID, _ message: String) {
        progress[id] = nil
        errors[id] = message
    }
}

@available(macOS 15.0, *)
struct AppleTranslationDriver: View {
    @ObservedObject var controller: TranslationController

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .translationTask(configuration) { session in
                guard let request = controller.appleRequest else { return }
                var output: [String] = []
                do {
                    for (i, text) in request.texts.enumerated() {
                        if controller.appleRequest != request { return }
                        let response = try await session.translate(text)
                        output.append(response.targetText)
                        controller.appleProgress(request.documentId, done: i + 1)
                    }
                    controller.appleFinished(request, output: output)
                } catch {
                    controller.appleFailed(request, error.localizedDescription)
                }
            }
    }

    private var configuration: TranslationSession.Configuration? {
        guard let r = controller.appleRequest else { return nil }
        return TranslationSession.Configuration(source: Locale.Language(identifier: r.source), target: Locale.Language(identifier: r.target))
    }
}
