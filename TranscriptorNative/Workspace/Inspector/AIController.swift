import SwiftUI

/// Local AI for the open document (spec 6.18): provider and model choice, availability,
/// title/summary/tags and chat. Everything runs on this Mac (Ollama and LM Studio on localhost,
/// Apple Foundation Models on device), except the models of the cloud of Ollama, which need a permission.
/// Results are kept only through the document editor.
@MainActor
final class AIController: ObservableObject {
    static let shared = AIController()

    enum AITask: String { case title, summary, tags, notes }

    /// «Resumir siempre al terminar». Off until the user turns it on.
    nonisolated static let summarisesAlwaysKey = "ai.summary.always"
    static var summarisesAlways: Bool { UserDefaults.standard.bool(forKey: summarisesAlwaysKey) }

    enum Availability: Equatable {
        case checking
        case available
        case unavailable(String)

        var isMissing: Bool {
            if case .unavailable = self { return true }
            return false
        }
    }

    struct ChatMessage: Identifiable, Equatable {
        let id = UUID()
        let fromUser: Bool
        let author: String
        var text: String
        var incomplete = false
    }

    /// The model of Apple when this Mac has it, until the user chooses.
    @AppStorage("ai.provider") var providerRaw: String = (AppleFoundationClient.isReady ? AIProviderKind.appleFoundation : .ollama).rawValue {
        willSet { objectWillChange.send() }
    }
    @AppStorage("ai.model.ollama") var ollamaModel: String = ""
    @AppStorage("ai.model.lmstudio") var lmStudioModel: String = ""

    @Published private(set) var availability: Availability = .checking
    @Published private(set) var models: [AIModel] = []
    @Published private(set) var running: [UUID: AITask] = [:]
    @Published private(set) var titleSuggestion: [UUID: String] = [:]
    @Published private(set) var tagSuggestion: [UUID: [String]] = [:]
    @Published private(set) var failures: [UUID: [AITask: String]] = [:]
    @Published private(set) var chats: [UUID: [ChatMessage]] = [:]
    @Published private(set) var chatRunning: Set<UUID> = []
    @Published private(set) var notesProgress: [UUID: Double] = [:]

    private var tasks: [String: Task<Void, Never>] = [:]

    var provider: AIProviderKind {
        get { AIProviderKind(rawValue: providerRaw) ?? .ollama }
        set { providerRaw = newValue.rawValue; check() }
    }

    var selectedModel: String? {
        switch provider {
        case .ollama: return ollamaModel.isEmpty ? nil : ollamaModel
        case .lmstudio: return lmStudioModel.isEmpty ? nil : lmStudioModel
        case .appleFoundation, .qwen: return nil
        }
    }

    func setModel(_ model: String) {
        switch provider {
        case .ollama: ollamaModel = model
        case .lmstudio: lmStudioModel = model
        case .appleFoundation, .qwen: break
        }
        objectWillChange.send()
    }

    var providerName: String { Self.name(provider) }

    // MARK: Where it works

    var place: ProcessingPlace { models.first { $0.name == selectedModel }?.place ?? .thisMac }

    /// The model works in the cloud and the user has not allowed it yet.
    var needsPermission: Bool { !place.isThisMac && !CloudPermission.isAllowed(selectedModel ?? "") }

    var isReady: Bool { availability == .available && !needsPermission }

    /// The one that the user chose, when it can be used now.
    func readyClient() async -> (any LocalLLMClient)? {
        await AISummaryService.shared.client(for: provider, model: selectedModel)
    }

    /// For a phrase that is being dictated: the one of Apple instead of loading the downloaded one, which takes several gigabytes.
    func dictationClient() async -> (any LocalLLMClient)? {
        guard provider == .qwen else { return await readyClient() }
        return AppleFoundationClient.isReady ? AppleFoundationClient() : nil
    }

    func setCloudAllowed(_ isAllowed: Bool) {
        guard let selectedModel else { return }
        CloudPermission.set(selectedModel, isAllowed: isAllowed)
        objectWillChange.send()
    }

    /// The model of Apple does not know the language of the document.
    func doesNotKnow(_ language: String) -> Bool {
        provider == .appleFoundation && availability == .available && !AppleFoundationClient.knows(language)
    }

    static func name(_ kind: AIProviderKind) -> String {
        switch kind {
        case .ollama: return "Ollama"
        case .lmstudio: return "LM Studio"
        case .appleFoundation: return "Apple Foundation Models"
        case .qwen: return QwenModel.name
        }
    }

    /// The ones that this Mac can use.
    static var choices: [AIProviderKind] {
        [.appleFoundation] + (QwenModel.fitsInThisMac ? [.qwen] : []) + [.ollama, .lmstudio]
    }

    /// In a list, beside the ones that need another app.
    static func choiceName(_ kind: AIProviderKind) -> String {
        kind == .qwen ? TXL.f("ai.qwen.choice", "%@ (en este Mac)", QwenModel.name) : name(kind)
    }

