import AVFoundation
import Combine
import SwiftUI

/// Popover «Grabar» (340 pt, spec 6.7). Sources are exclusive: the recorder captures the
/// microphone or the system audio, one at a time (spec 12.1 #4 validated against the code).
struct RecordPopover: View {
    @ObservedObject private var recording = RecordingController.shared
    @ObservedObject private var recorder = SystemAudioRecorder.shared
    @StateObject private var preview = MicLevelPreview()
    @AppStorage("liveCaptionEnabled") private var captionsEnabled = false

    @State private var apps: [SystemAudioRecorder.SoundSource] = []
    @State private var icons: [String: NSImage] = [:]

    private var source: SystemAudioRecorder.AudioSource { recorder.selectedSource }

    var body: some View {
        VStack(alignment: .leading, spacing: TX.Space.s16) {
            Text(TXL.t("record.popover.title", "Grabar"))
                .txStyle(TX.Typography.sectionTitle)
                .foregroundStyle(TX.Colors.textPrimary)

            VStack(alignment: .leading, spacing: TX.Space.s8) {
                sourceRow(.meeting)
                sourceRow(.microphone)
                sourceRow(.system)
            }

            TXSeparator()

            VStack(alignment: .leading, spacing: TX.Space.s8) {
                option(TXL.t("preset.a11y", "Perfil")) { profilePicker }.help(summary)
                option(TXL.t("record.popover.people", "Personas")) { SpeakerCountPicker(count: $recording.speakerCount) }
                captions
            }

            HStack {
                Spacer()
                Button(TXL.t("record.popover.start", "Empezar a grabar")) { recording.start() }
                    .buttonStyle(TXPrimaryButtonStyle())
                    .fixedSize()
                    .keyboardShortcut(.defaultAction)
                    .disabled(recording.permissionState(for: source) == .denied || recording.isActive)
            }
        }
        .padding(TX.Space.s16)
        .frame(width: 340)
        .onAppear {
            recorder.refreshPermissionStatusPassively()
            updatePreview()
        }
        // The recording takes the microphone as it is, already open.
        .onDisappear { if !recording.isActive { preview.stop() } }
        .txOnChange(of: recorder.selectedSource) { _ in updatePreview() }
        .txOnChange(of: recorder.selectedMicrophone) { _ in updatePreview() }
    }

    private func option(_ title: String, @ViewBuilder control: () -> some View) -> some View {
        HStack(spacing: TX.Space.s8) {
            Text(title).font(TX.Typography.ui).foregroundStyle(TX.Colors.textPrimary).accessibilityHidden(true)
            Spacer(minLength: 0)
            control()
        }
        .frame(minHeight: TX.Size.minHit)
    }

    private var profilePicker: some View {
        Picker("", selection: $recording.presetId) {
            Text(TXL.t("preset.none", "Ninguno")).tag("")
            ForEach(QuickSettingsModel.presetIds, id: \.self) { id in
                Text([QuickSettingsModel.presetTitle(id) ?? id, QuickSettingsModel.presetModelName(id)].compactMap { $0 }.joined(separator: " · ")).tag(id)
            }
        }
        .labelsHidden()
        .fixedSize()
        .accessibilityLabel(TXL.t("record.popover.preset", "Perfil de la transcripción"))
    }

    private var captions: some View {
        let language = QuickSettingsModel.settings(forPreset: recording.presetId).language
        let isAvailable = SpokenLanguages.base(language).map(ModelCatalog.languagesNemotronMultilingual.contains) ?? true
        return option(TXL.t("record.popover.captions", "Subtítulos en pantalla")) {
            Toggle("", isOn: $captionsEnabled).toggleStyle(.switch).controlSize(.small).labelsHidden()
                .disabled(!isAvailable)
                .accessibilityLabel(TXL.t("record.popover.captions", "Subtítulos en pantalla"))
        }
        .help(isAvailable ? "" : TXL.t("record.captions.unavailable", "No disponible en este idioma"))
    }

