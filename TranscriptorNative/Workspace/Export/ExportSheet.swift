import SwiftUI
import AppKit

/// Exportar (spec 6.16, 6.17): formats on the left (220 pt), options of the chosen format on
/// the right (only the ones it supports), name and folder below. Batch mode exports one file
/// per transcription with progress, «Detener» and a result summary.
struct ExportSheet: View {
    let request: ExportRequest
    @EnvironmentObject var workspace: WorkspaceState
    @Environment(\.dismiss) private var dismiss
    @AppStorage("export.lastFormat") private var lastFormat = ExportKind.srt.rawValue
    @State private var kind: ExportKind = .srt
    @State private var options = ExportKindOptions()
    @State private var name = ""
    @State private var selectedLanguage: String? = nil
    @State private var previousLanguage: String? = nil
    @State private var folder = ExportFolders.defaultFolder
    @State private var error: String?
    @State private var batch: BatchState?
    @State private var batchTask: Task<Void, Never>?
    @FocusState private var formatsFocused: Bool

    struct BatchState {
        var done = 0
        var total = 0
        var failures: [(String, String)] = []
        var finished = false
        var stopped = false
    }

    @State private var hasUnnamedSpeakers = false
    /// The first document, for the preview.
    @State private var preview: Transcription?

    private var documentIds: [UUID] { request.documentIds.filter(LibraryStore.shared.contains) }
    private var single: Transcription? { request.isBatch ? nil : request.documentIds.first.flatMap(LibraryStore.shared.document) }

