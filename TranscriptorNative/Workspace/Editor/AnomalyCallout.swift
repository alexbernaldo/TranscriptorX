import SwiftUI

/// Callout banner showing anomalies in the transcription (spec 7.1).
/// Shown below metadata when text seems lost or the model got stuck.
struct AnomalyCallout: View {
    @ObservedObject var editor: DocumentEditor
    @State private var hasAnnounced = false

    var body: some View {
        if editor.anomalyReport.hasAnomalies && editor.document.anomalyDismissed != true && editor.hasSegments {
            HStack(alignment: .firstTextBaseline, spacing: TX.Space.s8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(TX.Colors.warning)
                    .font(TX.Typography.secondary)
                    .accessibilityHidden(true)
                Text(anomalyText)
                    .font(TX.Typography.secondary)
                    .foregroundStyle(TX.Colors.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                if let place {
                    Button(placeTitle) { editor.goToGap(place) }
                        .buttonStyle(TXBorderlessButtonStyle())
                }
                repeatMenu
                dismissButton
            }
            .padding(.vertical, TX.Space.s4)
            .padding(.horizontal, TX.Space.s8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: TX.Radius.row, style: .continuous)
                    .fill(TX.Colors.warning.opacity(0.10))
            )
            .accessibilityElement(children: .contain)
            .onAppear {
                if !hasAnnounced {
                    hasAnnounced = true
                    AccessibilityAnnouncer.announce(anomalyText)
                }
            }
        }
    }

    /// Where to listen: after an empty stretch, or at the start of the lost speech or of the loop.
    private var place: ClosedRange<TimeInterval>? {
        switch editor.anomalyReport.warning {
        case .emptyStretch(let range): return range.upperBound...range.upperBound
        case .unheardSpeech(let ranges): return ranges.first
        case .loop(let loop): return loop.start...loop.start
        default: return nil
        }
    }

    private var placeTitle: String {
        if case .loop = editor.anomalyReport.warning { return TXL.t("anomaly.goto_loop", "Ir a la frase") }
        return TXL.t("anomaly.goto_gap", "Ir al hueco")
    }

    /// The other models that can hear this language, the most suitable first.
    private var otherModels: [ModelDescriptor] {
        let context = ModelSelection.context(language: editor.document.language, translate: false)
        let models = ModelCatalog.eligible(for: .files, showExperimental: false).filter {
            $0.id != editor.document.modelId && ModelResolver.incompatibility(of: $0, task: .files, in: context) == nil
                && ModelStorageService.shared.isDownloaded($0.id)
        }
        return models.sorted { ($0.id == targetModelId ? 0 : 1, -$0.scales.accuracy) < ($1.id == targetModelId ? 0 : 1, -$1.scales.accuracy) }
    }

    private var repeatMenu: some View {
        Menu(TXL.t("anomaly.repeat", "Repetir con otro modelo")) {
            ForEach(otherModels) { model in
                Button("\(model.displayName) · \(model.engine.badge)") { editor.retranscribe(modelId: model.id) }
            }
            Divider()
            if usedWhisperWithVAD {
                Button(TXL.t("anomaly.check_vad", "Revisar «Saltar silencios»…")) { SettingsNavigator.open(.language) }
            }
            Button(TXL.t("models.manage", "Gestionar modelos…")) { SettingsNavigator.open(.models) }
        }
        .fixedSize()
        .disabled(!hasExistingSourceAudio)
        .help(hasExistingSourceAudio ? "" : TXL.t("anomaly.help.needs_audio", "Necesita el audio original"))
    }

    private var dismissButton: some View {
        Button {
            editor.dismissAnomaly()
        } label: {
            Image(systemName: "xmark")
        }
        .buttonStyle(TXIconButtonStyle(iconSize: 12))
        .accessibilityLabel(TXL.t("anomaly.dismiss.a11y", "Ocultar aviso"))
        .help(TXL.t("anomaly.dismiss.a11y", "Ocultar aviso"))
    }

    private var anomalyText: String {
        guard let warning = editor.anomalyReport.warning else { return "" }
        switch warning {
        case .emptyStretch(let r):
            return TXL.f("anomaly.gap", "Puede que falte texto: no hay nada transcrito entre %@ y %@.",
                         TXFormat.timestamp(r.lowerBound, documentDuration: editor.documentDuration),
                         TXFormat.timestamp(r.upperBound, documentDuration: editor.documentDuration))
        case .unheardSpeech(let ranges):
            let start = TXFormat.timestamp(ranges[0].lowerBound, documentDuration: editor.documentDuration)
            return ranges.count == 1
                ? TXL.f("anomaly.unheard.one", "Hay voz sin transcribir en %@.", start)
                : TXL.f("anomaly.unheard.many", "Hay voz sin transcribir en %d momentos. El primero, en %@.", ranges.count, start)
        case .loop(let loop):
            return TXL.f("anomaly.loop", "«%@» aparece %d veces seguidas en %@, algo típico cuando el modelo se atasca.",
                         loop.phrase, loop.times, TXFormat.timestamp(loop.start, documentDuration: editor.documentDuration))
        case .littleText(let x):
            return TXL.f("anomaly.coverage", "Solo hay texto en el %d %% del audio. Puede que la detección de voz haya quitado partes.",
                         Int(x * 100))
        case .repeatedSentences(let n):
            return TXL.n("anomaly.repetitions",
                         "Hay %d frase repetida varias veces, algo típico cuando el modelo se atasca.",
                         "Hay %d frases repetidas varias veces, algo típico cuando el modelo se atasca.",
                         n)
        }
    }

    private var hasExistingSourceAudio: Bool {
        guard let url = editor.document.sourceURL, url.isFileURL else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    private var canUseParakeet: Bool {
        let doc = editor.document
        let lang = doc.language.lowercased()
        guard ModelCatalog.languagesParakeetV3.contains(lang) else { return false }
        let currentEngine = doc.modelId.flatMap { ModelCatalog.descriptor(id: $0)?.engine } ?? doc.engine.flatMap { ModelEngineKind(rawValue: $0.lowercased()) }
        let isParakeet = currentEngine == .parakeet || doc.modelId?.contains("parakeet") == true
        return !isParakeet
    }

    private var targetModelId: String {
        canUseParakeet ? ModelEngineSettings.fastModelId : "large-v3"
    }

    private var usedWhisperWithVAD: Bool {
        let doc = editor.document
        let isWhisper: Bool
        if let engine = doc.engine {
            isWhisper = engine.lowercased() == "whisper"
        } else if let modelId = doc.modelId, let desc = ModelCatalog.descriptor(id: modelId) {
            isWhisper = desc.engine == .whisper
        } else {
            isWhisper = true
        }
        guard isWhisper else { return false }
        if let job = JobManager.shared.job(doc.id) {
            return job.settings.useVAD
        }
        return DefaultsModel.shared.settings.useVAD
    }
}
