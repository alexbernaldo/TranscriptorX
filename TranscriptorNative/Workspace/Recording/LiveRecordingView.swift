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
            LiveEdgeScroll {
                VStack(alignment: .leading, spacing: 16) {
                    switch controller.phase {
                    case .failed(let message):
                        ErrorBlock(title: TXL.t("recording.interrupted.title", "La grabación se ha interrumpido"),
                                   explanation: message, details: nil) {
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
                        .padding(.top, 80)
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
                            ProcessingLine(work: .recording)
                        } else {
                            Text(live.text)
                                .txStyle(style)
                                .foregroundStyle(TX.Colors.textPrimary)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                                .help(TXL.t("live.readOnly", "Podrás editar el texto cuando termine la grabación."))
                                .accessibilityLabel(TXL.t("live.text.a11y", "Texto en vivo"))
                                .accessibilityValue(live.text)
                        }
                    }
                }
                .frame(maxWidth: style.readingWidth, alignment: .leading)
                .padding(.horizontal, TX.Space.s32)
                .padding(.vertical, TX.Space.s24)
                .frame(maxWidth: .infinity)
            }
            if controller.phase == .recording {
                TXSeparator()
                NotesField(text: $controller.notes, placeholder: TXL.t("notes.own.placeholder", "Tus notas: lo que apuntes aquí guía los apuntes de la IA"))
                    .frame(height: 120)
                    .padding(TX.Space.s16)
            }
        }
        .background(TX.Colors.bgWindow)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(TXL.t("region.live", "Grabación en curso"))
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
                 : TXL.f("live.text.running", "Texto en vivo con %@. La transcripción final se hace al detener.", modelName))
                .font(TX.Typography.secondary).foregroundStyle(TX.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        case .needsDownload(let id):
            HStack(spacing: 8) {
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

    /// 44 pt strip on bg.surface: dot, «Grabando · 12:04», source, captions button, «Detener».
    private var strip: some View {
        HStack(spacing: 12) {
            if controller.phase == .recording {
                Circle().fill(TX.Colors.record).frame(width: 8, height: 8).accessibilityHidden(true)
                RecordingTime { Text(TXL.f("live.recording", "Grabando · %@", TXFormat.clock($0))) }
                    .font(TX.Typography.uiMedium.digits)
                    .foregroundStyle(TX.Colors.textPrimary)
                RecordingLevel(height: 14)
            } else if controller.phase == .processing || controller.phase == .starting {
                ProgressView().controlSize(.small).accessibilityHidden(true)
                Text(controller.phase == .starting
                     ? TXL.t("live.starting", "Preparando la captura…")
                     : TXL.t("live.processing", "Procesando la grabación…"))
                    .font(TX.Typography.uiMedium)
                    .foregroundStyle(TX.Colors.textPrimary)
            } else {
                Text(TXL.t("live.title", "Grabación"))
                    .font(TX.Typography.uiMedium)
                    .foregroundStyle(TX.Colors.textSecondary)
            }
            TXChip(text: controller.sourceTitle)
            if let id = live.modelId, live.state == .running || live.state == .loading {
                ModelInUseChip(modelId: id)
            }
            Spacer()
            if controller.phase == .recording, SystemAudioRecorder.shared.selectedSource == .meeting {
                MeetingNoticeMenu(isShort: true).buttonStyle(TXIconButtonStyle())
            }
            let s = QuickSettingsModel.settings(forPreset: controller.presetId)
            let liveResolution = LiveTranscription.resolution(language: s.language)
            let captionsAvailable = liveResolution.model != nil || liveResolution.needsDownload != nil

            Button { captionsEnabled.toggle() } label: {
                Image(systemName: (captionsEnabled && captionsAvailable) ? "captions.bubble.fill" : "captions.bubble")
            }
            .buttonStyle(TXIconButtonStyle(isActive: captionsEnabled && captionsAvailable))
            .disabled(!captionsAvailable)
            .help(!captionsAvailable
                  ? TXL.t("record.captions.unavailable", "No disponible en este idioma")
                  : (captionsEnabled ? TXL.t("captions.off.help", "Desactivar subtítulos en pantalla") : TXL.t("captions.on.help", "Activar subtítulos en pantalla")))
            .accessibilityLabel(TXL.t("captions.toggle", "Subtítulos en pantalla"))
            .accessibilityValue((captionsEnabled && captionsAvailable) ? TXL.t("a11y.on", "activado") : TXL.t("a11y.off", "desactivado"))
            if controller.phase == .recording {
                Button(TXL.t("recording.stop", "Detener")) { controller.stop() }
                    .buttonStyle(RecordStopButtonStyle())
                    .keyboardShortcut(".", modifiers: .command)
                    .help(TXL.t("recording.stop.help", "Detener ⌘."))
            }
        }
        .padding(.horizontal, TX.Space.s16)
        .frame(height: 44)
        .background(TX.Colors.bgSurface)
    }
}

/// «Detener»: secondary button with a record-coloured border.
struct RecordStopButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(TX.Typography.uiMedium)
            .foregroundStyle(TX.Colors.textPrimary)
            .padding(.horizontal, 14)
            .frame(height: TX.Size.control)
            .background(RoundedRectangle(cornerRadius: TX.Radius.control, style: .continuous)
                .fill(configuration.isPressed ? TX.Colors.bgPressed : TX.Colors.bgControl))
            .overlay(RoundedRectangle(cornerRadius: TX.Radius.control, style: .continuous)
                .strokeBorder(TX.Colors.record, lineWidth: 1))
    }
}