    var body: some View {
        VStack(spacing: 0) {
            Text(request.isBatch
                 ? TXL.n("export.title.batch", "Exportar %d transcripción", "Exportar %d transcripciones", documentIds.count)
                 : TXL.t("export.title", "Exportar"))
                .txStyle(TX.Typography.sectionTitle)
                .foregroundStyle(TX.Colors.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(TX.Space.s24)
            TXSeparator()
            HStack(spacing: 0) {
                formatList
                    .frame(width: 220)
                TXSeparator(vertical: true)
                optionsPanel
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            TXSeparator()
            footer
                .padding(TX.Space.s24)
        }
        .frame(width: 760, height: 560)
        .background(TX.Colors.bgElevated)
        .onAppear {
            kind = ExportKind(rawValue: lastFormat) ?? .srt
            options = ExportKindOptions.load(kind)
            name = single?.title ?? ""
            formatsFocused = true
        }
        .task {
            if let first = documentIds.first { preview = await LibraryStore.shared.loadDocument(first) }
            await findUnnamedSpeakers()
        }
        .txOnChange(of: kind) { k in
            lastFormat = k.rawValue
            options = ExportKindOptions.load(k)
            error = nil
        }
        .txOnChange(of: options) { $0.save(kind) }
        .txOnChange(of: selectedLanguage) { newLang in
            updateSuggestedName(from: previousLanguage, to: newLang)
            previousLanguage = newLang
        }
    }

    // MARK: Formats

    private var formatList: some View {
        List(selection: Binding(get: { kind }, set: { if let k = $0 { kind = k } })) {
            ForEach(ExportKind.Group.allCases, id: \.self) { group in
                Section(group.title) {
                    ForEach(group.kinds) { k in
                        HStack(spacing: TX.Space.s8) {
                            Text(k.name).font(TX.Typography.ui)
                            Text(k.extensionLabel)
                                .font(TX.Typography.timestamp)
                                .foregroundStyle(.secondary)
                        }
                        .tag(k)
                        .accessibilityLabel("\(k.name), \(k.extensionLabel)")
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .focused($formatsFocused)
        .disabled(batch != nil && !(batch?.finished ?? true))
        .accessibilityLabel(TXL.t("export.formats.a11y", "Formatos"))
    }

    // MARK: Options (only those the format supports)

    @ViewBuilder private var optionsPanel: some View {
        if let batch {
            batchProgress(batch)
                .padding(TX.Space.s24)
        } else {
            VStack(alignment: .leading, spacing: TX.Space.s16) {
                if kind == .project {
                    Text(TXL.t("export.project.text", "Guarda la transcripción con su audio para abrirla en otro Mac con Transcriptor X. Para usar el texto en otras apps, elige otro formato."))
                        .foregroundStyle(TX.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if hasPickers { pickers }
                if !available.isEmpty { toggles }
                if showsUnnamedSpeakersNote { unnamedSpeakersNote }
                if let error { failure(error) }
                ExportPreview(document: preview, kind: kind, options: options, language: selectedLanguage)
            }
            .toggleStyle(.checkbox)
            .font(TX.Typography.ui)
            .padding(TX.Space.s24)
        }
    }

    private var available: [ExportKindOptions.Option] { ExportKindOptions.available(for: kind) }

    /// Of several documents, any can have one.
    private var hasSummary: Bool { request.isBatch || preview.map { !SummaryOutline(of: $0).isEmpty } == true }

    private var hasPickers: Bool {
        hasTranslations || available.contains { [.style, .grouping, .fps].contains($0) }
    }

    private var hasTranslations: Bool { !request.isBatch && !(preview?.translationLanguages.isEmpty ?? true) }

    @ViewBuilder private var pickers: some View {
        if let preview, hasTranslations {
            let values: [String?] = [nil] + preview.translationLanguages.map { Optional($0) }
            labeledPicker(TXL.t("export.opt.language", "Idioma del texto"), selection: $selectedLanguage, values: values) { value in
                value.map(TXFormat.languageName)
                    ?? TXL.f("export.opt.language.original", "Original (%@)", TXFormat.languageName(preview.language))
            }
        }
        HStack(spacing: TX.Space.s24) {
            if available.contains(.style) {
                labeledPicker(TXL.t("export.opt.style", "Estilo"), selection: $options.style, values: ExportStyle.allCases) { styleName($0) }
            }
            if available.contains(.grouping) {
                labeledPicker(TXL.t("export.opt.grouping", "Agrupar"), selection: $options.grouping, values: ExportGroupingPreference.allCases) { groupingName($0) }
            }
            if available.contains(.fps) {
                labeledPicker(TXL.t("export.opt.fps", "Fotogramas por segundo"), selection: $options.fps, values: [25, 30]) { "\($0)" }
            }
        }
    }

    private var toggles: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), alignment: .leading)], alignment: .leading, spacing: TX.Space.s8) {
            if available.contains(.summary), hasSummary {
                Toggle(TXL.t("export.opt.summary", "Resumen y notas"), isOn: $options.includeSummary)
            }
            if available.contains(.speakerNames) {
                Toggle(TXL.t("export.opt.speakerNames", "Nombre del hablante"), isOn: $options.showSpeakerNames)
            }
            if available.contains(.favoritesOnly) {
                Toggle(TXL.t("export.opt.favoritesOnly", "Solo favoritos"), isOn: $options.favoritesOnly)
            }
            if available.contains(.paragraphs) && options.style == .fullTranscript {
                Toggle(TXL.t("export.options.paragraph_breaks", "Separar en párrafos"), isOn: $options.paragraphBreaks)
            }
            if available.contains(.timestamps) {
                Toggle(TXL.t("export.opt.timestamps", "Tiempos"), isOn: $options.includeTimestamps)
            }
            if options.includeTimestamps, available.contains(.milliseconds) {
                Toggle(TXL.t("export.opt.milliseconds", "Milisegundos"), isOn: $options.useMilliseconds)
            }
            if options.includeTimestamps, available.contains(.endTimestamp) {
                Toggle(TXL.t("export.opt.endTime", "Fin de cada segmento"), isOn: $options.showEndTimestamp)
            }
        }
    }

    private var unnamedSpeakersNote: some View {
        HStack(alignment: .firstTextBaseline, spacing: TX.Space.s8) {
            Image(systemName: "info.circle").foregroundStyle(TX.Colors.textSecondary).accessibilityHidden(true)
            Text(TXL.t("export.unnamedSpeakers", "Hay hablantes sin nombre"))
                .font(TX.Typography.secondary)
                .foregroundStyle(TX.Colors.textPrimary)
            if let id = request.documentIds.first, !request.isBatch {
                Button(TXL.t("export.nameSpeakers", "Poner nombres")) {
                    dismiss()
                    workspace.open(document: id)
                    DocumentSessions.shared.session(for: id)?.editor.isNaming = true
                    workspace.showInspector(tab: .speakers)
                }
                .buttonStyle(TXBorderlessButtonStyle())
            }
        }
    }

    private func failure(_ message: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: TX.Space.s8) {
            Image(systemName: "xmark.octagon").foregroundStyle(TX.Colors.error).accessibilityHidden(true)
            Text(message).foregroundStyle(TX.Colors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Button(TXL.t("export.chooseOther", "Elegir otra carpeta…")) {
                if let url = ExportFolders.choose() { folder = url; error = nil }
            }
            .buttonStyle(TXBorderlessButtonStyle())
        }
    }

    private var showsUnnamedSpeakersNote: Bool {
        guard ExportKindOptions.available(for: kind).contains(.speakerNames) || [.docx, .html, .json, .csv, .pdf].contains(kind) else { return false }
        if ExportKindOptions.available(for: kind).contains(.speakerNames), !options.showSpeakerNames { return false }
        return hasUnnamedSpeakers
    }

    private func findUnnamedSpeakers() async {
        for id in documentIds {
            guard !Task.isCancelled, let document = await LibraryStore.shared.loadDocument(id) else { continue }
            let speakers = Set((document.segments ?? []).compactMap(\.speaker))
            if speakers.contains(where: { (document.speakerNames?["\($0)"] ?? "").isEmpty }) {
                hasUnnamedSpeakers = true
                return
            }
        }
    }

    private func labeledPicker<V: Hashable>(_ label: String, selection: Binding<V>, values: [V], title: @escaping (V) -> String) -> some View {
        HStack {
            Text(label)
            Spacer()
            Picker("", selection: selection) {
                ForEach(values, id: \.self) { Text(title($0)).tag($0) }
            }
            .labelsHidden()
            .fixedSize()
        }
    }

    private func styleName(_ s: ExportStyle) -> String {
        switch s {
        case .segments: return TXL.t("export.style.segments", "Por segmentos")
        case .fullTranscript: return TXL.t("export.style.full", "Texto continuo")
        case .subtitles: return TXL.t("export.style.subtitles", "Bloques de subtítulo")
        case .whisper: return TXL.t("export.style.whisper", "JSON de whisper")
        }
    }

    private func groupingName(_ g: ExportGroupingPreference) -> String {
        switch g {
        case .none: return TXL.t("export.grouping.none", "Sin agrupar")
        case .people: return TXL.t("export.grouping.people", "Por hablante")
        case .sentences: return TXL.t("export.grouping.sentences", "Por frases")
        case .words: return TXL.t("export.grouping.words", "Por palabras")
        }
    }

    // MARK: Batch progress

    private func batchProgress(_ b: BatchState) -> some View {
        VStack(alignment: .leading, spacing: TX.Space.s8) {
            if !b.finished {
                Text(TXL.f("export.batch.progress", "Exportando %d de %d", b.done, b.total))
                    .font(TX.Typography.ui.digits)
                TXProgressLine(kind: .determinate(b.total > 0 ? Double(b.done) / Double(b.total) : 0))
            } else if b.failures.isEmpty {
                Text(TXL.n("export.batch.done", "%d archivo exportado", "%d archivos exportados", b.done))
                    .font(TX.Typography.uiMedium)
            } else {
                Text(TXL.f("export.batch.partial", "%d exportados, %d con errores", b.done - b.failures.count, b.failures.count))
                    .font(TX.Typography.uiMedium)
                DisclosureGroup(TXL.t("export.batch.failures", "Archivos con errores")) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: TX.Space.s8) {
                            ForEach(Array(b.failures.enumerated()), id: \.offset) { _, f in
                                VStack(alignment: .leading, spacing: TX.Space.s4) {
                                    Text(f.0).font(TX.Typography.secondaryMedium)
                                    Text(f.1).font(TX.Typography.secondary).foregroundStyle(TX.Colors.textSecondary)
                                }
                            }
                        }
                    }
                    .frame(maxHeight: 200)
                }
            }
            if b.stopped {
                Text(TXL.t("export.batch.stopped", "Exportación detenida. Lo ya exportado se conserva."))
                    .font(TX.Typography.secondary).foregroundStyle(TX.Colors.textSecondary)
            }
        }
    }

