import SwiftUI
import AppKit
import Carbon
import EventKit

/// Opens Ajustes at an exact section (links «Cambiar en Ajustes» across the app).
@MainActor
final class SettingsNavigator: ObservableObject {
    static let shared = SettingsNavigator()
    @Published var section: SettingsSection = .behavior
    /// The option that the user has looked for, to show where it is.
    @Published var highlight: String?

    func show(_ entry: SettingsEntry) {
        section = entry.section
        highlight = entry.title
    }

    /// SwiftUI's `openSettings`, registered by the main window. Since macOS 14 the
    /// `showSettingsWindow:` action is ignored, so it is only the fallback.
    var openAction: (() -> Void)?

    static func open(_ section: SettingsSection) {
        shared.section = section
        NSApp.activate(ignoringOtherApps: true)
        if let action = shared.openAction {
            action()
        } else {
            NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
        }
    }
}

enum SettingsSection: String, CaseIterable, Identifiable {
    case behavior, privacy, language, models, text, ai, recording, dictation, automation
    var id: String { rawValue }

    var title: String {
        switch self {
        case .behavior: return TXL.t("settings.group.general", "General")
        case .models: return TXL.t("settings.models", "Modelos")
        case .language: return TXL.t("settings.language", "Transcripción")
        case .text: return TXL.t("settings.text", "Texto")
        case .recording: return TXL.t("settings.recording", "Grabación")
        case .dictation: return TXL.t("settings.dictation", "Dictado")
        case .ai: return TXL.t("settings.ai", "IA")
        case .automation: return TXL.t("settings.connect", "Exportar y conectar")
        case .privacy: return TXL.t("settings.privacy", "Privacidad")
        }
    }

    var icon: String {
        switch self {
        case .behavior: return "gearshape"
        case .models: return "cpu"
        case .language: return "globe"
        case .text: return "text.alignleft"
        case .recording: return "mic"
        case .dictation: return "keyboard"
        case .ai: return "text.bubble"
        case .automation: return "square.and.arrow.up"
        case .privacy: return "hand.raised"
        }
    }
}

/// Ajustes (spec 6.20): 776 pt wide, 540 pt high or more, native grouped forms.
struct SettingsView: View {
    @ObservedObject private var navigator = SettingsNavigator.shared

    var body: some View {
        NavigationSplitView(columnVisibility: .constant(.all)) {
            SettingsList()
                .toolbar(removing: .sidebarToggle)
                .navigationSplitViewColumnWidth(200)
        } detail: {
            detail
                .navigationTitle(navigator.section.title)
        }
        .frame(width: 776)
        .frame(minHeight: 540 - TX.Size.toolbar, idealHeight: 640, maxHeight: .infinity)
        .background(ResizableHeight())
    }

    @ViewBuilder private var detail: some View {
        switch navigator.section {
        case .behavior: BehaviorSettings()
        case .models: ModelsSettingsDetailView()
        case .language: LanguageSettings()
        case .text: TextSettingsView()
        case .recording: RecordingSettings()
        case .dictation: DictationSettings()
        case .ai: AISettings()
        case .automation: AutomationSettings()
        case .privacy: PrivacySettings()
        }
    }
}

struct SettingsList: View {
    @ObservedObject private var navigator = SettingsNavigator.shared
    @State private var query = ""
    @State private var chosen: String?

    var body: some View {
        Group {
            if query.trimmingCharacters(in: .whitespaces).isEmpty {
                List(selection: Binding(get: { navigator.section }, set: { if let section = $0 { navigator.section = section; navigator.highlight = nil } })) {
                    ForEach(SettingsSection.allCases) { Label($0.title, systemImage: $0.icon).font(TX.Typography.ui).tag($0) }
                }
            } else {
                List(selection: $chosen) { SettingsResults(query: query) }
                    .onChange(of: chosen) { _, id in if let entry = SettingsEntry.all.first(where: { $0.id == id }) { navigator.show(entry) } }
            }
        }
        .listStyle(.sidebar)
        .searchable(text: $query, placement: .sidebar, prompt: TXL.t("settings.search", "Buscar"))
        .onSubmit(of: .search) { if let first = SettingsEntry.find(query).first { chosen = first.id } }
    }
}

/// The window of Ajustes has a fixed size unless it is told otherwise.
private struct ResizableHeight: NSViewRepresentable {
    final class Probe: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.styleMask.insert(.resizable)
        }
    }

    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) {}
}

// MARK: - Shared form pieces

struct SettingsForm<Content: View>: View {
    @ViewBuilder var content: () -> Content

    @ObservedObject private var navigator = SettingsNavigator.shared

    var body: some View {
        ScrollViewReader { proxy in
            Form { content() }.formStyle(.grouped)
                .onAppear { show(navigator.highlight, proxy) }
                .onChange(of: navigator.highlight) { _, title in show(title, proxy) }
        }
    }

    private func show(_ title: String?, _ proxy: ScrollViewProxy) {
        guard let title else { return }
        // After the folded groups have opened.
        DispatchQueue.main.async { proxy.scrollTo(title, anchor: .center) }
    }
}

struct SettingsGroup<Content: View>: View {
    var title: String? = nil
    var footer: String? = nil
    /// Starts closed: few people need it.
    var isFolded = false
    @ViewBuilder var content: () -> Content
    @State private var isOpen = false
    @ObservedObject private var navigator = SettingsNavigator.shared

    var body: some View {
        Section {
            // An empty section loses its header, so the title of a folded one is its first row.
            if isFolded, let title { TXFoldButton(title: title, isOpen: $isOpen) }
            if !isFolded || isOpen { content() }
        } header: {
            if let title, !isFolded { Text(title).id(title) }
        } footer: {
            if let footer, !isFolded || isOpen {
                Text(footer).font(TX.Typography.secondary).foregroundStyle(TX.Colors.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .onAppear(perform: openIfWanted)
        .onChange(of: navigator.highlight) { _, _ in openIfWanted() }
    }

    private func openIfWanted() { if isFolded, navigator.highlight == title { isOpen = true } }
}

/// Label and help on the left, control on the right.
struct SettingsRow<Control: View>: View {
    let label: String
    var help: String? = nil
    @ViewBuilder var control: () -> Control
    @ObservedObject private var navigator = SettingsNavigator.shared

    var body: some View {
        LabeledContent {
            HStack(spacing: TX.Space.s8) { control() }
        } label: {
            Text(label).fontWeight(navigator.highlight == label ? .semibold : nil)
            if let help { Text(help).fixedSize(horizontal: false, vertical: true) }
        }
        .listRowBackground(navigator.highlight == label ? TX.Colors.selectionRow : nil)
        .id(label)
        // VoiceOver reads «label, switch, on» as one element (the controls hide their labels).
        .accessibilityElement(children: .combine)
    }
}

/// Edits the default transcription settings (the app's existing `transcription_settings`).
@MainActor
final class DefaultsModel: ObservableObject {
    static let shared = DefaultsModel()
    @Published var settings: TranscriptionSettings = QuickSettingsModel.defaultSettings() {
        didSet { save() }
    }
    func save() {
        if let data = try? JSONEncoder().encode(settings) { UserDefaults.standard.set(data, forKey: "transcription_settings") }
        NotificationCenter.default.post(name: .defaultSettingsChanged, object: nil)
    }
    func reload() { settings = QuickSettingsModel.defaultSettings() }
}

extension Notification.Name {
    static let defaultSettingsChanged = Notification.Name("defaultSettingsChanged")
}

// MARK: - Comportamiento

enum AppearanceMode: String, CaseIterable, Identifiable {
    case system, dark, light
    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: return TXL.t("appearance.system", "Sistema")
        case .dark: return TXL.t("appearance.dark", "Oscura")
        case .light: return TXL.t("appearance.light", "Clara")
        }
    }

    /// Follows macOS by default.
    static var current: AppearanceMode { AppearanceMode(rawValue: UserDefaults.standard.string(forKey: "appearanceMode") ?? "system") ?? .system }

    @MainActor static func apply(_ mode: AppearanceMode) {
        switch mode {
        case .system: NSApp.appearance = nil
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        }
    }
}

private struct BehaviorSettings: View {
    @EnvironmentObject var localizationManager: LocalizationManager
    @AppStorage("appearanceMode") private var appearance = AppearanceMode.system.rawValue
    @AppStorage(TX.TranscriptSize.key) private var transcriptSize = TX.TranscriptSize.normal.rawValue
    @AppStorage("trashRetentionDays") private var retention = 30
    @AppStorage("showMenuBarExtra") private var showMenuBarExtra = true
    @AppStorage("keepRunningInBackground") private var keepRunning = true
    @AppStorage("announceLiveSegments") private var announceSegments = true
    @AppStorage("hideDockIcon") private var hideDockIcon = false