    static var appleModelsSupported: Bool {
        if #available(macOS 26.0, *) { return true }
        return false
    }

    // MARK: Availability («Volver a comprobar»)

    func check() {
        availability = .checking
        let provider = self.provider
        Task {
            if provider == .appleFoundation && !Self.appleModelsSupported {
                availability = .unavailable(TXL.t("ai.unavailable.macos", "Necesita macOS 26 o posterior"))
                models = []
                return
            }
            let list = await AISummaryService.shared.availableModels(for: provider)
            models = list
            // One of the cloud is only used when the user chooses it.
            let first = list.first { $0.place.isThisMac }?.name
            if let current = selectedModel, !list.isEmpty, !list.contains(where: { $0.name == current }) { setModel(first ?? "") }
            if selectedModel == nil, let first { setModel(first) }
            let client = await AISummaryService.shared.client(for: provider, model: selectedModel)
            if client != nil {
                if provider == .lmstudio && list.isEmpty {
                    availability = .unavailable(TXL.t("ai.unavailable.lmstudioNoModel", "LM Studio no tiene ningún modelo cargado"))
                } else {
                    availability = .available
                }
            } else {
                switch provider {
                case .ollama:
                    availability = .unavailable(TXL.t("ai.unavailable.ollama", "Ollama no responde en este Mac. Ábrelo y vuelve a comprobar."))
                case .lmstudio:
                    availability = .unavailable(TXL.t("ai.unavailable.lmstudio", "LM Studio no responde en este Mac. Ábrelo y vuelve a comprobar."))
                case .appleFoundation:
                    availability = .unavailable(TXL.t("ai.unavailable.apple", "Apple Intelligence no está disponible en este Mac"))
                case .qwen:
                    availability = .unavailable(TXL.f("ai.unavailable.qwen", "%@ no está descargado", QwenModel.name))
                }
            }
        }
    }

    // MARK: Tasks

    /// Entry point from the Transcription menu: shows the inspector tab and runs.
    func run(_ task: AITask, editorFromMenu editor: DocumentEditor?) {
        guard let editor else { return }
        WorkspaceState.shared.showInspector(tab: .ai)
        run(task, editor: editor)
    }

    func run(_ task: AITask, editor: DocumentEditor) {
        let id = editor.id, document = editor.document
        // Without permission, the tab explains it.
        guard !document.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !needsPermission else { return }
        cancel(task, document: id)
        running[id] = task
        failures[id]?[task] = nil
        let provider = self.provider, model = selectedModel
        let key = "\(id)-\(task.rawValue)"
        tasks[key] = Task { [weak self, weak editor] in
            defer {
                self?.running[id] = nil
                self?.tasks[key] = nil
            }
            guard let client = await AISummaryService.shared.client(for: provider, model: model) else {
                self?.failures[id, default: [:]][task] = TXL.f("ai.failed.unavailable", "%@ no está disponible", Self.name(provider))
                self?.check()
                return
            }
            do {
                let kind: AISummaryService.Kind = task == .title ? .title : (task == .tags ? .tags : .longSummary)
                let text = try await AISummaryService.shared.generate(kind, transcript: Self.transcript(of: document, for: client), language: document.language, using: client)
                try Task.checkCancellation()
                switch task {
                case .title:
                    let clean = text.trimmingCharacters(in: CharacterSet(charactersIn: "\"«»“” \n"))
                    self?.titleSuggestion[id] = clean
                    editor?.storeAIResult(title: clean)
                case .summary:
                    editor?.storeAIResult(summary: text)
                case .notes:
                    break
                case .tags:
                    self?.tagSuggestion[id] = text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                }
            } catch is CancellationError {
                // Stopped by the user.
            } catch {
                if !Task.isCancelled {
                    self?.failures[id, default: [:]][task] = error.localizedDescription
                }
            }
        }
    }

    /// The summary of a document that has just been transcribed. What goes wrong is only told in its tab, where it can be asked for again.
    func summarise(newDocument document: Transcription) async {
        let id = document.id, provider = self.provider, model = selectedModel
        guard !document.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              provider != .appleFoundation || AppleFoundationClient.knows(document.language) else { return }
        let key = "\(id)-\(AITask.summary.rawValue)"
        running[id] = .summary
        let task = Task {
            defer {
                if running[id] == .summary { running[id] = nil }
                tasks[key] = nil
            }
            do {
                guard let client = await AISummaryService.shared.client(for: provider, model: model) else {
                    failures[id, default: [:]][.summary] = TXL.f("ai.failed.unavailable", "%@ no está disponible", Self.name(provider))
                    return
                }
                let summary = try await AISummaryService.shared.generate(
                    .longSummary, transcript: Self.transcript(of: document, for: client), language: document.language, using: client)
                try Task.checkCancellation()
                DocumentSessions.shared.session(for: id)?.editor.storeAIResult(summary: summary)
            } catch {
                if !Task.isCancelled { failures[id, default: [:]][.summary] = error.localizedDescription }
            }
        }
        tasks[key] = task
        await task.value
    }

