import SwiftUI
import AppKit

@MainActor
final class OnboardingState: ObservableObject {
    static let shared = OnboardingState()

    enum Step: CaseIterable { case language, welcome, ai, ready }

    /// The step of the AI is only for who can download it.
    static var steps: [Step] { Step.allCases.filter { $0 != .ai || QwenChoice.isPossible } }

    @Published var isShowingWizard: Bool
    @Published var step: Step = .language

    private init() {
        let completed = UserDefaults.standard.bool(forKey: "onboarding.completed")
        // People who already have transcriptions never see the wizard.
        let hasHistory = UserDefaults.standard.bool(forKey: "onboarding.hasHistory")
        isShowingWizard = !completed && !hasHistory
    }

    /// Called once the history is known: existing users skip the wizard.
    func historyLoaded(count: Int) {
        guard isShowingWizard, count > 0 else { return }
        complete()
    }

    func complete() {
        UserDefaults.standard.set(true, forKey: "onboarding.completed")
        isShowingWizard = false
        WorkspaceState.shared.columnVisibility = .all
    }
}

private extension OnboardingState.Step {
    var position: Int { Self.allCases.firstIndex(of: self) ?? 0 }
}

/// First launch (spec 6.1) inside the main window: the language, the model and where to start. Asks for no
/// permission. FFmpeg and yt-dlp are asked for when a file or a link needs them.
struct WizardView: View {
    @EnvironmentObject private var localization: LocalizationManager
    @ObservedObject private var state = OnboardingState.shared
    @ObservedObject private var downloads = ModelDownloadCenter.shared
    @ObservedObject private var storage = ModelStorageService.shared
    @ObservedObject private var prefs = TaskModelPreferences.shared
    @ObservedObject private var qwen = QwenDownload.shared
    @State private var isPreparingSample = false
    @State private var sampleFailed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: TX.Space.s24)
            switch state.step {
            case .language: language
            case .welcome: welcome
            case .ai: ai
            case .ready: ready
            }
            buttons
                .padding(.top, TX.Space.s32)
            Spacer(minLength: TX.Space.s24)
        }
        .frame(maxWidth: 560)
        .padding(.horizontal, TX.Space.s32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onKeyDown(active: state.step != .language) { event in
            guard event.keyCode == 33, event.txModifiers == .command else { return false }   // ⌘[
            back()
            return true
        }
    }

    private func back() { state.step = OnboardingState.steps.last { $0.position < state.step.position } ?? .language }
    private func goOn() { state.step = OnboardingState.steps.first { $0.position > state.step.position } ?? .ready }

    /// The chosen one, or what «Automático» uses.
    private var model: ModelDescriptor? {
        if case .model(let id) = prefs.filesAssignment { return ModelCatalog.descriptor(id: id) }
        return prefs.automaticModel(for: .files)
    }

    private var isDownloaded: Bool { model.map { storage.isDownloaded($0.id) } ?? false }

    // MARK: Steps

    private var language: some View {
        VStack(alignment: .leading, spacing: TX.Space.s24) {
            WelcomeSymbol()
            VStack(alignment: .leading, spacing: TX.Space.s16) {
                Text(TXL.t("wizard.language.title", "Elige tu idioma"))
                    .txStyle(TX.Typography.display)
                    .foregroundStyle(TX.Colors.textPrimary)
                Text(TXL.t("wizard.language.text", "Es el idioma de la app. Puedes cambiarlo cuando quieras en Ajustes."))
                    .txStyle(TX.Typography.ui)
                    .foregroundStyle(TX.Colors.textSecondary)
            }
            VStack(spacing: TX.Space.s8) {
                ForEach(AppLanguage.supportedInterfaceLanguages) { choice in
                    TXChoiceRow(isSelected: localization.appLanguage == choice, action: { localization.setLanguage(choice) }) {
                        Text(choice.displayName).font(TX.Typography.uiMedium).foregroundStyle(TX.Colors.textPrimary)
                    }
                }
            }
        }
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: TX.Space.s24) {
            VStack(alignment: .leading, spacing: TX.Space.s16) {
                Text(TXL.t("wizard.welcome.title", "Transcribe audio y vídeo en este Mac"))
                    .txStyle(TX.Typography.display)
                    .foregroundStyle(TX.Colors.textPrimary)
                Text(TXL.t("wizard.welcome.text", "Todo el procesamiento ocurre en tu Mac. No hay cuentas, telemetría ni analíticas. La app solo se conecta a internet cuando descargas un enlace o un modelo, y una vez al día para buscar actualizaciones."))
                    .txStyle(TX.Typography.ui)
                    .foregroundStyle(TX.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            TXSeparator()
            if prefs.isSimple {
                SimpleModelList(assignment: $prefs.filesAssignment) { model in
                    Text(storage.isDownloaded(model.id) ? TXL.t("models.downloaded", "Descargado") : storage.downloadSize(of: model.id))
                        .font(TX.Typography.secondary.digits).foregroundStyle(TX.Colors.textSecondary)
                }
            } else {
                HStack(spacing: TX.Space.s8) {
                    VStack(alignment: .leading, spacing: TX.Space.s4) {
                        Text(prefs.filesAssignment == .automatic
                            ? TXL.t("wizard.model.automatic", "Modelo automático, el recomendado") : TXL.f("wizard.model.chosen", "Modelo %@", model?.displayName ?? ""))
                            .font(TX.Typography.uiMedium)
                            .foregroundStyle(TX.Colors.textPrimary)
                        Text(modelNote)
                            .font(TX.Typography.secondary.digits)
                            .foregroundStyle(TX.Colors.textSecondary)
                    }
                    .accessibilityElement(children: .combine)
                    Spacer(minLength: TX.Space.s16)
                    ModelPickerView(task: .files, showsManage: false, title: TXL.t("wizard.model.other", "Elegir otro"), assignment: $prefs.filesAssignment)
                }
            }
        }
    }

    private var ai: some View {
        VStack(alignment: .leading, spacing: TX.Space.s24) {
            Text(TXL.t("ai.qwen.wizard.title", "Resúmenes y preguntas con una IA en tu Mac"))
                .txStyle(TX.Typography.display)
                .foregroundStyle(TX.Colors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            QwenPresentation()
            Text(TXL.t("ai.qwen.wizard.later", "Puedes descargarla o borrarla cuando quieras en Ajustes › IA."))
                .font(TX.Typography.secondary)
                .foregroundStyle(TX.Colors.textSecondary)
        }
    }

    private var modelNote: String {
        guard let model else { return "" }
        let name = prefs.filesAssignment == .automatic ? TXL.f("wizard.model.uses", "Ahora usa %@.", model.displayName) + " " : ""
        return name + (isDownloaded
            ? TXL.t("wizard.model.present", "Ya está en este Mac.")
            : TXL.f("wizard.model.once", "Se descarga una sola vez: %@.", storage.downloadSize(of: model.id)))
    }

    private var ready: some View {
        VStack(alignment: .leading, spacing: TX.Space.s24) {
            Text(TXL.t("wizard.start.title", "¿Por dónde empiezas?"))
                .txStyle(TX.Typography.display)
                .foregroundStyle(TX.Colors.textPrimary)
            download
            if qwen.isRunning { QwenDownloadLine(state: qwen.state) }
            VStack(spacing: 0) {
                start("waveform", TXL.t("wizard.start.file", "Transcribir un archivo"), TXL.t("wizard.start.file.text", "Audio o vídeo de tu Mac. También puedes arrastrarlo a la ventana.")) {
                    ImportActions.chooseFiles()
                }
                TXSeparator()
                start("person.2", TXL.t("wizard.start.meeting", "Grabar una reunión"), TXL.t("wizard.start.meeting.text", "Tu voz y la de los demás, en Zoom, Meet, Teams o cualquier otra app.")) {
                    SystemAudioRecorder.shared.selectedSource = .meeting
                    WorkspaceState.shared.sheet = .recordOptions
                }
                TXSeparator()
                start("keyboard", TXL.t("wizard.start.dictation", "Dictar en cualquier app"), TXL.t("wizard.start.dictation.text", "Con un atajo de teclado. El texto aparece donde está el cursor.")) {
                    SettingsNavigator.open(.dictation)
                }
            }
            VStack(alignment: .leading, spacing: TX.Space.s8) {
                Button(TXL.t("wizard.sample", "Ver un ejemplo")) { trySample() }
                    .buttonStyle(TXSecondaryButtonStyle())
                    .disabled(isPreparingSample)
                Text(sampleFailed
                    ? TXL.t("wizard.sample.failed", "No se pudo crear el ejemplo. Prueba con un archivo tuyo.")
                    : TXL.t("wizard.sample.note", "Una reunión corta ya transcrita, con su resumen."))
                    .font(TX.Typography.secondary)
                    .foregroundStyle(sampleFailed ? TX.Colors.error : TX.Colors.textSecondary)
            }
        }
    }

    /// The download goes on while the person starts: what they add waits for it.
    @ViewBuilder private var download: some View {
        if let model {
            switch downloads.state(for: model.id) {
            case .downloading(let received, let total):
                VStack(alignment: .leading, spacing: TX.Space.s8) {
                    Text(total > 0
                        ? TXL.f("wizard.model.progress", "Descargando %@: %@ de %@", model.displayName, TXFormat.bytes(received), TXFormat.bytes(total))
                        : TXL.t("wizard.model.starting", "Iniciando la descarga…"))
                        .font(TX.Typography.secondary.digits)
                        .foregroundStyle(TX.Colors.textSecondary)
                    TXProgressLine(kind: total > 0 ? .determinate(Double(received) / Double(total)) : .indeterminate)
                    Text(TXL.t("wizard.model.waits", "Puedes añadir archivos ya: empezarán cuando termine."))
                        .font(TX.Typography.secondary)
                        .foregroundStyle(TX.Colors.textSecondary)
                }
            case .failed(let message):
                HStack(spacing: TX.Space.s8) {
                    Text(TXL.f("model.downloadFailed.title", "No se pudo descargar %@", model.displayName) + " · " + message)
                        .font(TX.Typography.secondary).foregroundStyle(TX.Colors.error)
                        .fixedSize(horizontal: false, vertical: true)
                    Button(TXL.t("common.retry", "Reintentar")) { downloads.download(model.id) }
                        .buttonStyle(TXSecondaryButtonStyle(size: .small))
                }
            case .pending, nil:
                EmptyView()
            }
        }
    }

    private func start(_ icon: String, _ title: String, _ text: String, action: @escaping () -> Void) -> some View {
        Button {
            state.complete()
            action()
        } label: {
            HStack(spacing: TX.Space.s8) {
                Image(systemName: icon).font(TX.Typography.icon).foregroundStyle(TX.Colors.textSecondary).frame(width: 24).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: TX.Space.s4) {
                    Text(title).font(TX.Typography.uiMedium).foregroundStyle(TX.Colors.textPrimary)
                    Text(text).font(TX.Typography.secondary).foregroundStyle(TX.Colors.textSecondary)
                }
                Spacer(minLength: TX.Space.s8)
                Image(systemName: "chevron.right").font(TX.Typography.meta).foregroundStyle(TX.Colors.textTertiary).accessibilityHidden(true)
            }
            .padding(.vertical, TX.Space.s16)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: Buttons

    private var buttons: some View {
        HStack(spacing: TX.Space.s8) {
            Spacer()
            switch state.step {
            case .language:
                Button(TXL.t("common.continue", "Continuar")) {
                    localization.setLanguage(localization.appLanguage)
                    state.step = .welcome
                }
                .buttonStyle(TXPrimaryButtonStyle(size: .large))
                .keyboardShortcut(.defaultAction)
            case .welcome:
                backButton
                if isDownloaded {
                    Button(TXL.t("common.continue", "Continuar"), action: goOn)
                        .buttonStyle(TXPrimaryButtonStyle(size: .large))
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button(TXL.t("wizard.model.later", "Descargar más tarde"), action: goOn)
                        .buttonStyle(TXSecondaryButtonStyle(size: .large))
                    Button(TXL.t("wizard.model.download", "Descargar y continuar")) {
                        if let model { downloads.download(model.id) }
                        goOn()
                    }
                    .buttonStyle(TXPrimaryButtonStyle(size: .large))
                    .keyboardShortcut(.defaultAction)
                }
            case .ai:
                backButton
                Button(TXL.t("ai.qwen.notNow", "Ahora no")) { QwenChoice.notNow(); goOn() }
                    .buttonStyle(TXSecondaryButtonStyle(size: .large))
                if AppleFoundationClient.isReady {
                    Button(TXL.t("ai.qwen.useApple", "Usar Apple Intelligence")) { QwenChoice.useApple(); goOn() }
                        .buttonStyle(TXSecondaryButtonStyle(size: .large))
                }
                Button(TXL.t("model.download", "Descargar")) { goOn(); QwenChoice.download() }
                    .buttonStyle(TXPrimaryButtonStyle(size: .large))
            case .ready:
                backButton
                Button(TXL.t("wizard.finish", "Ir a la app")) { state.complete() }
                    .buttonStyle(TXPrimaryButtonStyle(size: .large))
                    .keyboardShortcut(.defaultAction)
            }
        }
    }

    private var backButton: some View {
        Button(TXL.t("common.back", "Atrás"), action: back)
            .buttonStyle(TXSecondaryButtonStyle(size: .large))
            .help(TXL.t("common.back.help", "Atrás ⌘["))
    }

    private func trySample() {
        isPreparingSample = true
        sampleFailed = false
        Task {
            defer { isPreparingSample = false }
            do {
                try await SampleAudio.open()
                state.complete()
            } catch {
                AppLogger.shared.logError(error, context: "Sample audio failed", category: .app)
                sampleFailed = true
            }
        }
    }
}

// MARK: - Tools list (Diagnóstico)

struct ToolsList: View {
    var showsInstall: Bool
    @ObservedObject private var tools = ToolsCheck.shared
    @StateObject private var installer = DependencyManager()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(ToolsCheck.Tool.allCases) { tool in
                row(tool)
                if tool != ToolsCheck.Tool.allCases.last { TXSeparator() }
            }
            if installer.isInstalling {
                VStack(alignment: .leading, spacing: TX.Space.s8) {
                    Text(TXL.t("tools.installing", "Instalando FFmpeg…")).font(TX.Typography.secondary).foregroundStyle(TX.Colors.textSecondary)
                    TXProgressLine(kind: .indeterminate)
                }
                .padding(.top, TX.Space.s16)
            } else if let failure = installer.failure {
                Text(failure).font(TX.Typography.secondary).foregroundStyle(TX.Colors.error).padding(.top, TX.Space.s16)
            }
        }
    }

    private func row(_ tool: ToolsCheck.Tool) -> some View {
        HStack(spacing: TX.Space.s8) {
            statusIcon(tool).frame(width: 18)
            VStack(alignment: .leading, spacing: TX.Space.s4) {
                Text(tool.name).font(TX.Typography.uiMedium).foregroundStyle(TX.Colors.textPrimary)
                Text(tool.purpose).font(TX.Typography.secondary).foregroundStyle(TX.Colors.textSecondary)
            }
            Spacer()
            switch tools.status(tool) {
            case .found(let version):
                Text(version ?? TXL.t("tools.found", "Encontrado"))
                    .font(TX.Typography.technical)
                    .foregroundStyle(TX.Colors.textSecondary)
                    .lineLimit(1)
            case .missing:
                Text(TXL.t("tools.notFound", "No encontrado")).font(TX.Typography.secondary).foregroundStyle(TX.Colors.textSecondary)
                CopyCommandButton(command: tool.installCommand)
                if tool == .homebrew {
                    Link(TXL.t("tools.brew.instructions", "Ver instrucciones en brew.sh"), destination: URL(string: "https://brew.sh")!)
                        .font(TX.Typography.secondary)
                }
                if showsInstall, tool.canInstallInApp {
                    Button(TXL.t("tools.install", "Instalar")) {
                        Task { await installer.installFFmpeg(); tools.check() }
                    }
                    .buttonStyle(TXBorderlessButtonStyle())
                    .disabled(installer.isInstalling)
                    .help(TXL.t("tools.install.help", "Instala FFmpeg con Homebrew, desde la app"))
                }
            case .checking:
                EmptyView()
            case .failed(let details):
                Text(TXL.t("tools.error", "Error al comprobar")).font(TX.Typography.secondary).foregroundStyle(TX.Colors.error)
                    .help(details)
            }
        }
        .frame(minHeight: 56)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private func statusIcon(_ tool: ToolsCheck.Tool) -> some View {
        switch tools.status(tool) {
        case .checking: ProgressView().controlSize(.small)
        case .found: Image(systemName: "checkmark.circle.fill").foregroundStyle(TX.Colors.success).accessibilityLabel(TXL.t("tools.found", "Encontrado"))
        case .missing: Image(systemName: "circle").foregroundStyle(TX.Colors.warning).accessibilityLabel(TXL.t("tools.notFound", "No encontrado"))
        case .failed: Image(systemName: "xmark.octagon").foregroundStyle(TX.Colors.error).accessibilityLabel(TXL.t("tools.error", "Error al comprobar"))
        }
    }
}

// MARK: - Diagnóstico (spec 6.27): 560 pt sheet, nothing is sent

struct DiagnosticsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var tools = ToolsCheck.shared
    @ObservedObject private var jobs = JobManager.shared

    var body: some View {
        VStack(alignment: .leading, spacing: TX.Space.s16) {
            Text(TXL.t("diagnostics.title", "Diagnóstico"))
                .txStyle(TX.Typography.sectionTitle)
            ToolsList(showsInstall: true)
            TXSeparator()
            VStack(alignment: .leading, spacing: TX.Space.s8) {
                info(TXL.t("diagnostics.cli", "Herramienta tx"), CLIInstall.isInstalled ? TXFormat.displayPath(CLIInstall.path) : TXL.t("cli.notInstalled", "No instalada"))
                info(TXL.t("diagnostics.model", "Modelo en memoria"), jobs.modelInUse.map { ModelCatalog.formattedName(for: $0, showTechnical: true) } ?? TXL.t("diagnostics.noModel", "Ninguno"))
                info("macOS", AppLogger.macOSVersion)
            }
            HStack {
                Button(TXL.t("tools.recheck", "Comprobar de nuevo")) { tools.check() }
                    .buttonStyle(TXBorderlessButtonStyle())
                    .keyboardShortcut("r")
                Spacer()
                CopyButton(title: TXL.t("diagnostics.copy", "Copiar informe")) { tools.report() }
                    .buttonStyle(TXSecondaryButtonStyle())
                Button(TXL.t("common.done", "Hecho")) { dismiss() }
                    .buttonStyle(TXPrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(TX.Space.s24)
        .frame(width: 560)
        .onAppear { tools.check() }
    }

    private func info(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).font(TX.Typography.secondary).foregroundStyle(TX.Colors.textSecondary)
            Spacer()
            Text(value).font(TX.Typography.technical).foregroundStyle(TX.Colors.textPrimary).lineLimit(1).truncationMode(.middle)
        }
    }
}

// MARK: - Accessibility permission (spec 8.5): explained in the window, macOS shows its own dialog

struct AccessibilityPermissionSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: TX.Space.s16) {
            Text(TXL.t("ax.title", "Permiso para pegar"))
                .txStyle(TX.Typography.sectionTitle)
            Text(TXL.t("ax.text", "Para pegar lo que dictas en otras apps, macOS necesita que actives Transcriptor X en Accesibilidad."))
                .font(TX.Typography.ui)
                .foregroundStyle(TX.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button(TXL.t("common.cancel", "Cancelar")) { dismiss() }
                    .buttonStyle(TXSecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button(TXL.t("permission.openSettings", "Abrir Ajustes del Sistema")) {
                    DictationManager.shared.promptAccessibilityIfNeeded()
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                        NSWorkspace.shared.open(url)
                    }
                    dismiss()
                }
                .buttonStyle(TXPrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(TX.Space.s24)
        .frame(width: 520)
    }
}
