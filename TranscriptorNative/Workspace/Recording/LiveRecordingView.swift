import SwiftUI

/// Vista En vivo (spec 6.9). While recording, Nemotron's text appears here as it is heard
/// (`LiveTranscription`); the final transcription of the whole file runs when the recording stops.
struct LiveRecordingView: View {
    @ObservedObject private var controller = RecordingController.shared
    @ObservedObject private var recorder = SystemAudioRecorder.shared
    @ObservedObject private var live = LiveTranscription.shared
    @ObservedObject private var downloads = ModelDownloadCenter.shared
    @ObservedObject private var prefs = TaskModelPreferences.shared
    @AppStorage("liveCaptionEnabled") private var captionsEnabled = false
    @AppStorage("transcriptSize") private var transcriptSizeRaw = TX.TranscriptSize.normal.rawValue
    @EnvironmentObject var workspace: WorkspaceState

    private var style: TX.TextStyle { (TX.TranscriptSize(rawValue: transcriptSizeRaw) ?? .normal).style }

    var body: some View {
        VStack(spacing: 0) {
            strip
            TXSeparator()
            if controller.isRecording { recordingArea } else { liveText }
        }
        .background(TX.Colors.bgWindow)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(TXL.t("region.live", "Grabación en curso"))
    }

    /// The page to write on, and what is heard beside it. In a narrow window, above it.
    private var recordingArea: some View {
        GeometryReader { geometry in
            let isWide = geometry.size.width >= TX.Size.narrowWorkArea
            let layout = isWide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            layout {
                NotesField(text: $controller.notes, placeholder: TXL.t("notes.own.placeholder", "Escribe aquí tus notas. El resumen las tendrá en cuenta."), isPage: true)
                    .padding(.horizontal, TX.Space.s24)
                    .padding(.vertical, TX.Space.s24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                Rectangle().fill(TX.Colors.separator).frame(width: isWide ? 1 : nil, height: isWide ? nil : 1).accessibilityHidden(true)
                liveText.frame(width: isWide ? geometry.size.width * 0.42 : nil, height: isWide ? nil : geometry.size.height * 0.45)
            }
        }
    }

    private var liveText: some View {
        LiveEdgeScroll {
            VStack(alignment: .leading, spacing: TX.Space.s16) {
                switch controller.phase {
                case .failed(let message):
                    ErrorBlock(title: message,
                               explanation: controller.usesMicrophone
                                       ? TXL.t("recording.failed.mic", "Comprueba que el micrófono está conectado y que la app tiene permiso para usarlo.")
                                       : TXL.t("recording.failed.system", "Comprueba en Ajustes del Sistema que la app puede grabar el sonido del Mac."), details: nil) {
                            Button(TXL.t("recording.again", "Volver a grabar")) { controller.dismissError(); controller.primaryAction() }
                                .buttonStyle(TXSecondaryButtonStyle())
                        if controller.usesMicrophone {
                            Button(TXL.t("recording.chooseMic", "Elegir otro micrófono")) {
                                controller.dismissError()
                                workspace.showRecordPopover = true
                            }
                            .buttonStyle(TXSecondaryButtonStyle())
                        } else {
                            Button(TXL.t("permission.openSettings", "Abrir Ajustes del Sistema")) {
                                controller.openPrivacySettings(for: .system)
                            }
                            .buttonStyle(TXSecondaryButtonStyle())
                        }
                        Button(TXL.t("common.close", "Cerrar")) { controller.dismissError(); workspace.goHome() }
                            .buttonStyle(TXBorderlessButtonStyle())
                    }
                case .idle:
                    TXEmptyState(systemImage: "mic", title: TXL.t("live.idle.title", "No hay ninguna grabación en curso"),
                                 message: TXL.t("live.idle.text", "Pulsa Grabar para empezar.")) {
                        Button(TXL.t("record.button", "Grabar")) { controller.primaryAction() }
                            .buttonStyle(TXPrimaryButtonStyle(size: .large))
                    }
                    .padding(.top, TX.Space.s64)
                default:
                    // Once there is text, it is all that is shown: the rest is in the strip.
                    if live.text.isEmpty {
                        if controller.phase == .processing {
                            Text(TXL.t("live.processing.text", "Preparando la transcripción de la grabación…"))
                                .font(TX.Typography.ui)
                                .foregroundStyle(TX.Colors.textSecondary)
                        } else {
                            liveStatus
                        }
                        WaitingFragments()
                    } else {
                        LiveTurnsView(turns: live.turns, names: live.names, style: style)
                    }
                }
            }
            .frame(maxWidth: style.readingWidth, alignment: .leading)
            .padding(.horizontal, TX.Space.s24)
            .padding(.vertical, TX.Space.s24)
            .frame(maxWidth: .infinity)
        }
    }

    /// What the live text is doing: model in use, loading, or why there is none.
    @ViewBuilder private var liveStatus: some View {
        let modelName = live.modelId.map { ModelCatalog.formattedName(for: $0, showTechnical: prefs.showTechnicalNames) } ?? ""
        switch live.state {
        case .loading:
            Text(TXL.f("live.text.loading", "Cargando %@…", modelName))
                .font(TX.Typography.secondary).foregroundStyle(TX.Colors.textSecondary)
        case .running, .off:
            Text(live.modelId == nil
                 ? TXL.t("live.recording.text", "El texto aparecerá aquí en cuanto detengas la grabación.")
                 : TXL.f("live.text.running", "Texto en vivo con %@.", modelName))
                .font(TX.Typography.secondary).foregroundStyle(TX.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        case .needsDownload(let id):
            HStack(spacing: TX.Space.s8) {
                Text(TXL.f("live.text.needsDownload", "Para ver el texto mientras grabas, descarga %@ (%@).", modelName,
                           ModelStorageService.shared.displaySize(for: id)))
                    .font(TX.Typography.secondary).foregroundStyle(TX.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if case .downloading = downloads.state(for: id) {
                    ProgressView().controlSize(.small)
                } else {
                    Button(TXL.t("model.download", "Descargar")) { downloads.download(id) }
                        .buttonStyle(TXSecondaryButtonStyle())
                }
            }
        case .unavailable(let message), .failed(let message):
            Text(message)
                .font(TX.Typography.secondary).foregroundStyle(TX.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// What is going on at the left, and what can be done at the right. In a narrow window, the names of the buttons give way.
    private var strip: some View {
        HStack(spacing: TX.Space.s8) {
            status
            Spacer(minLength: TX.Space.s8)
            if controller.isRecording {
                ViewThatFits(in: .horizontal) {
                    actions(isShort: false)
                    actions(isShort: true)
                }
                .layoutPriority(1)
            }
        }
        .padding(.horizontal, TX.Space.s16)
        .frame(height: TX.Size.compactBar)
        .background(TX.Colors.bgSurface)
    }

    @ViewBuilder private var status: some View {
        switch controller.phase {
        case .recording, .paused:
            let isPaused = controller.phase == .paused
            Image(systemName: isPaused ? "pause.fill" : "circle.fill")
                .font(.system(size: 8))
                .foregroundStyle(isPaused ? TX.Colors.textSecondary : TX.Colors.record)
                .accessibilityHidden(true)
            RecordingTime { time in
                Text(isPaused ? TXL.f("live.paused", "En pausa · %@", TXFormat.clock(time)) : TXL.f("live.recording", "Grabando · %@", TXFormat.clock(time)))
            }
            .font(TX.Typography.uiMedium.digits)
            .foregroundStyle(TX.Colors.textPrimary)
            .fixedSize()
            if !isPaused { RecordingLevel(height: 16) }
            // Whole or not at all.
            ViewThatFits(in: .horizontal) {
                Text(controller.sourceTitle).font(TX.Typography.secondary).foregroundStyle(TX.Colors.textSecondary).fixedSize()
                Color.clear.frame(width: 0, height: 0)
            }
        case .processing, .starting:
            ProgressView().controlSize(.small).accessibilityHidden(true)
            Text(controller.phase == .starting
                 ? TXL.t("live.starting", "Preparando la captura…")
                 : TXL.t("live.processing", "Procesando la grabación…"))
                .font(TX.Typography.uiMedium)
                .foregroundStyle(TX.Colors.textPrimary)
            Text(controller.sourceTitle).font(TX.Typography.secondary).foregroundStyle(TX.Colors.textSecondary)
        default:
            Text(TXL.t("live.title", "Grabación"))
                .font(TX.Typography.uiMedium)
                .foregroundStyle(TX.Colors.textSecondary)
        }
    }

    private func actions(isShort: Bool) -> some View {
        HStack(spacing: TX.Space.s8) {
            if controller.usesMicrophone { MicrophoneMenu(isShort: isShort) }
            captionsButton
            if controller.phase == .recording { MarkButton(controller: controller, isShort: isShort).buttonStyle(TXIconOrTextStyle(isIcon: isShort)) }
            PauseButton(controller: controller, isShort: isShort).buttonStyle(TXIconOrTextStyle(isIcon: isShort))
            StopButton(controller: controller)
                .keyboardShortcut(".", modifiers: .command)
                .help(TXL.t("recording.stop.help", "Detener ⌘."))
        }
    }

    private var captionsButton: some View {
        let resolution = LiveTranscription.resolution(language: QuickSettingsModel.settings(forPreset: controller.presetId).language)
        let isAvailable = resolution.model != nil || resolution.needsDownload != nil
        let isOn = captionsEnabled && isAvailable
        return Button { captionsEnabled.toggle() } label: { Image(systemName: isOn ? "captions.bubble.fill" : "captions.bubble") }
            .buttonStyle(TXIconButtonStyle(isActive: isOn))
            .disabled(!isAvailable)
            .help(!isAvailable
                  ? TXL.t("record.captions.unavailable", "No disponible en este idioma")
                  : (captionsEnabled ? TXL.t("captions.off.help", "Desactivar subtítulos en pantalla") : TXL.t("captions.on.help", "Activar subtítulos en pantalla")))
            .accessibilityLabel(TXL.t("captions.toggle", "Subtítulos en pantalla"))
            .accessibilityValue(isOn ? TXL.t("a11y.on", "activado") : TXL.t("a11y.off", "desactivado"))
    }
}

/// An icon where there is no room for its name.
private struct TXIconOrTextStyle: ButtonStyle {
    let isIcon: Bool

    func makeBody(configuration: Configuration) -> some View {
        if isIcon { TXIconButtonStyle().makeBody(configuration: configuration) } else { TXSecondaryButtonStyle().makeBody(configuration: configuration) }
    }
}

/// The microphone that hears, to change it without stopping. It also says when nothing arrives.
private struct MicrophoneMenu: View {
    @ObservedObject private var recorder = SystemAudioRecorder.shared
    let isShort: Bool

    var body: some View {
        let isSilent = recorder.isMicrophoneSilent
        Menu {
            MicrophonePicker().pickerStyle(.inline)
        } label: {
            Label {
                Text(isSilent ? SilentMicrophone.title(of: recorder.selectedMicrophone) : recorder.selectedMicrophone?.name ?? TXL.t("record.source.mic", "Micrófono"))
            } icon: {
                Image(systemName: isSilent ? "mic.slash.fill" : "mic")
            }
            .labelStyle(TitleWhenItFits(isShort: isShort))
        }
        .menuStyle(.borderlessButton)
        .tint(isSilent ? TX.Colors.warning : TX.Colors.textPrimary)
        .foregroundStyle(isSilent ? TX.Colors.warning : TX.Colors.textPrimary)
        .fixedSize()
        .help(isSilent ? SilentMicrophone.help(of: recorder.selectedMicrophone) : TXL.t("recording.mic.change", "Cambiar de micrófono sin dejar de grabar"))
        .accessibilityLabel(TXL.t("record.mic.device", "Dispositivo de entrada"))
        .accessibilityValue(recorder.selectedMicrophone?.name ?? "")
    }

    private struct TitleWhenItFits: LabelStyle {
        let isShort: Bool

        func makeBody(configuration: Configuration) -> some View {
            HStack(spacing: TX.Space.s4) {
                configuration.icon
                if !isShort { configuration.title }
            }
        }
    }
}

/// What is heard, with who says it when there is more than one, and a star where each moment was marked.
private struct LiveTurnsView: View {
    let turns: [LiveTurns.Turn]
    let names: [String: String]
    let style: TX.TextStyle

    var body: some View {
        LazyVStack(alignment: .leading, spacing: TX.Space.s16) {
            ForEach(turns) { turn in
                VStack(alignment: .leading, spacing: TX.Space.s4) {
                    if let speaker = turn.speaker {
                        HStack(spacing: TX.Space.s8) {
                            SpeakerMark(index: speaker, size: 8)
                            Text(names["\(speaker)"] ?? TXL.f("speaker.default", "Hablante %d", speaker + 1)).font(TX.Typography.secondaryMedium).foregroundStyle(TX.Colors.textSecondary)
                        }
                    }
                    Self.text(of: turn)
                        .txStyle(style)
                        .foregroundStyle(TX.Colors.textPrimary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .help(TXL.t("live.readOnly", "Podrás editar el texto cuando termine la grabación."))
        .accessibilityLabel(TXL.t("live.text.a11y", "Texto en vivo"))
    }

    private static func text(of turn: LiveTurns.Turn) -> Text {
        var text = Text(verbatim: ""), start = turn.text.startIndex
        for star in turn.stars {
            let end = turn.text.index(turn.text.startIndex, offsetBy: star)
            text = text + Text(turn.text[start..<end]) + Text(" \(Image(systemName: "star.fill"))").foregroundColor(TX.Colors.accentText) + Text(verbatim: star == 0 ? " " : "")
            start = end
        }
        return text + Text(turn.text[start...])
    }
}

/// The recording goes on, but without the voice of who records.
struct SilentMicrophone: View {
    @ObservedObject private var recorder = SystemAudioRecorder.shared

    static func title(of microphone: SystemAudioRecorder.AudioDevice?) -> String {
        microphone?.isOff == true
            ? TXL.t("recording.mic.lid", "Tapa cerrada: el micrófono del Mac está apagado")
            : TXL.t("recording.mic.silent", "No llega sonido del micrófono")
    }

    static func help(of microphone: SystemAudioRecorder.AudioDevice?) -> String {
        microphone?.isOff == true
            ? TXL.t("recording.mic.lid.help", "Con la tapa cerrada, el micrófono del Mac está apagado. Ábrela o elige otro.")
            : TXL.t("recording.mic.silent.help", "Mira si está silenciado, o elige otro micrófono")
    }

    var body: some View {
        Label(Self.title(of: recorder.selectedMicrophone), systemImage: "mic.slash.fill")
            .font(TX.Typography.uiMedium)
            .foregroundStyle(TX.Colors.warning)
            .lineLimit(1)
            .help(Self.help(of: recorder.selectedMicrophone))
    }
}

/// Marks what is being said, to find it later among the favourites.
struct MarkButton: View {
    @ObservedObject var controller: RecordingController
    var isShort = false

    var body: some View {
        Button { controller.mark() } label: {
            HStack(spacing: TX.Space.s4) {
                Image(systemName: controller.marks.isEmpty ? "star" : "star.fill").accessibilityHidden(true)
                if !isShort { Text(TXL.t("recording.mark", "Marcar momento")) }
                if !controller.marks.isEmpty { Text("\(controller.marks.count)").monospacedDigit() }
            }
        }
        .fixedSize()
        .disabled(controller.phase != .recording)
        .help(TXL.t("recording.mark.help", "Marca lo que se está diciendo y lo tendrás en Favoritos ⇧⌘M"))
        .accessibilityLabel(TXL.t("recording.mark", "Marcar momento"))
        .accessibilityValue(TXL.n("recording.marks", "%d momento marcado", "%d momentos marcados", controller.marks.count))
    }
}

struct PauseButton: View {
    @ObservedObject var controller: RecordingController
    var isShort = false

    var body: some View {
        let isPaused = controller.phase == .paused
        let title = isPaused ? TXL.t("recording.resume", "Seguir grabando") : TXL.t("recording.pause", "Pausar")
        Button { isPaused ? controller.resume() : controller.pause() } label: {
            HStack(spacing: TX.Space.s8) {
                Image(systemName: isPaused ? "record.circle" : "pause.fill").accessibilityHidden(true)
                if !isShort { Text(title) }
            }
        }
        .fixedSize()
        .help(title)
        .accessibilityLabel(title)
    }
}

/// The red of the square says what it stops.
struct StopButton: View {
    let controller: RecordingController

    var body: some View {
        Button { controller.stop() } label: {
            HStack(spacing: TX.Space.s8) {
                Image(systemName: "stop.fill").foregroundStyle(TX.Colors.record).accessibilityHidden(true)
                Text(TXL.t("recording.stop", "Detener"))
            }
        }
        .buttonStyle(TXSecondaryButtonStyle())
        .fixedSize()
    }
}
