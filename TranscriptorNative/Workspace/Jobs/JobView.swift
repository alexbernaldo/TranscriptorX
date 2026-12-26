import SwiftUI
import AppKit

/// Trabajo en proceso (spec 6.6): what it is doing, and below the text the engine has produced so far,
/// in the same place where the document will show it.
struct JobView: View {
    let job: TranscriptionJob
    @EnvironmentObject var workspace: WorkspaceState
    @ObservedObject private var downloads = ModelDownloadCenter.shared
    @AppStorage("transcriptSize") private var transcriptSizeRaw = TX.TranscriptSize.normal.rawValue
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showsSteps = false

    private var style: TX.TextStyle { (TX.TranscriptSize(rawValue: transcriptSizeRaw) ?? .normal).style }
    private var hasText: Bool { !job.streamSegments.isEmpty }

    var body: some View {
        Group {
            if hasText {
                VStack(spacing: 0) {
                    column(state)
                    LiveEdgeScroll { column(StreamedText(job: job, style: style).padding(.bottom, TX.Space.s48)) }
                }
            } else {
                ScrollView { column(state) }
            }
        }
        .background(TX.Colors.bgWindow)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(TXL.t("region.job", "Trabajo en proceso"))
    }

    private func column(_ content: some View) -> some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, TX.Space.s32)
            .frame(maxWidth: style.columnWidth())
            .frame(maxWidth: .infinity)
    }

    private var state: some View {
        let presentation = JobPresentation(job)
        return VStack(alignment: .leading, spacing: TX.Space.s16) {
            header(presentation)
            if job.status == .failed { JobErrorPanel(job: job) }
            if job.status == .waitingModel { waitingModelPanel }
            if job.status == .queued {
                Text(presentation.statusLine).font(TX.Typography.ui).foregroundStyle(TX.Colors.textSecondary)
                TXProgressLine(kind: .waiting)
            }
            if job.status == .processing {
                if hasText { progress(presentation) }
                if !hasText || showsSteps { steps(presentation) }
            }
        }
        .padding(.top, TX.Space.s24)
        .padding(.bottom, TX.Space.s16)
    }

    // MARK: Header

    private func header(_ presentation: JobPresentation) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: TX.Space.s8) {
                Text(presentation.title)
                    .txStyle(TX.Typography.documentTitle)
                    .foregroundStyle(TX.Colors.textPrimary)
                    .lineLimit(2)
                if let tag = presentation.tag, job.status != .processing { TXStatusTag(text: tag.0, kind: tag.1) }
                Spacer(minLength: TX.Space.s16)
                actions
            }
            Text(summary)
                .font(TX.Typography.meta)
                .foregroundStyle(TX.Colors.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(([origin] + settings).joined(separator: "\n"))
            if job.urlMethod != .subtitles { ProcessingLine(work: .transcription) }
        }
    }

    private var origin: String {
        if case .url(let link) = job.source { return link }
        return TXFormat.displayPath(job.fileURL.path)
    }

    private var settings: [String] {
        if job.urlMethod == .subtitles { return [TXL.t("link.method.subtitles.tag", "Subtítulos de YouTube")] }
        return QuickSettingsModel.summaryTags(for: job.settings, presetName: job.presetName)
    }

    /// «Grabaciones · Rápido · Español»: the title is already the name of the file.
    private var summary: String {
        var parts: [String] = []
        if case .url(let link) = job.source {
            parts.append(URL(string: link)?.host() ?? link)
        } else {
            parts.append(job.fileURL.deletingLastPathComponent().lastPathComponent)
        }
        if job.urlMethod == .subtitles { return (parts + settings).joined(separator: " · ") }
        parts.append(ModelCatalog.formattedName(for: job.settings.selectedModelId, showTechnical: TaskModelPreferences.shared.showTechnicalNames))
        parts.append(job.languageNotice ?? TXFormat.languageName(job.settings.language))
        return parts.joined(separator: " · ")
    }

    // MARK: Progress

    /// One line while the text arrives; a click shows all the steps.
    private func progress(_ presentation: JobPresentation) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { showsSteps.toggle() } label: {
                HStack(spacing: 6) {
                    Text(presentation.phaseWithTimeLeft)
                        .font(TX.Typography.uiMedium.digits)
                        .foregroundStyle(TX.Colors.textPrimary)
                        .contentTransition(.numericText())
                        .animation(reduceMotion ? nil : TX.Motion.enter(0.2), value: job.progress)
                    Image(systemName: "chevron.right")
                        .font(TX.Typography.meta)
                        .foregroundStyle(TX.Colors.textTertiary)
                        .rotationEffect(.degrees(showsSteps ? 90 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(TXL.t("job.steps.help", "Ver todos los pasos. Podrás editar el texto cuando termine."))
            .accessibilityValue(presentation.accessibilityValue ?? "")
            if let kind = presentation.progress { TXProgressLine(kind: kind) }
        }
    }

    private func steps(_ presentation: JobPresentation) -> some View {
        let steps = JobStep.steps(for: job)
        let current = JobStep.current(for: job).flatMap { steps.firstIndex(of: $0) } ?? 0
        return VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Group {
                        if index < current {
                            Image(systemName: "checkmark").foregroundStyle(TX.Colors.textSecondary)
                        } else if index == current {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "circle").foregroundStyle(TX.Colors.textTertiary)
                        }
                    }
                    .font(TX.Typography.secondary)
                    .frame(width: 16)
                    .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(index == current ? presentation.phaseText : step.title)
                            .font(index == current ? TX.Typography.uiMedium.digits : TX.Typography.ui)
                            .foregroundStyle(index == current ? TX.Colors.textPrimary : TX.Colors.textSecondary)
                        if index == current, !hasText, let kind = presentation.progress {
                            TXProgressLine(kind: kind).frame(maxWidth: 320)
                        }
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityValue(index < current ? TXL.t("job.step.done", "hecho")
                    : (index == current ? TXL.t("job.step.current", "en curso") : TXL.t("job.step.pending", "pendiente")))
            }
        }
    }

    // MARK: Waiting for a model

    @ViewBuilder private var waitingModelPanel: some View {
        let modelId = job.settings.selectedModelId
        let desc = ModelCatalog.descriptor(id: modelId)
        let modelDisplayName = desc?.displayName ?? modelId
        let technicalName = modelId

        VStack(alignment: .leading, spacing: 8) {
            switch downloads.state(for: modelId) {
            case .downloading(let received, let total):
                Text(total > 0
                     ? TXL.f("model.downloading.bytes", "Descargando %@ · %@ de %@", modelDisplayName, TXFormat.bytes(received), TXFormat.bytes(total))
                     : TXL.f("model.downloading", "Descargando %@…", modelDisplayName))
                    .font(TX.Typography.ui.digits)
                    .foregroundStyle(TX.Colors.textPrimary)
                    .help(technicalName)
                TXProgressLine(kind: total > 0 ? .determinate(Double(received) / Double(total)) : .indeterminate)
                    .frame(maxWidth: 320)
                Button(TXL.t("model.cancelDownload", "Cancelar descarga")) { downloads.cancel(modelId) }
                    .buttonStyle(TXBorderlessButtonStyle())
            case .pending:
                Text(TXL.f("model.pending", "%@ espera su turno para descargarse", modelDisplayName))
                    .font(TX.Typography.ui).foregroundStyle(TX.Colors.textSecondary)
                    .help(technicalName)
                TXProgressLine(kind: .waiting).frame(maxWidth: 320)
            case .failed:
                ErrorBlock(title: TXL.f("model.downloadFailed.title", "No se pudo descargar %@", modelDisplayName),
                           explanation: TXL.t("model.downloadFailed.text", "Se ha interrumpido la conexión."),
                           details: nil) {
                    Button(TXL.t("common.retry", "Reintentar")) { downloads.download(modelId) }
                        .buttonStyle(TXSecondaryButtonStyle())
                }
                .help(technicalName)
            case nil:
                Text(TXL.f("model.notDownloaded", "%@ no está descargado", modelDisplayName))
                    .font(TX.Typography.uiMedium).foregroundStyle(TX.Colors.textPrimary)
                    .help(technicalName)
                let size = ModelStorageService.shared.displaySize(for: modelId)
                Text(TXL.f("model.downloadSize", "Ocupa %@ en disco.", size))
                    .font(TX.Typography.secondary).foregroundStyle(TX.Colors.textSecondary)
                Button(TXL.t("model.download", "Descargar")) { downloads.download(modelId) }
                    .buttonStyle(TXSecondaryButtonStyle())
            }
        }
    }

    // MARK: Actions

    private var actions: some View {
        HStack(spacing: TX.Space.s8) {
            if job.fileURL.isFileURL, FileManager.default.fileExists(atPath: job.fileURL.path) {
                Button { NSWorkspace.shared.activateFileViewerSelecting([job.fileURL]) } label: { Image(systemName: "folder") }
                    .buttonStyle(TXIconButtonStyle())
                    .help(TXL.t("common.showInFinder", "Mostrar en Finder"))
                    .accessibilityLabel(TXL.t("common.showInFinder", "Mostrar en Finder"))
            }
            if job.status == .recoverable {
                Button(TXL.t("recovery.discardButton", "Descartar")) { RecoveryActions.confirmDiscard(job) }
                    .buttonStyle(TXSecondaryButtonStyle())
                Button(TXL.t("recovery.resume", "Reanudar")) { JobManager.shared.retry(jobId: job.id) }
                    .buttonStyle(TXPrimaryButtonStyle())
            }
            if job.canCancel {
                Button(TXL.t("job.cancel", "Cancelar trabajo")) { workspace.cancel(job: job.id) }
                    .buttonStyle(TXSecondaryButtonStyle())
            }
        }
        .fixedSize()
    }
}