    /// The sound of the whole Mac or of one app: the notices of the others stay out of the recording.
    private var soundPicker: some View {
        Picker("", selection: $recorder.soundSource) {
            Label(TXL.t("record.source.system.detail", "Todo el sonido del Mac"), systemImage: "speaker.wave.2")
                .tag(SystemAudioRecorder.SoundSource?.none)
            Divider()
            ForEach(apps) { app in
                Label { Text(app.name) } icon: { if let icon = icons[app.id] { Image(nsImage: icon) } }
                    .tag(Optional(app))
            }
        }
        .labelStyle(.titleAndIcon)
        .labelsHidden()
        .controlSize(.small)
        .help(TXL.t("record.app.help", "Con una sola app, los avisos y la música de las demás no se graban"))
        .accessibilityLabel(TXL.t("record.app.a11y", "Qué sonido del Mac se graba"))
        // The apps can be opened and closed with the menu on the screen.
        .task {
            while !Task.isCancelled {
                let open = await SystemAudioRecorder.SoundSource.open(keeping: recorder.soundSource)
                if open != apps {
                    for app in open where icons[app.id] == nil { icons[app.id] = app.icon }
                    apps = open
                }
                if let chosen = recorder.soundSource, !open.contains(chosen) { recorder.soundSource = nil }
                await recorder.prepareSystemSound()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private var summary: String {
        let s = QuickSettingsModel.settings(forPreset: recording.presetId)
        let modelName = ModelCatalog.formattedName(for: s.selectedModelId, showTechnical: TaskModelPreferences.shared.showTechnicalNames)
        return "\(TXFormat.languageName(s.language)) · \(modelName)"
    }

    private func updatePreview() {
        guard !recording.isActive, !recorder.isRecording else { return }
        if source != .system, recording.permissionState(for: .microphone) == .granted {
            preview.start(recorder.microphoneToOpen)
        } else {
            preview.stop()
        }
    }

    private func sourceTitle(for kind: SystemAudioRecorder.AudioSource) -> String {
        switch kind {
        case .microphone: return TXL.t("record.source.mic", "Micrófono")
        case .system: return TXL.t("record.source.system", "Audio del sistema")
        case .meeting: return TXL.t("record.source.meeting.full", "Reunión (sistema + micrófono)")
        }
    }

    @ViewBuilder private var micPicker: some View {
        MicrophonePicker().controlSize(.small)
        if recorder.selectedMicrophone?.isOff == true {
            Text(TXL.t("recording.mic.lid.help", "Con la tapa cerrada, el micrófono del Mac está apagado. Ábrela o elige otro."))
                .font(TX.Typography.secondary)
                .foregroundStyle(TX.Colors.warning)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Source rows

    @ViewBuilder
    private func sourceRow(_ kind: SystemAudioRecorder.AudioSource) -> some View {
        let selected = source == kind
        let permission = recording.permissionState(for: kind)
        let title = sourceTitle(for: kind)
        VStack(alignment: .leading, spacing: 0) {
            Button {
                recorder.selectedSource = kind
            } label: {
                HStack(spacing: TX.Space.s8) {
                    Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                        .font(TX.Typography.icon)
                        .foregroundStyle(selected ? TX.Colors.textPrimary : TX.Colors.textSecondary)
                        .frame(width: 16)
                    Text(title)
                        .font(TX.Typography.uiMedium)
                        .foregroundStyle(TX.Colors.textPrimary)
                    Spacer()
                    if selected, permission == .granted, (kind == .microphone || kind == .meeting), preview.isRunning {
                        RecordingLevel(level: preview.level, height: 14)
                    }
                }
                .frame(minHeight: TX.Size.minHit)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
            .accessibilityAddTraits(selected ? [.isSelected] : [])

            if selected { details(kind, permission: permission).padding(.leading, TX.Space.s24) }
        }
        .accessibilityElement(children: .contain)
    }

    /// What the chosen source records, or the permission it needs.
    private func details(_ kind: SystemAudioRecorder.AudioSource, permission: RecordingController.PermissionState) -> some View {
        VStack(alignment: .leading, spacing: TX.Space.s8) {
            switch permission {
            case .granted:
                if kind == .microphone {
                    micPicker
                } else if kind == .meeting {
                    soundPicker
                    micPicker
                } else {
                    soundPicker
                }
            case .notDetermined:
                if kind == .meeting {
                    Text(TXL.t("permission.meeting.explain", "Para grabar la reunión, macOS te pedirá acceso al micrófono y a la grabación de pantalla. Transcriptor X solo captura audio."))
                        .font(TX.Typography.secondary)
                        .foregroundStyle(TX.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(kind == .microphone
                         ? TXL.t("permission.mic.explain", "Para grabar tu voz, macOS te pedirá acceso al micrófono.")
                         : TXL.t("permission.screen.explain", "Para grabar el sonido del Mac, macOS te pedirá este permiso. Transcriptor X solo captura audio."))
                        .font(TX.Typography.secondary)
                        .foregroundStyle(TX.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button(TXL.t("permission.allow", "Permitir…")) {
                    Task { await recording.requestPermission(for: kind); updatePreview() }
                }
                .buttonStyle(TXSecondaryButtonStyle(size: .small))
            case .denied:
                if kind == .meeting {
                    let micMissing = recording.permissionState(for: .microphone) != .granted
                    let sysMissing = recording.permissionState(for: .system) != .granted
                    if micMissing {
                        Text(TXL.t("permission.meeting.missingMic", "Falta el acceso al micrófono"))
                            .font(TX.Typography.secondary)
                            .foregroundStyle(TX.Colors.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if sysMissing {
                        Text(TXL.t("permission.meeting.missingSystem", "Falta el acceso al audio del sistema"))
                            .font(TX.Typography.secondary)
                            .foregroundStyle(TX.Colors.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    Text(kind == .microphone
                         ? TXL.t("permission.mic.denied", "Sin acceso al micrófono")
                         : TXL.t("permission.screen.denied", "Sin acceso al audio del sistema. Puede que tengas que volver a abrir la app."))
                        .font(TX.Typography.secondary)
                        .foregroundStyle(TX.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button(TXL.t("permission.openSettings", "Abrir Ajustes del Sistema")) {
                    recording.openPrivacySettings(for: kind)
                }
                .buttonStyle(TXBorderlessButtonStyle())
            }
        }
    }
}

/// The microphone of the recordings. The one of the system says which one it is now.
struct MicrophonePicker: View {
    @ObservedObject private var recorder = SystemAudioRecorder.shared

    /// The one that hears when nobody has chosen another.
    private var followed: String? { SystemAudioRecorder.microphone(chosen: nil, among: recorder.availableMicrophones)?.name }

    var body: some View {
        let microphones = recorder.availableMicrophones
        Picker("", selection: Binding(
            get: { microphones.first { $0.uid == recorder.chosenMicrophone }?.uid ?? "" },
            set: { recorder.choose(microphone: $0.nonEmpty) })) {
            Text([TXL.t("settings.dictation.microphone.default", "El del sistema"), followed].compactMap { $0 }.joined(separator: " · ")).tag("")
            Divider()
            ForEach(microphones, id: \.uid) { microphone in
                Text(microphone.isOff ? TXL.f("recording.mic.lid.name", "%@ · tapa cerrada", microphone.name) : microphone.name).tag(microphone.uid)
            }
        }
        .labelsHidden()
        .accessibilityLabel(TXL.t("record.mic.device", "Dispositivo de entrada"))
    }
}

/// Level of the chosen microphone while the popover is open (only with permission already granted).
@MainActor
final class MicLevelPreview: ObservableObject {
    /// Not published: it changes many times a second, and only its bars have to be drawn.
    let level = CurrentValueSubject<Float, Never>(0)
    @Published private(set) var isRunning = false
    private let microphone = SystemAudioRecorder.shared.microphone
    private var opening: Task<Void, Never>?
    private var owner: Int?

    func start(_ device: AudioDeviceID?) {
        run { [weak self, microphone, level] in
            do {
                self?.owner = try await microphone.start(.init(device: device, isPreview: true)) { sound in
                    let new = AudioLevel.value(of: sound)
                    DispatchQueue.main.async { level.send(new) }
                }
                self?.isRunning = true
            } catch is CancellationError {
            } catch {
                AppLogger.shared.logError(error, context: "Level of the microphone", category: .recording)
            }
        }
    }

    func stop() {
        isRunning = false
        run { [weak self, microphone] in
            guard let owner = self?.owner else { return }
            await microphone.stop(owner)
            self?.owner = nil
            self?.level.send(0)
        }
    }

    /// One after another, so that a quick change does not leave the microphone open.
    private func run(_ work: @escaping @MainActor () async -> Void) {
        opening = Task { [opening] in
            await opening?.value
            await work()
        }
    }
}
