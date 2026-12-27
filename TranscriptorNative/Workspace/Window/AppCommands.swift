import SwiftUI
import AppKit
import Combine

/// What the menus show. They are made again only when some of this changes: to make them costs more than what the user
/// does in between, such as typing or moving with the arrows, and it draws the menu bar item again too.
struct MenuState: Equatable {
    var hasDocument = false
    var hasSelectedDocuments = false
    var isHistoryEmpty = true
    var isInspectorVisible = false
    var isRecording = false
    /// Everything below is about the document in front.
    var hasEditor = false
    var hasMedia = false
    var hasSource = false
    var hasMatches = false
    var hasDoubtfulWords = false
    var isEditing = false
    var hasSelection = false
    var selectedSegments = 0
    var canMerge = false
    var showsTimes = true
    var models = 0

    @MainActor init(editor: DocumentEditor?) {
        let workspace = WorkspaceState.shared
        hasDocument = workspace.currentDocumentId != nil
        hasSelectedDocuments = !workspace.selectedDocumentIds.isEmpty
        isHistoryEmpty = LibraryStore.shared.items.isEmpty
        isInspectorVisible = workspace.inspectorVisible
        isRecording = RecordingController.shared.isRecording
        showsTimes = DocumentFormat.showsTimes()
        models = ModelStorageService.shared.revision
        guard let editor else { return }
        hasEditor = true
        hasMedia = PlaybackController.shared.hasMedia
        hasSource = editor.document.sourceURL != nil
        hasMatches = !editor.matches.isEmpty
        hasDoubtfulWords = editor.hasDoubtfulWords
        isEditing = editor.isEditing
        hasSelection = editor.primarySelection != nil
        selectedSegments = editor.selection.count
        canMerge = editor.canMergeSelection
    }
}

/// Routes menu commands to the document in front.
@MainActor
final class CommandRouter: ObservableObject {
    static let shared = CommandRouter()
    @Published private(set) var state = MenuState(editor: nil)
    var activeEditor: DocumentEditor? {
        didSet { observeEditor(); refresh.send() }
    }
    private let refresh = PassthroughSubject<Void, Never>()
    private var editorObservation: AnyCancellable?
    private var observations = Set<AnyCancellable>()

    private init() {
        let recording = RecordingController.shared.$phase.map { _ in () }
        let media = PlaybackController.shared.$mediaURL.map { _ in () }
        let history = LibraryStore.shared.$items.map { _ in () }
        let models = ModelStorageService.shared.$revision.map { _ in () }
        Publishers.MergeMany(
            WorkspaceState.shared.objectWillChange.map { _ in () }.eraseToAnyPublisher(), recording.eraseToAnyPublisher(),
            media.eraseToAnyPublisher(), history.eraseToAnyPublisher(), models.eraseToAnyPublisher())
            .sink { [weak self] in self?.refresh.send() }
            .store(in: &observations)
        // Some of them tell before they change, and several come together.
        refresh.debounce(for: .milliseconds(30), scheduler: RunLoop.main)
            .sink { [weak self] in self?.update() }
            .store(in: &observations)
    }

    func update() {
        let new = MenuState(editor: editor)
        if new != state { state = new }
    }

    private func observeEditor() {
        editorObservation = activeEditor?.objectWillChange.sink { [weak self] _ in self?.refresh.send() }
    }

    /// Not `AppStorage` in the commands: any saved setting would build the menus again, and the menu bar item saves one
    /// each time that happens, without end.
    var showsTimes: Binding<Bool> {
        Binding { DocumentFormat.showsTimes() } set: { UserDefaults.standard.set($0, forKey: DocumentFormat.timesKey) }
    }

    var editor: DocumentEditor? {
        guard let e = activeEditor, WorkspaceState.shared.currentDocumentId == e.id else { return nil }
        return e
    }

    /// The segment text view being edited, if any (for ⌥Return from the menu).
    var editingTextView: SegmentNSTextView? {
        NSApp.keyWindow?.firstResponder as? SegmentNSTextView
    }
}

struct AppCommands: Commands {
    @ObservedObject var router = CommandRouter.shared
    let exportDiagnostics: () -> Void
    private var workspace: WorkspaceState { .shared }
    private var recording: RecordingController { .shared }