    // MARK: Footer

    private var footer: some View {
        VStack(alignment: .leading, spacing: TX.Space.s8) {
            HStack(spacing: TX.Space.s8) {
                if request.isBatch {
                    Text(TXL.t("export.batch.names", "Cada archivo usa el título de su transcripción"))
                        .font(TX.Typography.ui).foregroundStyle(TX.Colors.textSecondary)
                } else {
                    Text(TXL.t("export.name", "Nombre")).font(TX.Typography.ui)
                    TextField("", text: $name).txField().frame(maxWidth: 260)
                        .accessibilityLabel(TXL.t("export.name", "Nombre"))
                }
                Spacer()
                Text(TXL.t("export.folder", "Carpeta")).font(TX.Typography.ui)
                Menu(ExportFolders.displayName(folder)) {
                    ForEach(([ExportFolders.downloads] + ExportFolders.recents).uniqued(), id: \.self) { url in
                        Button(ExportFolders.displayName(url)) { folder = url }
                    }
                    Divider()
                    Button(TXL.t("export.folder.other", "Otra…")) { if let url = ExportFolders.choose() { folder = url } }
                }
                .fixedSize()
                .accessibilityLabel(TXL.f("export.folder.a11y", "Carpeta, %@", ExportFolders.displayName(folder)))
            }
            HStack {
                Text(TXL.t("export.remembered", "Las opciones se recuerdan para cada formato"))
                    .font(TX.Typography.secondary).foregroundStyle(TX.Colors.textSecondary)
                Spacer()
                if let batch, !batch.finished {
                    Button(TXL.t("export.stop", "Detener")) { batchTask?.cancel() }
                        .buttonStyle(TXSecondaryButtonStyle())
                } else if let batch, batch.finished {
                    Button(TXL.t("common.showInFinder", "Mostrar en Finder")) { NSWorkspace.shared.open(folder) }
                        .buttonStyle(TXSecondaryButtonStyle())
                    Button(TXL.t("common.done", "Hecho")) { dismiss() }
                        .buttonStyle(TXPrimaryButtonStyle())
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button(TXL.t("common.cancel", "Cancelar")) { dismiss() }
                        .buttonStyle(TXSecondaryButtonStyle())
                        .keyboardShortcut(.cancelAction)
                    if kind.isPlainText, !request.isBatch {
                        CopyButton { await textToCopy() }
                            .buttonStyle(TXSecondaryButtonStyle())
                            .help(TXL.t("export.copy.help", "Copia el texto sin crear un archivo"))
                    }
                    Button(TXL.t("export.button", "Exportar")) { export() }
                        .buttonStyle(TXPrimaryButtonStyle())
                        .keyboardShortcut(.defaultAction)
                        .disabled(documentIds.isEmpty || (!request.isBatch && name.trimmingCharacters(in: .whitespaces).isEmpty))
                }
            }
        }
    }