    var body: some View {
        SettingsForm {
            SettingsGroup {
                SettingsRow(label: TXL.t("settings.appearance", "Apariencia")) {
                    Picker("", selection: $appearance) {
                        ForEach(AppearanceMode.allCases) { Text($0.title).tag($0.rawValue) }
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                    .txOnChange(of: appearance) { AppearanceMode.apply(AppearanceMode(rawValue: $0) ?? .system) }
                }
                SettingsRow(label: TXL.t("settings.transcriptSize", "Tamaño del texto")) {
                    Picker("", selection: $transcriptSize) {
                        ForEach(TX.TranscriptSize.allCases) { Text($0.title).tag($0.rawValue) }
                    }
                    .labelsHidden().fixedSize()
                }
                SettingsRow(label: TXL.t("settings.retention", "Conservar eliminados")) {
                    Picker("", selection: $retention) {
                        ForEach([7, 14, 30, 90], id: \.self) { Text(TXL.n("settings.days", "%d día", "%d días", $0)).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
                SettingsRow(label: TXL.t("settings.uiLanguage", "Idioma de la interfaz")) {
                    Picker("", selection: Binding(get: { localizationManager.appLanguage }, set: { localizationManager.setLanguage($0) })) {
                        ForEach(AppLanguage.supportedInterfaceLanguages) { Text($0.displayName).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
            }
            SettingsGroup {
                SettingsRow(label: TXL.t("settings.hideDock", "Ocultar del Dock"),
                            help: TXL.t("settings.hideDock.help", "Transcriptor X solo aparece en la barra de menús. Ábrelo desde su icono.")) {
                    Toggle("", isOn: $hideDockIcon).toggleStyle(.switch).labelsHidden()
                        .txOnChange(of: hideDockIcon) { _ in DockVisibility.apply() }
                }
                SettingsRow(label: TXL.t("settings.menubar", "Mostrar en la barra de menús"),
                            help: hideDockIcon ? TXL.t("settings.menubar.required", "Sin icono en el Dock, es la forma de volver a la app.") : nil) {
                    Toggle("", isOn: $showMenuBarExtra).toggleStyle(.switch).labelsHidden().disabled(hideDockIcon)
                }
                SettingsRow(label: TXL.t("settings.keepRunning", "Seguir funcionando al cerrar la ventana"),
                            help: TXL.t("settings.keepRunning.help", "La grabación, la cola, el dictado y los subtítulos siguen activos.")) {
                    Toggle("", isOn: hideDockIcon ? .constant(true) : $keepRunning).toggleStyle(.switch).labelsHidden()
                        .disabled(!showMenuBarExtra || hideDockIcon)
                }
                SettingsRow(label: TXL.t("settings.announceSegments", "Leer los segmentos que llegan con VoiceOver"),
                            help: TXL.t("settings.announceSegments.help", "Como máximo un anuncio cada 4 s con lo acumulado.")) {
                    Toggle("", isOn: $announceSegments).toggleStyle(.switch).labelsHidden()
                }
            }
            UpdatesSettings()
        }
    }
}

// MARK: - Transcripción (defaults for new jobs)

private struct LanguageSettings: View {
    @ObservedObject private var defaults = DefaultsModel.shared
    @AppStorage("defaults.preset") private var defaultPreset = ""
    @State private var showReset = false

    var body: some View {
        SettingsForm {
            SettingsGroup {
                SettingsRow(label: TXL.t("settings.defaultLanguage", "Idioma de transcripción por defecto")) {
                    SpokenLanguagePicker(selection: $defaults.settings.language)
                }
                SettingsRow(label: TXL.t("settings.defaultPreset", "Perfil por defecto")) {
                    Picker("", selection: $defaultPreset) {
                        Text(TXL.t("preset.none", "Ninguno")).tag("")
                        ForEach(QuickSettingsModel.presetIds, id: \.self) { Text(QuickSettingsModel.presetTitle($0) ?? $0).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
                SettingsRow(label: TXL.t("settings.keepAudio", "Guardar el audio con la transcripción"),
                            help: TXL.t("settings.keepAudio.help", "Necesario para reproducir y para guardar proyectos con audio.")) {
                    Toggle("", isOn: $defaults.settings.keepAudioFileInHistory).toggleStyle(.switch).labelsHidden()
                }
            }
            SettingsGroup(title: TXL.t("options.group.audio", "Audio")) {
                SettingsRow(label: OptionName.improveAudio, help: defaults.settings.isolateVoice
                    ? ModelCapabilities.voiceIsolationHelp
                    : TXL.t("options.noise.help", "Puede empeorar el texto: úsalo solo si el audio no se entiende.")) {
                    Picker("", selection: Binding(
                        get: { defaults.settings.isolateVoice ? .demucs : (defaults.settings.deepfilter ? .deepFilter : .off) },
                        set: { (kind: QuickSettingsModel.NoiseReduction) in
                            defaults.settings.deepfilter = kind == .deepFilter
                            defaults.settings.isolateVoice = kind == .demucs
                        })) {
                        ForEach(QuickSettingsModel.NoiseReduction.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
                SettingsRow(label: OptionName.evenVolume) {
                    Toggle("", isOn: $defaults.settings.normalize).toggleStyle(.switch).labelsHidden()
                }
                SettingsRow(label: OptionName.skipSilences, help: TXL.t("options.vad.help", "Whisper se salta los tramos sin voz, donde suele inventar texto")) {
                    Toggle("", isOn: $defaults.settings.useVAD).toggleStyle(.switch).labelsHidden()
                }
            }
            SettingsGroup(title: TXL.t("settings.text", "Texto")) {
                SettingsRow(label: OptionName.speakers,
                            help: ModelCapabilities.speakersHelp) {
                    Toggle("", isOn: $defaults.settings.enableDiarization).toggleStyle(.switch).labelsHidden()
                }
                SettingsRow(label: OptionName.translate) {
                    Toggle("", isOn: $defaults.settings.translate).toggleStyle(.switch).labelsHidden()
                }
                if ModelCapabilities.supportsTranscriptStyle(defaults.settings) {
                    SettingsRow(label: TXL.t("settings.style", "Estilo del texto"),
                                help: TXL.t("settings.style.help", "Limpio quita los «eh» y «mmm». Literal los conserva.")) {
                        TranscriptStylePicker(style: $defaults.settings.transcriptStyle)
                    }
                }
                SettingsRow(label: TXL.t("settings.suppressFillers", "Suprimir sonidos que no son voz"), help: TXL.t("settings.suppressFillers.help", "Quita notas musicales y otros símbolos. Solo en modelos Whisper.")) {
                    Toggle("", isOn: $defaults.settings.suppressNonSpeech).toggleStyle(.switch).labelsHidden()
                }
            }
            VoicesSettings()
            SettingsGroup(title: TXL.t("settings.advanced", "Avanzado"), isFolded: true) {
                if defaults.settings.useVAD {
                    SettingsRow(label: TXL.t("settings.vadSensitivity", "Sensibilidad")) {
                        Slider(value: $defaults.settings.vadThreshold, in: 0.3...0.9, step: 0.1).frame(width: 160)
                        Text(defaults.settings.vadThreshold.formatted(.number.precision(.fractionLength(1)).locale(TXL.locale))).font(TX.Typography.timestamp).frame(width: 30)
                    }
                    SettingsRow(label: TXL.t("settings.vadSilence", "Silencio mínimo")) {
                        Slider(value: Binding(get: { Double(defaults.settings.vadMinSilenceDuration) }, set: { defaults.settings.vadMinSilenceDuration = Int($0) }),
                               in: 300...1500, step: 100).frame(width: 160)
                        Text("\(defaults.settings.vadMinSilenceDuration) ms").font(TX.Typography.timestamp).frame(width: 60)
                    }
                }
                SettingsRow(label: TXL.t("settings.temperature", "Temperatura"), help: TXL.t("settings.temperature.help", "0 da el resultado más estable.")) {
                    Slider(value: $defaults.settings.temperature, in: 0...1, step: 0.1).frame(width: 160)
                    Text(defaults.settings.temperature.formatted(.number.precision(.fractionLength(1)).locale(TXL.locale))).font(TX.Typography.timestamp).frame(width: 30)
                }
                SettingsRow(label: TXL.t("settings.whisperNote", "Nota para Whisper"),
                            help: TXL.t("settings.whisperNote.help", "Una frase sobre el tema, que lee antes de empezar. Los nombres van en Texto › Vocabulario.")) {
                    TextField("", text: $defaults.settings.initialPrompt, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .labelsHidden()
                        .lineLimit(1...4)
                        .frame(width: 200)
                }
                SettingsRow(label: TXL.t("settings.reset", "Restablecer la configuración de transcripción")) {
                    Button(TXL.t("settings.reset.button", "Restablecer…")) {
                        let alert = NSAlert()
                        alert.messageText = TXL.t("settings.reset.title", "¿Restablecer la configuración de transcripción?")
                        alert.informativeText = TXL.t("settings.reset.text", "Se recuperan los valores iniciales de idioma, modelo y opciones. El historial no cambia.")
                        alert.addButton(withTitle: TXL.t("settings.reset.confirm", "Restablecer"))
                        alert.addButton(withTitle: TXL.t("common.cancel", "Cancelar")).keyEquivalent = "\u{1b}"
                        if alert.runModal() == .alertFirstButtonReturn { defaults.settings = .default }
                    }
                    .buttonStyle(TXSecondaryButtonStyle(destructive: true))
                }
            }
        }
    }
}

// MARK: - Grabación

private struct RecordingSettings: View {
    @ObservedObject private var recorder = SystemAudioRecorder.shared
    @ObservedObject private var defaults = DefaultsModel.shared
    @State private var calendarStatus = EKEventStore.authorizationStatus(for: .event)
    @AppStorage(FloatingRecordingPanelController.isOnKey) private var showsPanel = true

    var body: some View {
        SettingsForm {
            SettingsGroup {
                SettingsRow(label: TXL.t("settings.defaultSource", "Fuente por defecto"),
                            help: TXL.t("settings.defaultSource.help", "Reunión graba el sonido del Mac y tu micrófono a la vez.")) {
                    Picker("", selection: $recorder.selectedSource) {
                        Text(TXL.t("record.source.mic", "Micrófono")).tag(SystemAudioRecorder.AudioSource.microphone)
                        Text(TXL.t("record.source.system", "Audio del sistema")).tag(SystemAudioRecorder.AudioSource.system)
                        Text(TXL.t("record.source.meeting", "Reunión")).tag(SystemAudioRecorder.AudioSource.meeting)
                    }
                    .labelsHidden().fixedSize()
                }
                SettingsRow(label: TXL.t("settings.defaultMic", "Micrófono por defecto")) {
                    MicrophonePicker().fixedSize()
                }
                SettingsRow(label: TXL.t("settings.recordingPanel", "Panel flotante al grabar"),
                            help: TXL.t("settings.recordingPanel.help", "Sale cuando cambias de app. Arrástralo adonde quieras.")) {
                    Toggle("", isOn: $showsPanel).toggleStyle(.switch).labelsHidden()
                }
                SettingsRow(label: TXL.t("settings.meetings", "Avisar cuando empieza una llamada"),
                            help: TXL.t("settings.meetings.help", "Solo cuando Zoom, Teams, Meet u otra app usa el micrófono. No graba nada sin que lo pidas.") + " " + calendarLine) {
                    Toggle("", isOn: Binding(get: { defaults.settings.autoDetectMeetings }, set: { enabled in
                        defaults.settings.autoDetectMeetings = enabled
                        MeetingWatcherService.shared.start(enabled: enabled)
                        if enabled { requestCalendar() }
                    }))
                    .toggleStyle(.switch).labelsHidden()
                }
            }
            LiveSpeakersSettings()
            CaptionsSettings()
        }
    }

    private var calendarLine: String {
        switch calendarStatus {
        case .fullAccess, .authorized: return TXL.t("settings.calendar.granted", "El título y los nombres de los invitados salen de tu calendario.")
        case .notDetermined: return TXL.t("settings.calendar.notDetermined", "Al activarlo, macOS te pedirá acceso al calendario.")
        default: return TXL.t("settings.calendar.denied", "Sin acceso al calendario, la grabación lleva el nombre de la app.")
        }
    }

    /// «Para avisarte cuando empiece una reunión, la app lee la hora y el título de tus eventos.»
    private func requestCalendar() {
        guard EKEventStore.authorizationStatus(for: .event) == .notDetermined else { return }
        let alert = NSAlert()
        alert.messageText = TXL.t("permission.calendar.title", "Acceso al calendario")
        alert.informativeText = TXL.t("permission.calendar.explain", "La app lee el título y los invitados de la reunión para dar nombre a la grabación y a las voces. No cambia nada en tu calendario.")
        alert.addButton(withTitle: TXL.t("common.continue", "Continuar"))
        alert.addButton(withTitle: TXL.t("common.notNow", "Ahora no")).keyEquivalent = "\u{1b}"
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let store = EKEventStore()
        Task {
            if #available(macOS 14.0, *) {
                _ = try? await store.requestFullAccessToEvents()
            } else {
                _ = try? await store.requestAccess(to: .event)
            }
            calendarStatus = EKEventStore.authorizationStatus(for: .event)
        }
    }
}

// MARK: - Exportación

/// The formats whose options the user has changed. The options are in the sheet of Exportar.
private struct ExportSettings: View {
    @State private var refresh = 0

    var body: some View {
        let changed = ExportKind.allCases.filter { ExportKindOptions.load($0) != ExportKindOptions() }
        if !changed.isEmpty {
            SettingsGroup(title: TXL.t("settings.export.changed", "Formatos con tus opciones")) {
                ForEach(changed) { kind in
                    SettingsRow(label: "\(kind.name) · \(kind.extensionLabel)", help: ExportKindOptions.load(kind).summary(for: kind)) {
                        Button(TXL.t("settings.export.reset", "Restablecer")) { ExportKindOptions.reset(kind); refresh += 1 }
                            .buttonStyle(TXSecondaryButtonStyle(size: .small))
                    }
                }
            }
            .id(refresh)
        }
    }
}

// MARK: - Subtítulos en pantalla (spec 6.24)

private struct LiveSpeakersSettings: View {
    @AppStorage(LiveSpeakers.key) private var isOn = true
    @State private var progress: Double?
    @State private var download: Task<Void, Never>?

    var body: some View {
        SettingsGroup(title: TXL.t("settings.live", "Texto mientras grabas")) {
            SettingsRow(label: TXL.t("settings.live.speakers", "Separar las voces"), help: help) {
                if let progress {
                    ProgressView(value: progress).frame(width: 96)
                    Button(TXL.t("common.cancel", "Cancelar")) { download?.cancel() }.buttonStyle(TXBorderlessButtonStyle())
                } else {
                    Toggle("", isOn: Binding(get: { isOn && TurnsModel.isDownloaded }, set: { $0 ? turnOn() : (isOn = false) }))
                        .toggleStyle(.switch).labelsHidden()
                }
            }
        }
    }

    private var help: String {
        let text = TXL.t("settings.live.speakers.help", "Verás quién dice cada cosa durante la grabación. Al terminar se separan otra vez, con más precisión.")
        return TurnsModel.isDownloaded ? text : text + " " + TXL.f("settings.live.speakers.download", "Descarga %@.", TXFormat.bytes(TurnsModel.downloadSize))
    }

    private func turnOn() {
        guard !TurnsModel.isDownloaded else { return isOn = true }
        progress = 0
        download = Task {
            defer { progress = nil }
            do {
                try await TurnsModel.download { fraction in Task { @MainActor in if progress != nil { progress = fraction } } }
                try Task.checkCancellation()
                isOn = true
            } catch {
                guard !Task.isCancelled else { return }
                AppLogger.shared.logError(error, context: "Live speakers download", category: .model)
                WorkspaceState.shared.showToast(ToastItem(icon: .error, text: error.localizedDescription, duration: 8))
            }
        }
    }
}

private struct CaptionsSettings: View {
    @AppStorage("liveCaptionEnabled") private var enabled = false
    @AppStorage("liveCaptionDelay") private var delay = 2.0

    var body: some View {
        SettingsGroup(title: TXL.t("settings.captions", "Subtítulos en pantalla")) {
            SettingsRow(label: TXL.t("settings.captions.toggle", "Mostrar mientras grabas"),
                        help: TXL.t("settings.captions.help", "Muestran la última frase de la transcripción en curso sobre cualquier app y desaparecen 4 s después.")) {
                Toggle("", isOn: $enabled).toggleStyle(.switch).labelsHidden()
            }
            if enabled {
                SettingsRow(label: TXL.t("settings.captions.delay", "Retardo")) {
                    Slider(value: $delay, in: 1...4, step: 1).labelsHidden()
                        .frame(width: 160)
                        .accessibilityValue(TXL.f("settings.captions.delay.value", "%d s", Int(delay)))
                    Text(TXL.f("settings.captions.delay.value", "%d s", Int(delay)))
                        .font(TX.Typography.secondary.digits).frame(width: 34)
                }
                CaptionText(text: TXL.t("settings.captions.sample", "Así se verán los subtítulos"))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, TX.Space.s16)
                    .accessibilityHidden(true)
            }
        }
    }
}

// MARK: - Dictado (spec 6.23, options from Handy)

private struct DictationSettings: View {
    @ObservedObject private var dictation = DictationManager.shared
    @ObservedObject private var recorder = SystemAudioRecorder.shared
    @AppStorage("dictation.activation") private var activation = DictationPreferences.Activation.automatic.rawValue
    @AppStorage("dictation.sounds") private var sounds = true
    @AppStorage("dictation.soundVolume") private var volume = 0.5
    @AppStorage("dictation.muteWhileRecording") private var muteWhileRecording = false
    @AppStorage("dictation.microphone") private var microphone = ""
    @AppStorage("dictation.language") private var language = DictationPreferences.useDefault
    @AppStorage("dictation.model") private var model = DictationPreferences.useDefault
    @AppStorage("dictation.translate") private var translate = false
    @AppStorage("dictation.removeFillers") private var removeFillers = true
    @AppStorage(DictationReadiness.keepReadyKey) private var keepReady = true
    @ObservedObject private var readiness = DictationReadiness.shared
    @AppStorage("dictation.spokenPunctuation") private var spokenPunctuation = false
    @AppStorage("dictation.polishWithAI") private var polishWithAI = false
    @AppStorage(SelectionEditor.isOnKey) private var editsSelection = false
    @ObservedObject private var ai = AIController.shared
    @AppStorage("dictation.insertion") private var insertion = DictationPreferences.Insertion.paste.rawValue
    @AppStorage("dictation.keepInClipboard") private var keepInClipboard = false
    @AppStorage("dictation.autoSubmit") private var autoSubmit = DictationPreferences.AutoSubmit.off.rawValue
    @AppStorage("dictation.trailingSpace") private var trailingSpace = true
    @AppStorage("dictation.overlay") private var overlay = DictationPreferences.OverlayPosition.bottom.rawValue
    @AppStorage("dictation.retention") private var retention = DictationRetention.ephemeral.rawValue
    @ObservedObject private var historyStore = DictationHistoryStore.shared
    @AppStorage("hasSeenFastDictationNotice") private var hasSeenFastDictationNotice = false
    @State private var axTrusted = AXIsProcessTrusted()

    private var keepReadyHelp: String {
        guard let memory = readiness.memoryMB else {
            return TXL.t("settings.dictation.keepReady.help", "Deja el modelo cargado para que el texto aparezca al soltar el atajo.")
        }
        return TXL.f("settings.dictation.keepReady.memory", "Deja el modelo cargado para que el texto aparezca al soltar el atajo. Ocupa %d MB.", Int(memory))
    }

    var body: some View {
        SettingsForm {
            SettingsGroup {
                SettingsRow(label: TXL.t("settings.dictation.enable", "Activar el dictado"),
                            help: TXL.t("settings.dictation.enable.help", "Dicta en cualquier app con un atajo de teclado. El texto aparece donde está el cursor.")) {
                    Toggle("", isOn: $dictation.isEnabled).toggleStyle(.switch).labelsHidden()
                }
                SettingsRow(label: TXL.t("settings.dictation.shortcut", "Atajo"),
                            help: dictation.shortcutConflict
                                ? TXL.t("settings.dictation.shortcut.conflict", "Otra app usa este atajo. Elige otro.")
                                : TXL.t("settings.dictation.shortcut.help", "Haz clic y pulsa la combinación que quieras. Necesita ⌘, ⌃ u ⌥, o una tecla de función.")) {
                    ShortcutRecorder()
                }
                .disabled(!dictation.isEnabled)
                SettingsRow(label: TXL.t("settings.dictation.activation", "Modo del atajo"),
                            help: activationHelp) {
                    Picker("", selection: $activation) {
                        Text(TXL.t("settings.dictation.activation.automatic", "Automático")).tag(DictationPreferences.Activation.automatic.rawValue)
                        Text(TXL.t("settings.dictation.activation.hold", "Mantener")).tag(DictationPreferences.Activation.hold.rawValue)
                        Text(TXL.t("settings.dictation.activation.toggle", "Pulsar")).tag(DictationPreferences.Activation.toggle.rawValue)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                }
                .disabled(!dictation.isEnabled)
                SettingsRow(label: TXL.t("settings.dictation.keepReady", "Mantener listo el dictado"), help: keepReadyHelp) {
                    Toggle("", isOn: Binding(get: { keepReady }, set: { keepReady = $0; readiness.refresh() }))
                        .toggleStyle(.switch).labelsHidden()
                }
                .disabled(!dictation.isEnabled)
                SettingsRow(label: TXL.t("settings.dictation.accessibility", "Permiso de Accesibilidad"),
                            help: TXL.t("settings.dictation.accessibility.help", "Hace falta para pegar el texto en otras apps.")) {
                    if axTrusted {
                        Text(TXL.t("settings.dictation.ax.granted", "Concedido"))
                            .font(TX.Typography.secondary).foregroundStyle(TX.Colors.textSecondary)
                    } else {
                        Button(TXL.t("settings.dictation.ax.grant", "Conceder…")) {
                            dictation.promptAccessibilityIfNeeded()
                        }
                        .buttonStyle(TXSecondaryButtonStyle())
                    }
                }
            }

            SettingsGroup(title: TXL.t("settings.dictation.group.sound", "Micrófono y sonido"), isFolded: true) {
                SettingsRow(label: TXL.t("settings.dictation.microphone", "Micrófono")) {
                    Picker("", selection: $microphone) {
                        Text(TXL.t("settings.dictation.microphone.default", "El del sistema")).tag("")
                        ForEach(recorder.availableMicrophones, id: \.name) { Text($0.name).tag($0.name) }
                    }
                    .labelsHidden().fixedSize()
                }
                SettingsRow(label: TXL.t("settings.dictation.sounds", "Sonido al empezar y al terminar")) {
                    Toggle("", isOn: $sounds).toggleStyle(.switch).labelsHidden()
                }
                if sounds {
                    SettingsRow(label: TXL.t("settings.dictation.volume", "Volumen")) {
                        Slider(value: $volume, in: 0.05...1) { editing in
                            if !editing { DictationManager.previewSound() }
                        }
                        .frame(width: 160)
                        .accessibilityLabel(TXL.t("settings.dictation.volume", "Volumen"))
                    }
                }
                SettingsRow(label: TXL.t("settings.dictation.mute", "Silenciar los altavoces mientras dictas"),
                            help: TXL.t("settings.dictation.mute.help", "Así la música o un vídeo no se cuelan en el texto. Vuelven al terminar.")) {
                    Toggle("", isOn: $muteWhileRecording).toggleStyle(.switch).labelsHidden()
                }
            }

            SettingsGroup(title: TXL.t("settings.dictation.group.text", "Texto")) {
                SettingsRow(label: TXL.t("settings.dictation.language", "Idioma")) {
                    SpokenLanguagePicker(selection: $language, extras: [
                        .init(id: DictationPreferences.useDefault, title: TXL.t("settings.dictation.asDefaults", "Como en Ajustes › Transcripción")),
                        .auto,
                    ])
                }
                if !SimpleModels.isOn {
                    SettingsRow(label: TXL.t("settings.dictation.model", "Modelo"),
                                help: TXL.t("settings.dictation.model.help", "Un modelo pequeño pega antes; uno grande se equivoca menos.")) {
                        ModelPickerView(
                            task: .dictation,
                            showsManage: false,
                            assignment: Binding(
                                get: { ModelAssignment(storage: TaskModelPreferences.dictationStorage(model)) },
                                set: { model = $0.storage; readiness.refresh() }
                            )
                        )
                    }
                }
                if !SimpleModels.isOn, model == "base", !hasSeenFastDictationNotice {
                    VStack(alignment: .leading, spacing: TX.Space.s8) {
                        Text(TXL.t("settings.dictation.fastSuggestion", "Hay un modelo de dictado más rápido y preciso: Rápido (Parakeet)."))
                            .font(TX.Typography.secondary)
                            .foregroundStyle(TX.Colors.textPrimary)
                        HStack(spacing: TX.Space.s8) {
                            Button(TXL.t("settings.dictation.changeToFast", "Cambiar a Rápido")) {
                                model = ModelEngineSettings.fastModelId
                                hasSeenFastDictationNotice = true
                            }
                            .buttonStyle(TXPrimaryButtonStyle())
                            .controlSize(.small)
                            Button(TXL.t("settings.dictation.keepLight", "Mantener Ligero")) {
                                hasSeenFastDictationNotice = true
                            }
                            .buttonStyle(TXSecondaryButtonStyle())
                            .controlSize(.small)
                        }
                    }
                }
                SettingsRow(label: TXL.t("settings.dictation.translate", "Traducir al inglés")) {
                    Toggle("", isOn: $translate).toggleStyle(.switch).labelsHidden()
                }
                SettingsRow(label: TXL.t("settings.dictation.fillers", "Quitar muletillas"),
                            help: TXL.t("settings.dictation.fillers.help", "Quita «eh», «mmm» y las palabras repetidas por titubeo.")) {
                    Toggle("", isOn: $removeFillers).toggleStyle(.switch).labelsHidden()
                }
                SettingsRow(label: TXL.t("settings.dictation.spoken_punctuation", "Puntuación dictada"),
                            help: TXL.t("settings.dictation.spoken_punctuation.help", "Di «coma», «punto» o «nuevo párrafo» y se escribe el signo. En español e inglés.")) {
                    Toggle("", isOn: $spokenPunctuation).toggleStyle(.switch).labelsHidden()
                }
                SettingsRow(label: TXL.t("settings.dictation.polish_ai", "Pulir con IA"),
                            help: TXL.t("settings.dictation.polish_ai.help", "Corrige puntuación y mayúsculas con la IA de Ajustes › IA. Tarda un poco más en pegar.")) {
                    Toggle("", isOn: $polishWithAI).toggleStyle(.switch).labelsHidden()
                }
                .disabled(ai.availability != .available)
                SettingsRow(label: TXL.t("edit.toggle", "Editar por voz lo que seleccionas"),
                            help: dictation.shortcut.forEditing.map { TXL.f("edit.help", "Selecciona un texto, pulsa %@ y di qué quieres: «hazlo más corto», «tradúcelo al inglés». Si no te gusta, ⌘Z.", $0.displayName) }
                                ?? TXL.t("edit.help.noShortcut", "Elige un atajo de dictado sin ⇧ para poder usarlo.")) {
                    Toggle("", isOn: Binding(get: { editsSelection }, set: { editsSelection = $0; dictation.resumeHotKey() })).toggleStyle(.switch).labelsHidden()
                }
                .disabled(ai.availability != .available || dictation.shortcut.forEditing == nil)
                if polishWithAI, !ai.place.isThisMac {
                    ProcessingLine(work: .ai, place: ai.place)
                    CloudPermissionNotice()
                }
                if ai.availability != .available {
                    Text(TXL.t("settings.dictation.polish_ai.unavailable", "Necesita una IA disponible. Elígela en Ajustes › IA."))
                        .font(TX.Typography.secondary)
                        .foregroundStyle(TX.Colors.warning)
                }
            }

            DictationStylesSettings()

            SettingsGroup(title: TXL.t("settings.dictation.group.insert", "Pegado"), isFolded: true) {
                SettingsRow(label: TXL.t("settings.dictation.insertion", "Cómo llega el texto"), help: insertionHelp) {
                    Picker("", selection: $insertion) {
                        Text(TXL.t("settings.dictation.insertion.paste", "Pegar")).tag(DictationPreferences.Insertion.paste.rawValue)
                        Text(TXL.t("settings.dictation.insertion.type", "Escribir")).tag(DictationPreferences.Insertion.type.rawValue)
                        Text(TXL.t("settings.dictation.insertion.copy", "Solo copiar")).tag(DictationPreferences.Insertion.copyOnly.rawValue)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                }
                if insertion == DictationPreferences.Insertion.paste.rawValue {
                    SettingsRow(label: TXL.t("settings.dictation.keepClipboard", "Dejar el dictado en el portapapeles"),
                                help: TXL.t("settings.dictation.keepClipboard.help", "Si está apagado, el portapapeles vuelve a tener lo que había antes.")) {
                        Toggle("", isOn: $keepInClipboard).toggleStyle(.switch).labelsHidden()
                    }
                }
                if insertion != DictationPreferences.Insertion.copyOnly.rawValue {
                    SettingsRow(label: TXL.t("settings.dictation.autoSubmit", "Enviar al terminar"),
                                help: TXL.t("settings.dictation.autoSubmit.help", "Pulsa Intro por ti, útil en chats.")) {
                        Picker("", selection: $autoSubmit) {
                            Text(TXL.t("settings.dictation.autoSubmit.off", "No")).tag(DictationPreferences.AutoSubmit.off.rawValue)
                            Text(TXL.t("settings.dictation.autoSubmit.enter", "Intro")).tag(DictationPreferences.AutoSubmit.enter.rawValue)
                            Text(verbatim: "⌘ Intro").tag(DictationPreferences.AutoSubmit.commandEnter.rawValue)
                        }
                        .labelsHidden().fixedSize()
                    }
                }
                SettingsRow(label: TXL.t("settings.dictation.trailingSpace", "Añadir un espacio al final"),
                            help: TXL.t("settings.dictation.trailingSpace.help", "Para seguir dictando sin juntar las frases.")) {
                    Toggle("", isOn: $trailingSpace).toggleStyle(.switch).labelsHidden()
                }
            }

            SettingsGroup(title: TXL.t("settings.dictation.group.history", "Historial"), footer: historyNote, isFolded: true) {
                SettingsRow(label: TXL.t("settings.dictation.retention", "Guardar los dictados"),
                            help: TXL.t("settings.dictation.retention.help", "Para recuperar un dictado si no se pegó bien. Se guardan solo en este Mac y se borran solos.")) {
                    Picker("", selection: $retention) {
                        ForEach(DictationRetention.allCases) { item in
                            Text(item.title).tag(item.rawValue)
                        }
                    }
                    .labelsHidden().fixedSize()
                }
                if !historyStore.entries.isEmpty {
                    ForEach(historyStore.entries.prefix(5)) { entry in
                        HStack(spacing: TX.Space.s8) {
                            VStack(alignment: .leading, spacing: TX.Space.s4) {
                                Text(entry.text)
                                    .font(TX.Typography.secondary)
                                    .foregroundStyle(TX.Colors.textPrimary)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                Text(relativeDate(for: entry.date))
                                    .font(TX.Typography.secondary)
                                    .foregroundStyle(TX.Colors.textSecondary)
                            }
                            Spacer(minLength: 8)
                            Button(TXL.t("common.copy", "Copiar")) {
                                DictationInserter.copy(entry.text)
                                WorkspaceState.shared.showToast(ToastItem(icon: .success, text: TXL.t("common.copied", "Copiado")))
                            }
                            .buttonStyle(TXBorderlessButtonStyle())
                        }
                    }
                    HStack {
                        Spacer()
                        Button(TXL.t("settings.dictation.history.clear", "Borrar el historial…")) {
                            confirmClearHistory()
                        }
                        .buttonStyle(TXBorderlessButtonStyle())
                    }
                }
            }

            SettingsGroup(title: TXL.t("settings.dictation.group.indicator", "Indicador"), isFolded: true) {
                SettingsRow(label: TXL.t("settings.dictation.overlay", "Dónde aparece"),
                            help: TXL.t("settings.dictation.overlay.help", "La cápsula que dice «Escuchando…». Los avisos de permisos aparecen siempre.")) {
                    Picker("", selection: $overlay) {
                        Text(TXL.t("settings.dictation.overlay.bottom", "Abajo")).tag(DictationPreferences.OverlayPosition.bottom.rawValue)
                        Text(TXL.t("settings.dictation.overlay.top", "Arriba")).tag(DictationPreferences.OverlayPosition.top.rawValue)
                        Text(TXL.t("settings.dictation.overlay.hidden", "Oculto")).tag(DictationPreferences.OverlayPosition.hidden.rawValue)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                }
            }

        }
        // Both can change the model that the dictation uses.
        .onChange(of: language) { readiness.refresh() }
        .onChange(of: translate) { readiness.refresh() }
        .onAppear {
            recorder.refreshMicrophoneList()
            axTrusted = AXIsProcessTrusted()
            if ai.availability == .checking { ai.check() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            axTrusted = AXIsProcessTrusted()
        }
    }

    private var historyNote: String {
        currentRetention == .ephemeral
            ? TXL.t("settings.dictation.note", "El dictado no pasa por la cola ni se guarda en el historial.")
            : TXL.f("settings.dictation.note.history", "El dictado no pasa por la cola. Se guarda %@ en este Mac.", currentRetention.title)
    }

    private var currentRetention: DictationRetention {
        DictationRetention(rawValue: retention) ?? .ephemeral
    }

    private func relativeDate(for date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: date, relativeTo: Date())
    }

    private func confirmClearHistory() {
        let count = historyStore.entries.count
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = TXL.t("settings.dictation.history.clear.title", "Borrar el historial de dictados")
        alert.informativeText = TXL.n(
            "settings.dictation.history.clear.confirm",
            "Se borrará %d dictado. No se puede deshacer.",
            "Se borrarán %d dictados. No se puede deshacer.",
            count
        )
        alert.addButton(withTitle: TXL.t("settings.dictation.history.clear.button", "Borrar"))
        alert.addButton(withTitle: TXL.t("common.cancel", "Cancelar")).keyEquivalent = "\u{1b}"
        alert.buttons.first?.hasDestructiveAction = true
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        historyStore.clear()
    }

    private var activationHelp: String {
        switch DictationPreferences.Activation(rawValue: activation) ?? .automatic {
        case .automatic: return TXL.t("settings.dictation.activation.automatic.help", "Mantén pulsado y suelta para pegar, o pulsa una vez para empezar y otra para pegar.")
        case .hold: return TXL.t("settings.dictation.activation.hold.help", "Dicta mientras mantienes pulsado el atajo. Al soltar, se pega.")
        case .toggle: return TXL.t("settings.dictation.activation.toggle.help", "Pulsa una vez para empezar y otra para pegar.")
        }
    }

    private var insertionHelp: String {
        switch DictationPreferences.Insertion(rawValue: insertion) ?? .paste {
        case .paste: return TXL.t("settings.dictation.insertion.paste.help", "Rápido y funciona en casi todas las apps.")
        case .type: return TXL.t("settings.dictation.insertion.type.help", "Para campos que no dejan pegar. Más lento con textos largos.")
        case .copyOnly: return TXL.t("settings.dictation.insertion.copy.help", "No toca la app en uso: pega tú con ⌘V cuando quieras.")
        }
    }
}

/// Click, then press the new shortcut. Esc leaves it as it was.
private struct ShortcutRecorder: View {
    @ObservedObject private var dictation = DictationManager.shared
    @State private var listening = false
    @State private var monitor: Any?
    @State private var rejected = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        HStack(spacing: TX.Space.s8) {
            Button {
                listening ? stop() : start()
            } label: {
                Text(listening ? TXL.t("settings.dictation.shortcut.listening", "Pulsa el atajo…") : dictation.shortcut.displayName)
                    .font(TX.Typography.secondaryMedium.digits)
                    .foregroundStyle(TX.Colors.textPrimary)
                    .frame(minWidth: 120)
                    .padding(.horizontal, TX.Space.s8)
                    .frame(height: TX.Size.control)
                    .background(RoundedRectangle(cornerRadius: TX.Radius.control, style: .continuous).fill(TX.Colors.bgControl))
                    .overlay(RoundedRectangle(cornerRadius: TX.Radius.control, style: .continuous)
                        .strokeBorder(listening ? TX.Colors.accentFill : (rejected ? TX.Colors.error : .clear), lineWidth: 1))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(TXL.f("settings.dictation.shortcut.a11y", "Atajo de dictado, %@", dictation.shortcut.displayName))
            .accessibilityHint(TXL.t("settings.dictation.shortcut.a11yHint", "Actívalo y pulsa la combinación nueva"))
            if dictation.shortcut != .standard && !listening {
                Button {
                    dictation.setShortcut(.standard)
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                }
                .buttonStyle(TXIconButtonStyle(iconSize: 12))
                .help(TXL.t("settings.dictation.shortcut.reset", "Volver a ⌃⌥ Espacio"))
                .accessibilityLabel(TXL.t("settings.dictation.shortcut.reset", "Volver a ⌃⌥ Espacio"))
            }
        }
        .opacity(isEnabled ? 1 : 0.5)
        .onDisappear { stop() }
    }

    private func start() {
        rejected = false
        listening = true
        // The current shortcut would be swallowed by the system before reaching us.
        dictation.suspendHotKey()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == UInt16(kVK_Escape) && event.modifierFlags.intersection([.command, .control, .option]).isEmpty {
                stop()
                return nil
            }
            guard let shortcut = DictationShortcut(event: event) else {
                rejected = true
                NSSound.beep()
                return nil
            }
            stop(resume: false)
            if !dictation.setShortcut(shortcut) {
                rejected = true
                dictation.resumeHotKey()
            }
            return nil
        }
    }

    private func stop(resume: Bool = true) {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard listening else { return }
        listening = false
        if resume { dictation.resumeHotKey() }
    }
}

// MARK: - IA

private struct AISettings: View {
    @ObservedObject private var ai = AIController.shared
    @AppStorage(AIController.summarisesAlwaysKey) private var summarisesAlways = false
    var body: some View {
        SettingsForm {
            SettingsGroup {
                SettingsRow(label: TXL.t("settings.ai.provider", "Proveedor por defecto")) {
                    Picker("", selection: Binding(get: { ai.provider }, set: { ai.provider = $0 })) {
                        Text(verbatim: "Apple Foundation Models").tag(AIProviderKind.appleFoundation)
                        Text(verbatim: "Ollama").tag(AIProviderKind.ollama)
                        Text(verbatim: "LM Studio").tag(AIProviderKind.lmstudio)
                    }
                    .labelsHidden().fixedSize()
                }
                if ai.provider != .appleFoundation, !ai.models.isEmpty {
                    SettingsRow(label: TXL.t("ai.model", "Modelo")) {
                        Picker("", selection: Binding(get: { ai.selectedModel ?? "" }, set: { ai.setModel($0) })) {
                            ForEach(ai.models, id: \.name) { Text($0.title).tag($0.name) }
                        }
                        .labelsHidden().fixedSize()
                    }
                }
                SettingsRow(label: TXL.t("settings.ai.status", "Estado"), help: statusHelp) {
                    switch ai.availability {
                    case .checking: ProgressView().controlSize(.small)
                    case .available: Text(TXL.t("ai.available", "Disponible")).font(TX.Typography.secondary)
                    case .unavailable: Text(TXL.t("ai.unavailable", "No disponible")).font(TX.Typography.secondary).foregroundStyle(TX.Colors.textSecondary)
                    }
                    Button(TXL.t("ai.recheck", "Volver a comprobar")) { ai.check() }.buttonStyle(TXSecondaryButtonStyle(size: .small))
                }
                ProcessingLine(work: .ai, place: ai.place)
                CloudPermissionNotice()
            }
            SettingsGroup(title: TXL.t("ai.summary", "Resumen")) {
                SettingsRow(label: TXL.t("ai.summary.always", "Resumir siempre al terminar"),
                            help: TXL.t("ai.summary.always.help", "Cada transcripción nueva se guarda con su resumen.")) {
                    Toggle("", isOn: $summarisesAlways).toggleStyle(.switch).labelsHidden()
                }
            }
            NotesTemplatesSettings()
        }
        .onAppear { ai.check() }
    }

    private var statusHelp: String? {
        if case .unavailable(let reason) = ai.availability { return reason }
        return nil
    }
}

// MARK: - Automatización (spec 6.22)

private struct AutomationSettings: View {
    @ObservedObject private var folders = WatchedFoldersManager.shared
    @AppStorage(HistoryTools.isOnKey) private var allowsAgents = false
    @State private var selection: URL?

    var body: some View {
        SettingsForm {
            SettingsGroup(title: TXL.t("automation.folders", "Carpetas vigiladas"),
                          footer: TXL.t("automation.folders.note", "Los archivos nuevos se transcriben con el perfil por defecto y aparecen en En proceso. El SRT automático se guarda junto al archivo original.")) {
                if folders.folders.isEmpty {
                    Text(TXL.t("automation.folders.empty", "No hay carpetas vigiladas."))
                        .font(TX.Typography.secondary).foregroundStyle(TX.Colors.textSecondary)
                }
                ForEach(folders.folders, id: \.self) { folder in
                    HStack(spacing: TX.Space.s8) {
                        Image(systemName: "folder").foregroundStyle(TX.Colors.textSecondary).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: TX.Space.s4) {
                            Text(TXFormat.displayPath(folder.path))
                                .font(TX.Typography.technical).lineLimit(1).truncationMode(.middle)
                            Text(state(of: folder))
                                .font(TX.Typography.secondary)
                                .foregroundStyle(FileManager.default.fileExists(atPath: folder.path) ? TX.Colors.textSecondary : TX.Colors.error)
                        }
                        Spacer()
                    }
                    .contentShape(Rectangle())
                    .listRowBackground(selection == folder ? TX.Colors.selectionRow : nil)
                    .onTapGesture { selection = folder }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(selection == folder ? [.isSelected, .isButton] : .isButton)
                    .accessibilityAction { selection = folder }
                }
                HStack(spacing: 0) {
                    Button { addFolder() } label: { Image(systemName: "plus") }
                        .buttonStyle(TXIconButtonStyle(iconSize: 12))
                        .help(TXL.t("automation.folders.add", "Añadir carpeta"))
                        .accessibilityLabel(TXL.t("automation.folders.add", "Añadir carpeta"))
                    Button { if let s = selection { folders.remove(s); selection = nil } } label: { Image(systemName: "minus") }
                        .buttonStyle(TXIconButtonStyle(iconSize: 12))
                        .disabled(selection == nil)
                        .help(TXL.t("automation.folders.remove", "Quitar carpeta"))
                        .accessibilityLabel(TXL.t("automation.folders.remove", "Quitar carpeta"))
                    Spacer()
                    Toggle(TXL.t("automation.autoSRT", "Exportar SRT automáticamente"), isOn: Binding(get: { folders.autoExport }, set: { folders.setAutoExport($0) }))
                        .toggleStyle(.checkbox).font(TX.Typography.secondary)
                }
            }
            NotesDestinationSettings()
            ExportSettings()
            SettingsGroup(title: TXL.t("automation.cli", "Línea de comandos"),
                          footer: TXL.t("automation.cli.note", "tx usa Transcriptor X, que debe estar abierto."), isFolded: true) {
                SettingsRow(label: TXL.t("automation.cli.tool", "Herramienta tx"),
                            help: CLIInstall.isInstalled ? nil : TXL.t("automation.cli.install.help", "Se instala desde el repositorio del proyecto con el script de instalación.")) {
                    Text(CLIInstall.isInstalled ? TXL.f("automation.cli.installed", "Instalada en %@", "~/.local/bin/tx") : TXL.t("cli.notInstalled", "No instalada"))
                        .font(TX.Typography.secondary).foregroundStyle(TX.Colors.textSecondary)
                    if !CLIInstall.isInstalled { CopyCommandButton(command: CLIInstall.installCommand) }
                }
                ForEach([TXL.t("automation.cli.example", "tx transcribe <archivo>"), "tx models", "tx version"], id: \.self) { command in
                    copyLine(command)
                }
            }
            SettingsGroup(
                title: TXL.t("mcp.title", "Agentes (MCP)"),
                footer: TXL.t("mcp.footer", "Un agente como Claude podrá leer y buscar en tu historial, pero no cambiarlo. Si trabaja en la nube, el texto que lea saldrá de tu Mac.")
            ) {
                SettingsRow(label: TXL.t("mcp.toggle", "Dejar que los agentes lean el historial")) {
                    Toggle("", isOn: $allowsAgents).toggleStyle(.switch).labelsHidden()
                }
                if allowsAgents { copyLine("claude mcp add transcriptor -- ~/.local/bin/tx mcp", note: TXL.t("mcp.command", "Para Claude Code. En otros agentes, el comando es «tx mcp».")) }
            }
            SettingsGroup(title: TXL.t("automation.shortcuts", "Atajos y Spotlight")) {
                SettingsRow(label: TXL.t("automation.shortcuts.text", "Transcribir archivo, Obtener la última transcripción y Buscar en el historial están en la app Atajos y en Spotlight.")) {
                    Button(TXL.t("automation.shortcuts.open", "Abrir Atajos")) {
                        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.shortcuts") {
                            NSWorkspace.shared.openApplication(at: url, configuration: .init())
                        }
                    }
                    .buttonStyle(TXSecondaryButtonStyle())
                }
            }
            SettingsGroup(title: TXL.t("automation.links", "Enlaces transcriptorx://"), isFolded: true) {
                copyLine("transcriptorx://transcribe?url=…", note: TXL.t("automation.links.transcribe", "Abre el sheet de enlace con la URL preparada"))
                copyLine("transcriptorx://open", note: TXL.t("automation.links.open", "Muestra la ventana"))
            }
        }
    }

    private func copyLine(_ command: String, note: String? = nil) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: TX.Space.s4) {
                Text(command).font(TX.Typography.technical).textSelection(.enabled)
                if let note { Text(note).font(TX.Typography.secondary).foregroundStyle(TX.Colors.textSecondary) }
            }
            Spacer()
            Button { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(command, forType: .string) } label: {
                Image(systemName: "doc.on.doc")
            }
            .buttonStyle(TXIconButtonStyle(iconSize: 12))
            .help(TXL.t("common.copy", "Copiar"))
            .accessibilityLabel(TXL.f("common.copyItem", "Copiar %@", command))
        }
    }

    private func state(of folder: URL) -> String {
        guard FileManager.default.fileExists(atPath: folder.path) else { return TXL.t("automation.folder.missing", "La carpeta ya no existe") }
        guard FileManager.default.isReadableFile(atPath: folder.path) else { return TXL.t("automation.folder.noAccess", "Sin permiso de acceso · Volver a elegir") }
        return TXL.t("automation.folder.watching", "Vigilando")
    }

    private func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        if panel.runModal() == .OK, let url = panel.url { folders.add(url) }
    }
}

// MARK: - Privacidad (literal content, spec 6.20)

private struct PrivacySettings: View {
    var body: some View {
        SettingsForm {
            SettingsGroup {
                Text(TXL.t("privacy.lead", "Transcriptor X procesa el audio, el texto y la IA en este Mac."))
                    .font(TX.Typography.uiMedium)
                Text(TXL.t("privacy.none", "No hay cuentas, telemetría, analíticas ni configuración remota."))
                Text(TXL.t("privacy.voices", "Las voces que reconoce solo se guardan si lo activas, y se quedan en este Mac"))
            }
            SettingsGroup(title: TXL.t("privacy.connections", "Cuándo se conecta a internet"),
                          footer: TXL.t("privacy.localAI", "Ollama y LM Studio se contactan dentro del Mac. Ollama también tiene modelos en la nube: la app no les envía nada hasta que lo permites.")) {
                Text(TXL.t("privacy.link", "Al descargar un enlace que pegas"))
                Text(TXL.t("privacy.model", "Al descargar un modelo que eliges"))
                Text(TXL.t("privacy.languageModel", "La primera vez que detecta el idioma, para descargar su modelo (Hugging Face)"))
                Text(TXL.t("privacy.speakerModel", "La primera vez que identificas hablantes, para descargar su modelo (Hugging Face)"))
                Text(TXL.t("privacy.cloudAI", "Si permites un modelo de Ollama en la nube, cada vez que le pides algo sobre un texto"))
                Text(TXL.t("privacy.updates", "Una vez al día, para comprobar si hay actualizaciones (Sparkle)"))
            }
        }
    }

}

// MARK: - Actualizaciones (spec 6.27)

private struct UpdatesSettings: View {
    @ObservedObject private var updater = UpdaterModel.shared

    var body: some View {
        SettingsGroup(title: TXL.t("settings.updates", "Actualizaciones")) {
            SettingsRow(label: statusText) {
                Button(TXL.t("updates.checkNow", "Buscar ahora")) { updater.checkForUpdates() }
                    .buttonStyle(TXSecondaryButtonStyle())
                    .disabled(updater.isChecking)
            }
        }
    }

    private var statusText: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        if updater.isChecking { return TXL.t("updates.checking", "Buscando…") }
        if updater.availableVersion != nil { return TXL.t("updates.available", "Versión nueva disponible · Ver novedades") }
        if updater.lastError != nil { return TXL.t("updates.error", "No se pudo comprobar. Revisa la conexión a internet.") }
        if let date = updater.lastCheck {
            let f = RelativeDateTimeFormatter()
            f.locale = TXL.locale
            return TXL.f("updates.upToDate", "Tienes la última versión (%@) · Comprobado %@", version, f.localizedString(for: date, relativeTo: Date()))
        }
        return TXL.f("updates.version", "Versión %@", version)
    }
}