// MARK: - Error panel (spec 8.3, 8.4)

struct JobErrorPanel: View {
    let job: TranscriptionJob
    @EnvironmentObject var workspace: WorkspaceState

    /// Names the engine that failed, if it is known.
    static func engineExplanation(modelId: String) -> String {
        guard let engine = ModelCatalog.descriptor(id: modelId)?.engine.badge else {
            return TXL.t("error.engine.unknown", "Vuelve a intentarlo o prueba con otro modelo.")
        }
        return TXL.f("error.engine.text", "%@ se ha detenido. Vuelve a intentarlo o prueba con otro modelo.", engine)
    }

    var body: some View {
        let error = job.error ?? JobError(kind: .other, message: job.errorMessage ?? "", technicalDetails: nil)
        switch error.kind {
        case .link(let linkError):
            let copy = LinkErrorCopy(linkError)
            ErrorBlock(title: copy.title, explanation: copy.explanation, details: error.technicalDetails) {
                if copy.canChangeLink {
                    Button(TXL.t("link.change", "Cambiar enlace")) {
                        if case .url(let link) = job.source {
                            workspace.sheet = .url(prefill: link, fromScheme: false, jobId: job.id)
                        }
                    }
                    .buttonStyle(TXSecondaryButtonStyle())
                }
                if copy.canRetry {
                    Button(TXL.t("common.retry", "Reintentar")) { JobManager.shared.retry(jobId: job.id) }
                        .buttonStyle(TXSecondaryButtonStyle())
                }
                if case .dependencyMissing = linkError {
                    CopyCommandButton(command: "brew install yt-dlp")
                }
            }
        case .missingDependency(let name):
            ErrorBlock(title: TXL.f("error.missing.title", "Falta %@", name),
                       explanation: TXL.t("error.missing.ffmpeg", "Hace falta para abrir mkv, webm y ogg, y para los filtros de audio."),
                       details: error.technicalDetails) {
                CopyCommandButton(command: "brew install ffmpeg")
                Button(TXL.t("diagnostics.open", "Abrir diagnóstico")) { workspace.sheet = .diagnostics }
                    .buttonStyle(TXSecondaryButtonStyle())
                Button(TXL.t("common.retry", "Reintentar")) { JobManager.shared.retry(jobId: job.id) }
                    .buttonStyle(TXBorderlessButtonStyle())
            }
        case .unreadableFile:
            ErrorBlock(title: TXL.t("error.unreadable.title", "No se puede leer este archivo"),
                       explanation: TXL.t("error.unreadable.text", "FFmpeg no reconoce su formato o está dañado."),
                       details: error.technicalDetails) {
                Button(TXL.t("common.showInFinder", "Mostrar en Finder")) {
                    NSWorkspace.shared.activateFileViewerSelecting([job.fileURL])
                }
                .buttonStyle(TXSecondaryButtonStyle())
                Button(TXL.t("job.remove", "Quitar")) {
                    JobManager.shared.remove(jobId: job.id)
                    workspace.goHome()
                }
                .buttonStyle(TXSecondaryButtonStyle())
            }
        case .modelDownload(let model):
            let desc = ModelCatalog.descriptor(id: model)
            let modelDisplayName = desc?.displayName ?? model
            ErrorBlock(title: TXL.f("model.downloadFailed.title", "No se pudo descargar %@", modelDisplayName),
                       explanation: TXL.t("model.downloadFailed.text", "Se ha interrumpido la conexión."),
                       details: error.technicalDetails) {
                Button(TXL.t("common.retry", "Reintentar")) { JobManager.shared.retry(jobId: job.id) }
                    .buttonStyle(TXSecondaryButtonStyle())
            }
            .help(model)
        case .engine, .other:
            ErrorBlock(title: TXL.t("error.engine.title", "La transcripción se ha detenido"),
                       explanation: Self.engineExplanation(modelId: job.settings.selectedModelId),
                       details: error.technicalDetails ?? error.message) {
                Button(TXL.t("common.retry", "Reintentar")) { JobManager.shared.retry(jobId: job.id) }
                    .buttonStyle(TXSecondaryButtonStyle())
                    .disabled(!job.canRetry)
                Menu(TXL.t("error.tryOtherModel", "Probar con otro modelo")) {
                    ForEach(ModelCatalog.all.filter { $0.id != job.settings.selectedModelId }) { entry in
                        Button("\(entry.displayName) · \(entry.engine.badge)") {
                            JobManager.shared.retry(jobId: job.id, modelId: entry.id)
                        }
                        .help(entry.id)
                    }
                }
                .fixedSize()
            }
        }
        if job.status == .failed {
            Button(TXL.t("job.removeFromQueue", "Quitar de la cola")) {
                JobManager.shared.remove(jobId: job.id)
                workspace.goHome()
            }
            .buttonStyle(TXBorderlessButtonStyle(tint: TX.Colors.textSecondary))
        }
    }
}

