import Combine
import SwiftUI

/// Tells the menu bar when to look again. A job or a download changes many times a second, and each time SwiftUI makes the
/// whole menu, although it is closed, and draws the icon on every screen.
@MainActor
final class MenuBarState: ObservableObject {
    /// The menu reads everything again when this changes.
    final class Content: ObservableObject {
        let objectWillChange = ObservableObjectPublisher()
    }

    static let shared = MenuBarState()
    private static let interval: DispatchQueue.SchedulerTimeType.Stride = .milliseconds(500)
    @Published private(set) var icon = CruceRenderer.MenuBarState.idle
    @Published private(set) var isRecording = false
    let content = Content()
    private var observations = Set<AnyCancellable>()

    private init() {
        let changes: [AnyPublisher<Void, Never>] = [
            JobManager.shared.objectWillChange.eraseToAnyPublisher(), RecordingController.shared.objectWillChange.eraseToAnyPublisher(),
            MeetingWatcherService.shared.objectWillChange.eraseToAnyPublisher(), UpdaterModel.shared.objectWillChange.eraseToAnyPublisher(),
            LibraryStore.shared.objectWillChange.eraseToAnyPublisher(), DictationManager.shared.objectWillChange.eraseToAnyPublisher(),
            DictationHistoryStore.shared.objectWillChange.eraseToAnyPublisher(),
            TaskModelPreferences.shared.objectWillChange.eraseToAnyPublisher(),
            ModelStorageService.shared.objectWillChange.eraseToAnyPublisher()
        ]
        // They tell before they change: the queue runs this after.
        Publishers.MergeMany(changes)
            .throttle(for: Self.interval, scheduler: DispatchQueue.main, latest: true)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.update() }
            .store(in: &observations)
        update()
    }

    private func update() {
        let isRecording = RecordingController.shared.isRecording
        var icon: CruceRenderer.MenuBarState = JobManager.shared.activeCount > 0 ? .queueActive : .idle
        if case .detected = MeetingWatcherService.shared.meetingState, !isRecording { icon = .meeting }
        if isRecording != self.isRecording { self.isRecording = isRecording }
        if icon != self.icon { self.icon = icon }
        content.objectWillChange.send()
    }
}

/// Menú de barra (spec 6.25): native menu so it inherits keyboard and VoiceOver.
struct MenuBarMenu: View {
    @ObservedObject private var content = MenuBarState.shared.content
    private var jobs: JobManager { .shared }
    private var recording: RecordingController { .shared }
    private var meeting: MeetingWatcherService { .shared }
    private var updater: UpdaterModel { .shared }
    private var library: LibraryStore { .shared }
    private var dictation: DictationManager { .shared }
    private var historyStore: DictationHistoryStore { .shared }