    var body: some Commands {
        let state = router.state
        // ⌘Q goes through QuitIntent so it is told apart from quits nobody asked for.
        CommandGroup(replacing: .appTermination) {
            Button(TXL.t("menu.quit", "Salir de Transcriptor X")) { QuitIntent.quit() }
                .keyboardShortcut("q")
        }
        CommandGroup(replacing: .newItem) {
            Button(TXL.t("menu.new", "Nueva transcripción")) {
                WindowCoordinator.showMainWindow(); workspace.goHome()
            }
            .keyboardShortcut("n")
            Button(TXL.t("menu.open", "Abrir…")) { WindowCoordinator.showMainWindow(); ImportActions.chooseFiles() }
                .keyboardShortcut("o")
            Button(TXL.t("menu.fromURL", "Transcribir desde un enlace…")) {
                WindowCoordinator.showMainWindow()
                workspace.sheet = .url(prefill: nil, fromScheme: false, jobId: nil)
            }
            .keyboardShortcut("l", modifiers: [.command, .shift])
            Divider()
            Button(state.isRecording ? TXL.t("menu.stopRecording", "Detener grabación") : TXL.t("menu.record", "Grabar")) {
                recording.isRecording ? recording.stop() : recording.primaryAction()
            }
            .keyboardShortcut(state.isRecording ? KeyboardShortcut(".", modifiers: .command) : nil)
            Button(TXL.t("recording.mark", "Marcar momento")) { recording.mark() }
                .keyboardShortcut("m", modifiers: [.command, .shift])
                .disabled(!state.isRecording)
        }
        CommandGroup(after: .saveItem) {
            Button(TXL.t("menu.saveProject", "Guardar como proyecto…")) {
                if let id = workspace.currentDocumentId { HistoryActions.saveProject(id) }
            }
            .keyboardShortcut("s", modifiers: [.command, .shift])
            .disabled(!state.hasDocument)
            Button(TXL.t("menu.export", "Exportar…")) {
                let ids = workspace.selectedDocumentIds.count > 1 ? workspace.selectedDocumentIds : workspace.currentDocumentId.map { [$0] } ?? []
                HistoryActions.export(ids)
            }
            .keyboardShortcut("e", modifiers: [.command, .shift])
            .disabled(!state.hasDocument && !state.hasSelectedDocuments)
            Button(TXL.t("history.exportAll", "Exportar todo el historial…")) {
                workspace.sheet = .export(ExportRequest(documentIds: LibraryStore.shared.items.map(\.id), wholeHistory: true))
            }
            .disabled(state.isHistoryEmpty)
        }
        CommandGroup(after: .pasteboard) {
            Divider()
            Button(TXL.t("menu.copyTranscription", "Copiar transcripción")) {
                if let editor = router.editor { Clipboard.copyAndTell(editor.textToCopy()) }
            }
            .keyboardShortcut("c", modifiers: [.command, .shift])
            .disabled(!state.hasEditor)
            Button(TXL.t("history.moveToTrash", "Mover a Eliminados recientemente")) {
                let ids = workspace.selectedDocumentIds.isEmpty ? workspace.currentDocumentId.map { [$0] } ?? [] : workspace.selectedDocumentIds
                HistoryActions.moveToTrash(ids)
            }
            .keyboardShortcut(.delete, modifiers: .command)
            .disabled(!state.hasDocument && !state.hasSelectedDocuments)
        }
        CommandGroup(after: .textEditing) {
            Divider()
            Button(TXL.t("menu.find", "Buscar…")) { router.editor?.openFind(replace: false) }
                .keyboardShortcut("f")
                .disabled(!state.hasEditor)
            Button(TXL.t("menu.findReplace", "Buscar y reemplazar…")) { router.editor?.openFind(replace: true) }
                .keyboardShortcut("f", modifiers: [.command, .option])
                .disabled(!state.hasEditor)
            Button(TXL.t("menu.findNext", "Buscar siguiente")) { router.editor?.stepMatch(1) }
                .keyboardShortcut("g")
                .disabled(!state.hasMatches)
            Button(TXL.t("menu.findPrevious", "Buscar anterior")) { router.editor?.stepMatch(-1) }
                .keyboardShortcut("g", modifiers: [.command, .shift])
                .disabled(!state.hasMatches)
            Button(TXL.t("ask.title", "Preguntar al historial")) { WindowCoordinator.showMainWindow(); workspace.route = .ask }
                .keyboardShortcut("j", modifiers: [.command, .shift])
            Button(TXL.t("menu.findHistory", "Buscar en el historial")) {
                workspace.columnVisibility = .all
                workspace.focusHistorySearchToken += 1
            }
            .keyboardShortcut("f", modifiers: [.command, .shift])
        }
        CommandGroup(after: .sidebar) {
            Button(state.isInspectorVisible ? TXL.t("menu.hideInspector", "Ocultar inspector") : TXL.t("menu.showInspector", "Mostrar inspector")) {
                // What the keyboard asks for does not wait for an animation.
                var instant = Transaction()
                instant.disablesAnimations = true
                withTransaction(instant) { workspace.toggleInspector() }
            }
            .keyboardShortcut("i", modifiers: [.command, .option])
            .disabled(!state.hasDocument)
            Toggle(TXL.t("format.times", "Marcas de tiempo"), isOn: router.showsTimes)
                .disabled(!state.hasEditor)
            Button(TXL.t("editor.favoritesOnly", "Solo favoritos")) { router.editor?.favoritesOnly.toggle() }
                .disabled(!state.hasEditor)
            Button(TXL.t("menu.backToPlayback", "Volver a la reproducción")) { router.editor?.resumeFollowing() }
                .keyboardShortcut("l")
                .disabled(!state.hasEditor)
            Divider()
        }
        CommandMenu(TXL.t("menu.transcription", "Transcripción")) {
            Button(TXL.t("menu.playPause", "Reproducir o pausar")) {
                PlaybackController.shared.togglePlayPause()
            }
            .keyboardShortcut("p", modifiers: [.command, .option])
            .disabled(!state.hasMedia)
            Button(TXL.t("menu.back5", "Retroceder 5 s")) { PlaybackController.shared.skip(-5) }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
                .disabled(!state.hasEditor)
            Button(TXL.t("menu.forward5", "Avanzar 5 s")) { PlaybackController.shared.skip(5) }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
                .disabled(!state.hasEditor)
            Divider()
            Button(TXL.t("menu.split", "Dividir en el cursor")) {
                if let tv = router.editingTextView, let parent = tv.coordinator?.parent {
                    parent.onSplit(tv.string, tv.selectedRange().location)
                }
            }
            .keyboardShortcut(.return, modifiers: .option)
            .disabled(!state.isEditing)
            Button(state.selectedSegments > 1 ? TXL.f("segment.mergeMany", "Unir %d segmentos", state.selectedSegments) : TXL.t("menu.merge", "Unir segmentos")) {
                if let editor = router.editor { SpeakerActions.mergeSegments(editor: editor) }
            }
            .keyboardShortcut("j", modifiers: [.command, .option])
            .disabled(!state.canMerge)
            .help(TXL.t("merge.disabled.help", "Solo se pueden unir segmentos seguidos"))
            Button(TXL.t("menu.favorite", "Marcar como favorito")) { router.editor?.toggleFavorite() }
                .keyboardShortcut("d")
                .disabled(!state.hasEditor)
            Button(TXL.t("menu.nextFavorite", "Favorito siguiente")) { router.editor?.nextFavorite(true) }
                .keyboardShortcut(.downArrow, modifiers: [.command, .control])
                .disabled(!state.hasEditor)
            Button(TXL.t("menu.previousFavorite", "Favorito anterior")) { router.editor?.nextFavorite(false) }
                .keyboardShortcut(.upArrow, modifiers: [.command, .control])
                .disabled(!state.hasEditor)
            Button(TXL.t("menu.nextDoubtful", "Siguiente palabra dudosa")) { router.editor?.nextDoubtful() }
                .keyboardShortcut("u", modifiers: [.command, .control])
                .disabled(!state.hasDoubtfulWords)
            Button(TXL.t("menu.adjustTimes", "Ajustar tiempos…")) {
                if let editor = router.editor, let id = editor.primarySelection {
                    NotificationCenter.default.post(name: .adjustTimesRequested, object: id)
                }
            }
            .keyboardShortcut("t", modifiers: [.command, .shift])
            .disabled(!state.hasSelection)
            Divider()
            Menu(TXL.t("menu.ai", "IA")) {
                Button(TXL.t("ai.suggestTitle", "Sugerir título")) { AIController.shared.run(.title, editorFromMenu: router.editor) }
                Button(TXL.t("ai.summarize", "Resumir")) { AIController.shared.run(.summary, editorFromMenu: router.editor) }
                Button(TXL.t("ai.suggestTags", "Sugerir etiquetas")) { AIController.shared.run(.tags, editorFromMenu: router.editor) }
            }
            .disabled(!state.hasEditor)
            Button(TXL.t("menu.translate", "Traducir…")) { workspace.showInspector(tab: .translation) }
                .disabled(!state.hasEditor)
            Menu(TXL.t("menu.retranscribe", "Transcribir de nuevo con…")) {
                ForEach(ModelCatalog.eligible(for: .files, showExperimental: true).filter {
                    ModelStorageService.shared.isDownloaded($0.id)
                }) { model in
                    Button(model.displayName) { router.editor?.retranscribe(modelId: model.id) }
                }
            }
            .disabled(!state.hasSource)
            Button(TXL.t("menu.cleanup", "Limpiar el texto")) { router.editor?.applyCleanup() }
                .disabled(!state.hasEditor)
        }
        CommandGroup(replacing: .help) {
            Button(TXL.t("menu.checkUpdates", "Buscar actualizaciones…")) { UpdaterModel.shared.checkForUpdates() }
                .keyboardShortcut("u")
            Divider()
            Button(TXL.t("menu.diagnostics", "Diagnóstico…")) {
                WindowCoordinator.showMainWindow()
                workspace.sheet = .diagnostics
            }
            Button(TXL.t("menu.exportLogs", "Exportar registro de diagnóstico…"), action: exportDiagnostics)
            Divider()
            Button(TXL.t("menu.help", "Ayuda de Transcriptor X")) {
                if let url = URL(string: "https://github.com/alexbernaldo/TranscriptorX#readme") { NSWorkspace.shared.open(url) }
            }
        }
    }
}

extension Notification.Name {
    static let adjustTimesRequested = Notification.Name("adjustTimesRequested")
}