    func takeNotes(_ template: NotesTemplate, editor: DocumentEditor) {
        guard !needsPermission else { return }
        let id = editor.id, document = editor.document, provider = self.provider
        cancel(.notes, document: id)
        running[id] = .notes
        notesProgress[id] = 0
        failures[id]?[.notes] = nil
        let key = "\(id)-\(AITask.notes.rawValue)"
        tasks[key] = Task { [weak self, weak editor] in
            defer {
                if self?.running[id] == .notes { self?.running[id] = nil }
                self?.tasks[key] = nil
            }
            guard let client = await self?.readyClient() else {
                self?.failures[id, default: [:]][.notes] = TXL.f("ai.failed.unavailable", "%@ no está disponible", Self.name(provider))
                self?.check()
                return
            }
            do {
                let notes = try await NotesWriter(client: client, template: template).write(document, own: document.ownNotes) { progress in
                    Task { @MainActor in self?.notesProgress[id] = progress }
                }
                try Task.checkCancellation()
                editor?.storeNotes(notes)
            } catch is CancellationError {
                // Stopped by the user.
            } catch {
                if !Task.isCancelled { self?.failures[id, default: [:]][.notes] = error.localizedDescription }
            }
        }
    }

    func cancel(_ task: AITask, document id: UUID) {
        tasks["\(id)-\(task.rawValue)"]?.cancel()
        tasks["\(id)-\(task.rawValue)"] = nil
        if running[id] == task { running[id] = nil }
    }

    func dismissTitle(_ id: UUID) { titleSuggestion[id] = nil }
    func dismissTags(_ id: UUID) { tagSuggestion[id] = nil }

    // MARK: Chat (kept for this session; not saved with the document)

    func send(_ question: String, editor: DocumentEditor) {
        let id = editor.id
        let trimmed = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !chatRunning.contains(id), !needsPermission else { return }
        let author = selectedModel.map { "\(providerName) · \($0)" } ?? providerName
        chats[id, default: []].append(ChatMessage(fromUser: true, author: TXL.t("ai.chat.you", "Tú"), text: trimmed))
        chats[id, default: []].append(ChatMessage(fromUser: false, author: author, text: ""))
        chatRunning.insert(id)
        let document = editor.document
        let history = chats[id, default: []].dropLast().suffix(8).map { ($0.fromUser ? "User: " : "Assistant: ") + $0.text }.joined(separator: "\n")
        let provider = self.provider, model = selectedModel
        let key = "\(id)-chat"
        tasks[key] = Task { [weak self] in
            defer { self?.chatRunning.remove(id); self?.tasks[key] = nil }
            guard let client = await AISummaryService.shared.client(for: provider, model: model) else {
                self?.finishChat(id, text: TXL.f("ai.failed.unavailable", "%@ no está disponible", Self.name(provider)), incomplete: true)
                return
            }
            do {
                let transcript = Self.transcript(of: document, about: trimmed, limit: client.maximumText * 4 / 5)
                let answer = try await client.answer(history, about: transcript, temperature: 0.3)
                try Task.checkCancellation()
                self?.finishChat(id, text: answer, incomplete: false)
            } catch {
                self?.finishChat(id, text: self?.chats[id]?.last?.text ?? "", incomplete: true)
            }
        }
    }

    /// With who speaks for a model that remembers it: the notes and the chat read the same.
    private static func transcript(of document: Transcription, for client: any LocalLLMClient) -> String {
        client.keepsReading ? named(document) : document.text
    }

    private static func named(_ document: Transcription) -> String {
        NotesWriter.text(of: NotesWriter.lines(of: document)).nonEmpty ?? document.text
    }

    /// The whole text, with who speaks when it fits, or the parts that the question is about.
    static func transcript(of document: Transcription, about question: String, limit: Int) -> String {
        let named = Self.named(document)
        guard named.count > limit else { return named }
        guard document.text.count > limit else { return document.text }
        let passages = Passage.all(of: document)
        let best = PassageRanking.best(max(1, limit / 800), for: question, vector: nil, in: passages)
        let chosen = best.isEmpty ? passages : best.sorted { $0.time < $1.time }
        return String(chosen.map(\.text).joined(separator: "\n…\n").prefix(limit))
    }

    func stopChat(_ id: UUID) {
        tasks["\(id)-chat"]?.cancel()
    }

    func retryLast(_ editor: DocumentEditor) {
        guard var list = chats[editor.id], let lastQuestion = list.last(where: \.fromUser) else { return }
        if list.last?.fromUser == false { list.removeLast() }
        list.removeAll { $0.id == lastQuestion.id }
        chats[editor.id] = list
        send(lastQuestion.text, editor: editor)
    }

    private func finishChat(_ id: UUID, text: String, incomplete: Bool) {
        guard var list = chats[id], !list.isEmpty else { return }
        list[list.count - 1].text = text
        list[list.count - 1].incomplete = incomplete
        chats[id] = list
    }
}