    var body: some View {
        if updater.availableVersion != nil {
            Button(TXL.t("menubar.updateAvailable", "Actualización disponible…")) { updater.checkForUpdates() }
            Divider()
        }
        if !jobs.recoverableJobs.isEmpty {
            Button(TXL.n("menubar.recoverable", "%d trabajo por recuperar", "%d trabajos por recuperar", jobs.recoverableJobs.count)) {
                WindowCoordinator.showMainWindow()
                if let first = jobs.recoverableJobs.first { WorkspaceState.shared.open(job: first.id) }
            }
            Divider()
        }
        if case .detected(let app, let title) = meeting.meetingState, !recording.isRecording {
            Text(TXL.f("menubar.meeting", "Reunión: %@", title ?? app))
            Button(TXL.t("meeting.recordNow", "Grabar ahora")) { MeetingActions.recordNow() }
            Divider()
        }
        if recording.isRecording {
            Button(recording.phase == .paused ? TXL.t("recording.resume", "Seguir grabando") : TXL.t("recording.pause", "Pausar")) {
                recording.phase == .paused ? recording.resume() : recording.pause()
            }
            Button { recording.stop() } label: {
                RecordingTime { Text(TXL.f("menubar.stopRecording", "Detener grabación · %@", TXFormat.clock($0))) }
            }
            Toggle(TXL.t("menubar.recordingPanel", "Mostrar el panel de grabación"), isOn: Binding(
                get: { FloatingRecordingPanelController.isOn && !FloatingRecordingPanelController.shared.isHiddenByUser },
                set: { FloatingRecordingPanelController.shared.setHidden(!$0) }))
        } else {
            Button(TXL.t("record.button", "Grabar")) {
                if recording.isConfigured { recording.start() } else {
                    WindowCoordinator.showMainWindow()
                    WorkspaceState.shared.showRecordPopover = true
                }
            }
        }
        if dictation.isEnabled {
            if dictation.isDictating {
                Button(TXL.t("menubar.dictation.finish", "Terminar dictado y pegar")) { dictation.finish() }
                Button(TXL.t("menubar.dictation.cancel", "Cancelar dictado")) { dictation.cancel() }
            } else {
                Button(TXL.f("menubar.dictation.start", "Dictar (%@)", dictation.shortcut.displayName)) { dictation.toggleDictation() }
            }
            if DictationPreferences.retention != .ephemeral && !historyStore.entries.isEmpty {
                Menu(TXL.t("menubar.dictation.recent", "Dictados recientes")) {
                    ForEach(historyStore.entries.prefix(5)) { entry in
                        Button(entry.previewTitle) {
                            DictationInserter.copy(entry.text)
                            WorkspaceState.shared.showToast(ToastItem(icon: .success, text: TXL.t("common.copied", "Copiado")))
                        }
                    }
                }
            } else if dictation.lastText != nil {
                Button(TXL.t("menubar.dictation.copyLast", "Copiar último dictado")) { dictation.copyLastDictation() }
            }
        }
        Divider()
        if let last = jobs.completions.first ?? library.items.first.map({ JobCompletion(id: $0.id, title: $0.title, date: $0.createdAt) }) {
            Button(TXL.f("menubar.last", "Última: %@", last.title)) {
                WindowCoordinator.showMainWindow()
                WorkspaceState.shared.open(document: last.id)
            }
        }
        let active = jobs.inProcessJobs
        if !active.isEmpty {
            Menu(TXL.f("menubar.queue", "En cola (%d)", active.count)) {
                ForEach(active) { job in
                    Button("\(job.displayTitle) · \(JobPresentation(job).phaseText)") {
                        WindowCoordinator.showMainWindow()
                        WorkspaceState.shared.open(job: job.id)
                    }
                }
                Divider()
                Button(TXL.t("menubar.showQueue", "Mostrar cola")) {
                    WindowCoordinator.showMainWindow()
                    WorkspaceState.shared.columnVisibility = .all
                    if let first = active.first { WorkspaceState.shared.open(job: first.id) }
                }
            }
        }
        Divider()
        Button(TXL.t("menubar.new", "Nueva transcripción…")) {
            WindowCoordinator.showMainWindow()
            WorkspaceState.shared.goHome()
        }
        Button(TXL.t("menubar.history", "Historial")) {
            WindowCoordinator.showMainWindow()
            WorkspaceState.shared.columnVisibility = .all
        }
        let currentModelName: String = {
            if let inUse = jobs.modelInUse, let desc = ModelCatalog.descriptor(id: inUse) {
                return "\(desc.displayName) (\(desc.engine.badge))"
            }
            if let desc = TaskModelPreferences.shared.resolve(task: .files).model {
                return "\(desc.displayName) (\(desc.engine.badge))"
            }
            return TXL.t("models.memory.none", "Ninguno")
        }()
        Button(TXL.f("menubar.currentModel", "Modelo: %@", currentModelName)) {}
            .disabled(true)
        Button(TXL.t("menubar.settings", "Ajustes…")) { SettingsNavigator.open(SettingsNavigator.shared.section) }
        Divider()
        Button(TXL.t("menubar.quit", "Salir de Transcriptor X")) { QuitIntent.quit() }
    }
}

/// Menu bar symbol: template, recording time, dashed «queue active», orange dot for a meeting (spec 2.4).
struct MenuBarLabel: View {
    @ObservedObject private var state = MenuBarState.shared

    var body: some View {
        HStack(spacing: TX.Space.s4) {
            Image(nsImage: CruceRenderer.menuBarImage(state: state.icon))
            if state.isRecording {
                RecordingTime { Text(TXFormat.clock($0)).monospacedDigit() }
            }
        }
        .accessibilityLabel(state.isRecording ? TXL.t("menubar.a11y.recording", "Transcriptor X, grabando") : "Transcriptor X")
    }
}

/// Meeting banner and menu bar action (spec 8.6).
@MainActor
enum MeetingActions {
    static func recordNow() {
        SystemAudioRecorder.shared.selectedSource = .meeting
        WorkspaceState.shared.dismissBanner(key: "meeting")
        RecordingController.shared.start()
    }

    static func postBanner(title: String?, app: String) {
        guard !RecordingController.shared.isRecording else { return }
        let text = title.map { TXL.f("meeting.banner.event", "%@ · llamada en %@", $0, app) } ?? TXL.f("meeting.banner.app", "Llamada en %@", app)
        WorkspaceState.shared.post(BannerItem(key: "meeting", kind: .meeting, title: text,
                                              actions: [BannerAction(title: TXL.t("meeting.recordNow", "Grabar ahora"), isPrimary: true) { recordNow() }]))
    }
}
