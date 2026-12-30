import SwiftUI

/// Inspector (spec 4.2): Hablantes, IA, Traducción, Detalles. Remembers the tab per document.
/// Tab changes are not animated (spec 9.5).
struct InspectorView: View {
    @ObservedObject var editor: DocumentEditor
    @EnvironmentObject var workspace: WorkspaceState

    var body: some View {
        let tab = workspace.inspectorTab(for: editor.id)
        VStack(spacing: 0) {
            Picker("", selection: Binding(get: { tab }, set: { workspace.setInspectorTab($0, for: editor.id) })) {
                ForEach(InspectorTab.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(TX.Space.s16)
            .accessibilityLabel(TXL.t("inspector.tabs.a11y", "Pestañas del inspector"))
            TXSeparator()
            Group {
                switch tab {
                case .speakers: SpeakersTab(editor: editor)
                case .ai: AITab(editor: editor)
                case .translation: TranslationTab(editor: editor)
                case .details: DetailsTab(editor: editor)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .background(TX.Colors.bgWindow)
        .transaction { $0.animation = nil }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(TXL.t("region.inspector", "Inspector"))
    }
}

// MARK: - Hablantes (spec 6.11)

struct SpeakersTab: View {
    @ObservedObject var editor: DocumentEditor
    @ObservedObject private var voices = KnownVoices.shared
    @AppStorage(KnownVoices.key) private var recognisesVoices = false
    @State private var renaming: Int?
    @State private var draft = ""
    @FocusState private var fieldFocused: Bool

    var body: some View {
        if editor.isNaming, !editor.speakers.isEmpty {
            WhoIsWho(editor: editor)
        } else if editor.speakers.isEmpty {
            ScrollView {
                TXEmptyState(systemImage: "person.2",
                             title: TXL.t("speakers.empty.title", "Esta transcripción no tiene hablantes identificados"),
                             message: editor.canSeparateVoices ? nil : TXL.t("speakers.empty.text", "Activa «Quién habla» en Inicio antes de transcribir.")) {
                    SeparateVoicesMenu(editor: editor, title: TXL.t("speakers.separate", "Separar las voces"))
                }
                    .padding(TX.Space.s16)
                    .padding(.top, TX.Space.s24)
            }
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: TX.Space.s4) {
                    if editor.hasUnnamedSpeakers {
                        Button(TXL.t("who.open", "Poner nombres…")) { editor.isNaming = true }
                            .buttonStyle(TXPrimaryButtonStyle())
                            .padding(.horizontal, TX.Space.s8)
                            .padding(.bottom, TX.Space.s8)
                    }
                    ForEach(editor.speakers, id: \.self) { speaker in
                        row(speaker)
                        if let name = editor.suggestedNames[speaker] { question(speaker, name) }
                        if let spoken = editor.spokenNames[speaker] { reason(spoken) }
                    }
                    if let selected = editor.selectedSpeaker {
                        HStack(spacing: TX.Space.s8) {
                            Button(TXL.t("speakers.previous", "Anterior")) { editor.jumpToSpeaker(selected, forward: false) }
                                .buttonStyle(TXSecondaryButtonStyle(size: .small))
                            Button(TXL.t("speakers.next", "Siguiente")) { editor.jumpToSpeaker(selected, forward: true) }
                                .buttonStyle(TXSecondaryButtonStyle(size: .small))
                        }
                        .padding(.top, TX.Space.s8)
                        .padding(.horizontal, TX.Space.s8)
                    }
                    VStack(alignment: .leading, spacing: TX.Space.s8) {
                        SeparateVoicesMenu(editor: editor, title: TXL.t("speakers.wrongCount", "Faltan o sobran personas"))
                        if !(editor.document.speakerNames?.isEmpty ?? true) {
                            Button(TXL.t("speakers.restore", "Quitar todos los nombres")) { editor.restoreSpeakerLabels() }
                                .buttonStyle(TXBorderlessButtonStyle())
                                .padding(.leading, -TX.Space.s8)
                        }
                        if recognisesVoices { voiceActions }
                    }
                    .padding(.top, TX.Space.s16)
                    .padding(.horizontal, TX.Space.s8)
                }
                .padding(.horizontal, TX.Space.s8)
                .padding(.vertical, TX.Space.s16)
            }
        }
    }

    /// The sentence that gives the name, to check it.
    private func reason(_ spoken: SpokenName) -> some View {
        Button { editor.show(time: spoken.time) } label: {
            Text(TXL.f("names.spoken.reason", "%@ · «%@»", TXFormat.timestamp(spoken.time, documentDuration: editor.documentDuration), spoken.quote))
                .font(TX.Typography.secondary)
                .foregroundStyle(TX.Colors.textSecondary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(TXL.t("notes.goTo", "Ir a este momento"))
        .padding(.horizontal, TX.Space.s8)
        .padding(.bottom, TX.Space.s8)
    }

    /// «¿Es Marta?», when the voice sounds like one that the user knows.
    private func question(_ speaker: Int, _ name: String) -> some View {
        HStack(spacing: TX.Space.s8) {
            Text(TXL.f("voices.isIt", "¿Es %@?", name))
                .font(TX.Typography.ui)
                .foregroundStyle(TX.Colors.textPrimary)
                .lineLimit(1)
            Spacer(minLength: TX.Space.s8)
            Button(TXL.t("common.yes", "Sí")) { editor.acceptSuggestedNames(of: [speaker]) }
                .accessibilityLabel(TXL.f("voices.isIt.yes", "Sí, es %@", name))
            Button(TXL.t("common.no", "No")) { editor.rejectSuggestedNames(of: [speaker]) }
                .accessibilityLabel(TXL.f("voices.isIt.no", "No es %@", name))
        }
        .buttonStyle(TXSecondaryButtonStyle(size: .small))
        .padding(.horizontal, TX.Space.s8)
        .padding(.bottom, TX.Space.s8)
    }

    @ViewBuilder private var voiceActions: some View {
        if editor.isListeningToVoices {
            HStack(spacing: TX.Space.s8) {
                ProgressView().controlSize(.small).accessibilityHidden(true)
                Text(TXL.t("voices.listening", "Escuchando las voces…")).font(TX.Typography.secondary).foregroundStyle(TX.Colors.textSecondary)
            }
            .frame(minHeight: TX.Size.minHit)
        } else if editor.canLookForKnownVoices {
            Button(TXL.t("voices.look", "Buscar voces que conoces")) { editor.lookForKnownVoices() }
                .buttonStyle(TXBorderlessButtonStyle())
                .padding(.leading, -TX.Space.s8)
        }
        if editor.canLearnVoices, !editor.isListeningToVoices {
            Button(TXL.t("voices.learn", "Guardar las voces con nombre")) { editor.learnVoices() }
                .buttonStyle(TXBorderlessButtonStyle())
                .padding(.leading, -TX.Space.s8)
                .help(TXL.t("voices.learn.help", "Para reconocer a estas personas en otra grabación. Se quedan en este Mac."))
        }
    }

    /// «38 % · 4 segmentos»
    private func share(of speaker: Int) -> String {
        let stats = editor.speakerStats[speaker] ?? .init()
        let segments = TXL.n("speakers.segments", "%d segmento", "%d segmentos", stats.segments)
        return "\(Int((stats.share * 100).rounded())) % · \(segments)"
    }

    /// The colours of the player, with how much each one talks.
    private func shareBar(of speaker: Int) -> some View {
        GeometryReader { geometry in
            Capsule()
                .fill(TX.Speakers.color(speaker))
                .frame(width: max(3, geometry.size.width * (editor.speakerStats[speaker]?.share ?? 0)))
        }
        .frame(height: 3)
        .padding(.horizontal, TX.Space.s8)
        .accessibilityHidden(true)
    }

    private func rename(_ speaker: Int) {
        draft = editor.speakerName(speaker)
        renaming = speaker
    }

    @ViewBuilder private func actions(_ speaker: Int) -> some View {
        Button(TXL.f("speaker.rename", "Renombrar %@…", editor.speakerName(speaker))) { rename(speaker) }
        Menu(TXL.t("speaker.mergeWith", "Fusionar con…")) {
            ForEach(editor.speakers.filter { $0 != speaker }, id: \.self) { other in
                Button(editor.speakerName(other)) { SpeakerActions.confirmMerge(editor: editor, from: speaker, into: other) }
            }
        }
        .disabled(editor.speakers.count < 2)
        if let name = editor.document.speakerNames?["\(speaker)"]?.nonEmpty {
            Button(TXL.f("speakers.findInHistory", "Buscar a %@ en el historial", name)) {
                LibraryStore.shared.query = name
                WorkspaceState.shared.columnVisibility = .all
            }
        }
    }

    private func row(_ speaker: Int) -> some View {
        let selected = editor.selectedSpeaker == speaker
        let isSaved = recognisesVoices && voices.savedSpeakers(of: editor.document).contains(speaker)
        return HStack(spacing: TX.Space.s8) {
            SpeakerMark(index: speaker, size: 10)
            if renaming == speaker {
                TextField("", text: $draft)
                    .textFieldStyle(.plain)
                    .font(TX.Typography.uiMedium)
                    .focused($fieldFocused)
                    .onSubmit { editor.renameSpeaker(speaker, to: draft); renaming = nil }
                    .onExitCommand { renaming = nil }
                    .onAppear { fieldFocused = true }
            } else {
                Text(editor.speakerName(speaker))
                    .font(TX.Typography.uiMedium)
                    .foregroundStyle(TX.Colors.textPrimary)
                    .lineLimit(1)
                if TX.Speakers.needsNumber(speaker) {
                    Text("H\(speaker + 1)").font(TX.Typography.meta).foregroundStyle(TX.Colors.textSecondary)
                }
                if isSaved {
                    Image(systemName: "person.wave.2")
                        .font(TX.Typography.meta)
                        .foregroundStyle(TX.Colors.textSecondary)
                        .help(TXL.t("voices.isSaved", "Su voz está guardada para reconocerla en otra grabación"))
                }
            }
            Spacer(minLength: TX.Space.s8)
            Text("\(Int(((editor.speakerStats[speaker]?.share ?? 0) * 100).rounded())) %")
                .font(TX.Typography.meta)
                .help(share(of: speaker))
                .foregroundStyle(TX.Colors.textSecondary)
            Menu { actions(speaker) } label: { Image(systemName: "ellipsis").font(TX.Typography.secondary) }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(TXL.t("speakers.actions", "Renombrar o fusionar"))
        }
        .padding(.horizontal, TX.Space.s8)
        .frame(height: 36)
        .overlay(alignment: .bottomLeading) { shareBar(of: speaker) }
        .padding(.vertical, TX.Space.s4)
        .background(RoundedRectangle(cornerRadius: TX.Radius.row, style: .continuous).fill(selected ? TX.Colors.selectionRow : .clear))
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { rename(speaker) }
        .onTapGesture { editor.selectSpeaker(selected ? nil : speaker) }
        .contextMenu { actions(speaker) }
        // As in Finder: Return renames and Space chooses.
        .focusable(renaming != speaker)
        .onKeyPress(.return) { guard renaming != speaker else { return .ignored }; rename(speaker); return .handled }
        .onKeyPress(.space) { guard renaming != speaker else { return .ignored }; editor.selectSpeaker(selected ? nil : speaker); return .handled }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(TXL.f("speakers.row.a11y", "%@, hablante %d, %@", editor.speakerName(speaker), speaker + 1, share(of: speaker)))
        .accessibilityValue(isSaved ? TXL.t("voices.isSaved", "Su voz está guardada para reconocerla en otra grabación") : "")
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
        .accessibilityAction { editor.selectSpeaker(selected ? nil : speaker) }
        .accessibilityAction(named: TXL.t("speakers.rename.a11y", "Renombrar")) { rename(speaker) }
        .accessibilityActions {
            ForEach(editor.speakers.filter { $0 != speaker }, id: \.self) { other in
                Button(TXL.f("speakers.mergeWithName", "Fusionar con %@", editor.speakerName(other))) {
                    SpeakerActions.confirmMerge(editor: editor, from: speaker, into: other)
                }
            }
        }
    }
}

// MARK: - IA (spec 6.18)

struct AITab: View {
    @ObservedObject var editor: DocumentEditor
    @ObservedObject private var ai = AIController.shared
    @State private var question = ""

    private var id: UUID { editor.id }
    private var enabled: Bool { ai.isReady && !editor.document.text.isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: TX.Space.s16) {
                        if case .unavailable(let reason) = ai.availability { unavailable(reason) }
                        if ai.needsPermission { CloudPermissionNotice() }
                        if ai.doesNotKnow(editor.document.language) { unknownLanguage }
                        SummaryBlock(editor: editor, isEnabled: enabled).id(editor.id)
                        TXSeparator()
                        titleBlock
                        tagsBlock
                        if let messages = ai.chats[id], !messages.isEmpty {
                            TXSeparator()
                            ForEach(messages) { message($0) }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(TX.Space.s16)
                }
                .txOnChange(of: ai.chats[id]?.count ?? 0) { _ in
                    if let last = ai.chats[id]?.last { proxy.scrollTo(last.id, anchor: .bottom) }
                }
            }
            .frame(maxHeight: .infinity)
            TXSeparator()
            QwenChatNotice(isNeeded: !question.isEmpty || ai.availability.isMissing)
                .padding([.horizontal, .top], TX.Space.s16)
            questionField
            providerMenu
        }
        .onAppear { if ai.availability == .checking { ai.check() } }
    }

    // MARK: Provider

    private func unavailable(_ reason: String) -> some View {
        VStack(alignment: .leading, spacing: TX.Space.s8) {
            HStack(alignment: .firstTextBaseline, spacing: TX.Space.s8) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(TX.Colors.warning).accessibilityHidden(true)
                Text(reason)
                    .font(TX.Typography.secondary)
                    .foregroundStyle(TX.Colors.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // Without it, what is missing is the download, which is below.
            if ai.provider != .qwen {
                Button(TXL.t("ai.recheck", "Volver a comprobar")) { ai.check() }
                    .buttonStyle(TXSecondaryButtonStyle(size: .small))
            }
        }
    }

    private var unknownLanguage: some View {
        Text(TXL.f("ai.unknownLanguage", "%@ no conoce este idioma (%@). Con Ollama o LM Studio puedes usar un modelo que lo conozca.",
                   ai.providerName, TXFormat.languageName(editor.document.language)))
            .font(TX.Typography.secondary)
            .foregroundStyle(TX.Colors.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var providerMenu: some View {
        VStack(alignment: .leading, spacing: TX.Space.s4) {
            ProcessingLine(work: .ai, place: ai.place)
            providerChoice
            if !ai.place.isThisMac, !ai.needsPermission { CloudPermissionNotice() }
        }
        .padding(.horizontal, TX.Space.s16)
        .padding(.bottom, TX.Space.s16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var providerChoice: some View {
        Menu {
            ForEach(AIController.choices, id: \.self) { kind in
                Toggle(AIController.choiceName(kind), isOn: Binding(get: { ai.provider == kind }, set: { _ in ai.provider = kind }))
            }
            if ai.provider != .appleFoundation, !ai.models.isEmpty {
                Section(TXL.t("ai.model", "Modelo")) {
                    ForEach(ai.models, id: \.name) { model in
                        Toggle(model.title, isOn: Binding(get: { ai.selectedModel == model.name }, set: { _ in ai.setModel(model.name) }))
                    }
                }
            }
            Divider()
            Button(TXL.t("ai.recheck", "Volver a comprobar")) { ai.check() }
        } label: {
            Text([ai.providerName, ai.selectedModel].compactMap { $0 }.joined(separator: " · "))
                .font(TX.Typography.secondary).lineLimit(1).truncationMode(.middle)
        }
        .menuStyle(.borderlessButton)
        .tint(TX.Colors.textSecondary)
        .accessibilityLabel(TXL.t("ai.provider", "Proveedor"))
        .accessibilityValue(ai.providerName)
    }

    // MARK: Blocks (pending vs finished)

    /// «Título … Sugerir»
    private func actionRow(_ title: String, task: AIController.AITask) -> some View {
        HStack {
            Text(title).font(TX.Typography.uiMedium).foregroundStyle(TX.Colors.textPrimary)
            Spacer()
            if ai.running[id] == task {
                Button(TXL.t("ai.stop", "Detener")) { ai.cancel(task, document: id) }
                    .buttonStyle(TXBorderlessButtonStyle())
            } else {
                Button(TXL.t("ai.suggest", "Sugerir")) { ai.run(task, editor: editor) }
                    .buttonStyle(TXBorderlessButtonStyle())
                    .disabled(!enabled || ai.running[id] != nil)
                    .accessibilityLabel(TXL.f("ai.suggest.a11y", "Sugerir: %@", title))
            }
        }
    }

    private func pending(_ task: AIController.AITask) -> some View {
        Group {
            if ai.running[id] == task {
                VStack(alignment: .leading, spacing: TX.Space.s8) {
                    GeneratingText()
                    TXProgressLine(kind: .indeterminate)
                }
            } else if let error = ai.failures[id]?[task] {
                HStack(alignment: .firstTextBaseline, spacing: TX.Space.s8) {
                    Image(systemName: "exclamationmark.circle.fill").foregroundStyle(TX.Colors.error).accessibilityHidden(true)
                    Text(TXL.f("ai.incomplete", "Respuesta incompleta · %@", error))
                        .font(TX.Typography.secondary).foregroundStyle(TX.Colors.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button(TXL.t("ai.tryAgain", "Volver a intentar")) { ai.run(task, editor: editor) }
                    .buttonStyle(TXBorderlessButtonStyle())
            }
        }
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: TX.Space.s8) {
            actionRow(TXL.t("ai.title", "Título"), task: .title)
            pending(.title)
            if let suggestion = ai.titleSuggestion[id] ?? editor.document.aiTitle, ai.running[id] != .title,
               suggestion != editor.document.title {
                Text(suggestion)
                    .font(TX.Typography.sectionTitle)
                    .foregroundStyle(TX.Colors.textPrimary)
                    .textSelection(.enabled)
                HStack {
                    Button(TXL.t("ai.useTitle", "Usar este título")) { editor.rename(suggestion); ai.dismissTitle(id) }
                        .buttonStyle(TXSecondaryButtonStyle(size: .small))
                    Button(TXL.t("ai.discard", "Descartar")) { ai.dismissTitle(id); editor.storeAIResult(title: "") }
                        .buttonStyle(TXBorderlessButtonStyle())
                }
            }
        }
    }

    private var tagsBlock: some View {
        VStack(alignment: .leading, spacing: TX.Space.s8) {
            actionRow(TXL.t("ai.tags", "Etiquetas"), task: .tags)
            pending(.tags)
            if let saved = editor.document.aiTags, !saved.isEmpty, (ai.tagSuggestion[id] ?? []).isEmpty { FlowTags(tags: saved) }
            if let tags = ai.tagSuggestion[id], !tags.isEmpty, ai.running[id] != .tags {
                FlowTags(tags: tags)
                HStack {
                    Button(TXL.t("ai.saveTags", "Guardar etiquetas")) { editor.setAITags(tags); ai.dismissTags(id) }
                        .buttonStyle(TXSecondaryButtonStyle(size: .small))
                    Button(TXL.t("ai.discard", "Descartar")) { ai.dismissTags(id) }
                        .buttonStyle(TXBorderlessButtonStyle())
                }
            }
        }
    }

    // MARK: Questions (blocks without bubbles)

    private func message(_ message: AIController.ChatMessage) -> some View {
        VStack(alignment: .leading, spacing: TX.Space.s4) {
            Text(message.author)
                .font(TX.Typography.meta)
                .foregroundStyle(TX.Colors.textSecondary)
            if message.text.isEmpty && ai.chatRunning.contains(id) {
                WaitingReason()
                WaitingFragments()
            } else {
                Text(message.text)
                    .font(TX.Typography.ui)
                    .lineSpacing(5)
                    .foregroundStyle(TX.Colors.textPrimary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if message.incomplete {
                HStack(spacing: TX.Space.s8) {
                    Text(TXL.t("ai.chat.incomplete", "Respuesta incompleta"))
                        .font(TX.Typography.secondary).foregroundStyle(TX.Colors.textSecondary)
                    Button(TXL.t("ai.tryAgain", "Volver a intentar")) { ai.retryLast(editor) }
                        .buttonStyle(TXBorderlessButtonStyle())
                }
            }
        }
        .id(message.id)
        .accessibilityElement(children: .combine)
    }

    private var questionField: some View {
        HStack(alignment: .bottom, spacing: TX.Space.s8) {
            ChatField(text: $question, placeholder: TXL.t("ai.chat.placeholder", "Pregunta algo sobre esta transcripción")) {
                ai.send(question, editor: editor); question = ""
            }
            .disabled(!enabled)
            if ai.chatRunning.contains(id) {
                Button { ai.stopChat(id) } label: { Image(systemName: "stop.circle") }
                    .buttonStyle(TXIconButtonStyle())
                    .help(TXL.t("ai.stop", "Detener"))
                    .accessibilityLabel(TXL.t("ai.stop", "Detener"))
            }
        }
        .padding(TX.Space.s16)
    }
}

/// 2 to 6 lines; Return sends, ⇧Return inserts a line break.
struct ChatField: View {
    @Binding var text: String
    let placeholder: String
    let onSend: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        TextField(placeholder, text: $text, axis: .vertical)
            .lineLimit(2...6)
            .font(TX.Typography.ui)
            .padding(.vertical, TX.Space.s8)
            .txField(height: nil)
            .focused($focused)
            .onKeyDown(active: focused, allowTextInput: true) { event in
                guard event.keyCode == KeyCode.returnKey else { return false }
                if event.modifierFlags.contains(.shift) {
                    text += "\n"
                    return true
                }
                onSend()
                return true
            }
            .accessibilityLabel(placeholder)
    }
}

// MARK: - Detalles

struct DetailsTab: View {
    @ObservedObject var editor: DocumentEditor
    @State private var showsTechnical = false

    var body: some View {
        let doc = editor.document
        let segments = editor.document.segments?.filter { !$0.isDeleted } ?? []
        let report = editor.anomalyReport
        ScrollView {
            VStack(alignment: .leading, spacing: TX.Space.s8) {
                detail(TXL.t("details.created", "Creada"), TXFormat.longDateTime(doc.createdAt))
                detail(TXL.t("details.duration", "Duración"), TXFormat.longDuration(editor.documentDuration))
                detail(TXL.t("details.language", "Idioma"), TXFormat.languageName(doc.language))
                if let modelId = doc.modelId {
                    detail(TXL.t("details.model", "Modelo"), ModelCatalog.descriptor(id: modelId)?.displayName ?? modelId)
                } else {
                    detail(TXL.t("details.model", "Modelo"), doc.engine == "youtube"
                        ? TXL.t("link.method.subtitles.tag", "Subtítulos de YouTube") : TXL.t("editor.modelUnknown", "Modelo desconocido"))
                }
                detail(TXL.t("details.words", "Palabras"), TXFormat.integer(doc.text.split(whereSeparator: { $0.isWhitespace }).count))
                detail(TXL.t("details.favorites", "Favoritos"), TXFormat.integer(segments.filter(\.isFavorite).count))
                if let context = doc.context {
                    VStack(alignment: .leading, spacing: TX.Space.s4) {
                        Text(TXL.t("context.button", "Contexto")).font(TX.Typography.secondary).foregroundStyle(TX.Colors.textSecondary)
                        Text(context).font(TX.Typography.secondary).foregroundStyle(TX.Colors.textPrimary).textSelection(.enabled)
                    }
                }
                if let url = doc.sourceURL { source(url) }
                TXFoldButton(title: TXL.t("details.technical", "Datos técnicos"), isOpen: $showsTechnical)
                    .font(TX.Typography.uiMedium)
                    .foregroundStyle(TX.Colors.textPrimary)
                    .padding(.top, TX.Space.s8)
                if showsTechnical { technical(doc, segments: segments.count, report: report) }
            }
            .padding(TX.Space.s16)
        }
        .onAppear { showsTechnical = report.warning != nil }
    }

    @ViewBuilder private func technical(_ doc: Transcription, segments: Int, report: AnomalyReport) -> some View {
        if let modelId = doc.modelId {
            if let engine = ModelCatalog.descriptor(id: modelId)?.engine.badge ?? doc.engine { detail(TXL.t("details.engine", "Motor"), engine) }
            detail(TXL.t("details.technicalId", "ID técnico"), modelId)
        }
        detail(TXL.t("details.segments", "Segmentos"), TXFormat.integer(segments))
        detail(TXL.t("inspector.details.audio_coverage", "Texto en el audio"), report.textShare.map { "\(Int($0 * 100)) %" } ?? "—",
               isWarning: isLowText(report))
        Text(TXL.t("details.coverage.help", "Parte del audio que tiene texto. Los silencios y la música la bajan."))
            .font(TX.Typography.secondary)
            .foregroundStyle(TX.Colors.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
        detail(TXL.t("inspector.details.longest_empty", "Mayor parte sin texto"),
               report.longestEmptyStretch.map { TXFormat.timestamp($0.upperBound - $0.lowerBound, documentDuration: editor.documentDuration) } ?? "—",
               isWarning: isEmptyStretch(report))
        detail(TXL.t("inspector.details.repetitions", "Frases repetidas"), "\(report.repeatedSentenceCount)", isWarning: isStuck(report))
        detail(TXL.t("details.wordTimestamps", "Tiempos por palabra"),
               editor.hasWordTimestamps ? TXL.t("common.yes", "Sí") : TXL.t("common.no", "No"))
        if let url = doc.sourceURL, url.isFileURL {
            Text(TXFormat.displayPath(url.path))
                .font(TX.Typography.technical)
                .foregroundStyle(TX.Colors.textSecondary)
                .lineLimit(3)
                .truncationMode(.middle)
                .textSelection(.enabled)
        }
    }

    @ViewBuilder private func source(_ url: URL) -> some View {
        if !url.isFileURL {
            Link(destination: url) { Text(url.absoluteString).font(TX.Typography.secondary).lineLimit(2).truncationMode(.middle) }
                .accessibilityLabel(TXL.t("details.link", "Enlace"))
        } else if FileManager.default.fileExists(atPath: url.path) {
            HStack {
                Text(TXL.t("details.audio", "Audio guardado")).font(TX.Typography.secondary).foregroundStyle(TX.Colors.textSecondary)
                Spacer()
                Button(TXL.t("common.showInFinder", "Mostrar en Finder")) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                    .buttonStyle(TXBorderlessButtonStyle())
            }
        }
    }

    private func isEmptyStretch(_ report: AnomalyReport) -> Bool {
        if case .emptyStretch = report.warning { return true }
        return false
    }

    private func isLowText(_ report: AnomalyReport) -> Bool {
        if case .littleText = report.warning { return true }
        return false
    }

    private func isStuck(_ report: AnomalyReport) -> Bool {
        if case .repeatedSentences = report.warning { return true }
        return false
    }

    private func detail(_ label: String, _ value: String, isWarning: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).font(TX.Typography.secondary).foregroundStyle(TX.Colors.textSecondary)
            Spacer()
            Text(value).font(TX.Typography.secondaryMedium.digits)
                .foregroundStyle(isWarning ? TX.Colors.warning : TX.Colors.textPrimary)
                .multilineTextAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
    }
}