    // MARK: Export

    private func textToCopy() async -> String? {
        guard let preview else { return nil }
        do {
            let data = try await ExportEngine.data(for: preview, kind: kind, options: options, textLanguage: selectedLanguage)
            return String(decoding: data, as: UTF8.self)
        } catch {
            self.error = error.localizedDescription
            return nil
        }
    }

    private func updateSuggestedName(from oldLang: String?, to newLang: String?) {
        let base = (single?.title ?? "").trimmingCharacters(in: .whitespaces)
        let oldSuffix = oldLang.map { " (\(TXFormat.languageName($0)))" } ?? ""
        let newSuffix = newLang.map { " (\(TXFormat.languageName($0)))" } ?? ""

        if name.isEmpty || name == base || (!oldSuffix.isEmpty && name == base + oldSuffix) {
            name = base + newSuffix
        } else if !oldSuffix.isEmpty && name.hasSuffix(oldSuffix) {
            let prefix = String(name.dropLast(oldSuffix.count))
            name = prefix + newSuffix
        } else {
            name = name + newSuffix
        }
    }

    private func export() {
        error = nil
        let kind = self.kind, options = self.options, folder = self.folder
        if let t = single {
            let baseName = name.trimmingCharacters(in: .whitespaces)
            let lang = selectedLanguage
            Task {
                do {
                    let url = try await ExportEngine.write(t, kind: kind, options: options, folder: folder, baseName: baseName, textLanguage: lang)
                    ExportFolders.remember(folder)
                    dismiss()
                    workspace.showToast(ToastItem(icon: .success,
                        text: TXL.f("export.done", "Exportado en %@", ExportFolders.displayName(folder)),
                        actionTitle: TXL.t("common.showInFinder", "Mostrar en Finder"),
                        action: { NSWorkspace.shared.activateFileViewerSelecting([url]) }))
                } catch {
                    self.error = error.localizedDescription
                }
            }
            return
        }
        // Batch: never includes Recently Deleted (documents come from the active history).
        let ids = documentIds
        batch = BatchState(total: ids.count)
        batchTask = Task {
            for id in ids {
                if Task.isCancelled { batch?.stopped = true; break }
                guard let t = await LibraryStore.shared.loadDocument(id) else {
                    let title = LibraryStore.shared.item(id)?.title ?? ""
                    batch?.failures.append((title, TXL.t("export.batch.unreadable", "No se pudo leer")))
                    batch?.done += 1
                    continue
                }
                do {
                    _ = try await ExportEngine.write(t, kind: kind, options: options, folder: folder, baseName: t.title)
                } catch {
                    batch?.failures.append((t.title, error.localizedDescription))
                }
                batch?.done += 1
            }
            ExportFolders.remember(folder)
            batch?.finished = true
            AccessibilityAnnouncer.announce(TXL.n("export.batch.done", "%d archivo exportado", "%d archivos exportados", batch?.done ?? 0))
        }
    }
}

extension Array where Element: Hashable {
    func uniqued() -> [Element] {
        var seen = Set<Element>()
        return filter { seen.insert($0).inserted }
    }
}