/// Error with title, explanation, actions and folded technical details (SF Mono 11 + Copiar).
struct ErrorBlock<Actions: View>: View {
    let title: String
    let explanation: String
    let details: String?
    @ViewBuilder var actions: () -> Actions
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "xmark.octagon")
                    .foregroundStyle(TX.Colors.error)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(TX.Typography.uiSemibold)
                        .foregroundStyle(TX.Colors.textPrimary)
                    Text(explanation)
                        .font(TX.Typography.ui)
                        .foregroundStyle(TX.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: 8) { actions() }
                .padding(.leading, 24)
            if let details, !details.isEmpty {
                DisclosureGroup(isExpanded: $expanded) {
                    VStack(alignment: .leading, spacing: 6) {
                        ScrollView {
                            Text(details)
                                .font(TX.Typography.timestamp)
                                .foregroundStyle(TX.Colors.textSecondary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: 160)
                        CopyButton { details }
                            .buttonStyle(TXBorderlessButtonStyle())
                    }
                    .padding(.top, 6)
                } label: {
                    Text(TXL.t("common.technicalDetails", "Detalles técnicos"))
                        .font(TX.Typography.secondary)
                        .foregroundStyle(TX.Colors.textSecondary)
                }
                .padding(.leading, 24)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: TX.Radius.row, style: .continuous).fill(TX.Colors.error.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: TX.Radius.row, style: .continuous).strokeBorder(TX.Colors.error.opacity(0.4), lineWidth: 1))
        .accessibilityElement(children: .contain)
    }
}

struct CopyCommandButton: View {
    let command: String
    var body: some View {
        CopyButton(title: TXL.t("common.copyInstall", "Copiar comando de instalación")) { command }
        .buttonStyle(TXSecondaryButtonStyle())
        .help(command)
    }
}

/// Wrapping row of chips.
struct FlowTags: View {
    let tags: [String]
    var body: some View {
        FlowLayout(spacing: 6) {
            ForEach(tags, id: \.self) { TXChip(text: $0) }
        }
    }
}

// MARK: - Text so far (read-only)

struct StreamedText: View {
    let job: TranscriptionJob
    let style: TX.TextStyle
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        LazyVStack(alignment: .leading, spacing: TX.Space.s12) {
            ForEach(job.streamSegments) { segment in
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text(TXFormat.timestamp(segment.start, documentDuration: job.fileDuration ?? segment.end))
                        .txStyle(TX.Typography.timestamp)
                        .foregroundStyle(TX.Colors.textTertiary)
                        .frame(width: TX.Size.timestampGutter, alignment: .leading)
                    Text(segment.text)
                        .txStyle(style)
                        .foregroundStyle(TX.Colors.textPrimary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .txReadingDirection(of: segment.text)
                }
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 4)))
            }
            if job.status == .processing {
                WaitingFragments().padding(.leading, TX.Size.timestampGutter).padding(.top, 4)
            }
        }
        .padding(.top, TX.Space.s16)
        .padding(.trailing, TX.Size.segmentMargin)
        .animation(reduceMotion ? TX.Motion.fade : TX.Motion.liveSegment, value: job.streamSegments.count)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(TXL.t("job.stream.a11y", "Texto recibido hasta ahora"))
    }
}
