import SwiftUI

/// A few lines of notes of the user.
struct NotesField: View {
    @Binding var text: String
    let placeholder: String
    /// A page to write on, without a box.
    var isPage = false

    var body: some View {
        TextEditor(text: $text)
            .font(isPage ? TX.Typography.transcript : TX.Typography.ui)
            .scrollContentBackground(.hidden)
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text(placeholder)
                        .font(isPage ? TX.Typography.transcript : TX.Typography.ui)
                        .foregroundStyle(TX.Colors.textTertiary)
                        .padding(.leading, TX.Space.s4)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .modifier(NotesFrame(isPage: isPage))
            .accessibilityLabel(TXL.t("notes.own", "Tus notas"))
    }
}

private struct NotesFrame: ViewModifier {
    let isPage: Bool

    func body(content: Content) -> some View {
        if isPage { content } else { content.padding(.vertical, TX.Space.s8).txField(height: nil) }
    }
}

/// The summary of a document. «General» is a text; the templates look for something, with the minute in which it was said.
struct SummaryBlock: View {
    private static let general = "general"
    private static let lastKey = "ai.summary.kind"

    @ObservedObject var editor: DocumentEditor
    @ObservedObject private var ai = AIController.shared
    @AppStorage(AIController.summarisesAlwaysKey) private var summarisesAlways = false
    @State private var kind: String
    let isEnabled: Bool

    init(editor: DocumentEditor, isEnabled: Bool) {
        self.editor = editor
        self.isEnabled = isEnabled
        let document = editor.document
        // What there is or, without anything, what was used the last time.
        _kind = State(initialValue: document.meetingNotes?.template ?? (document.aiSummary?.isEmpty == false ? Self.general : nil)
            ?? UserDefaults.standard.string(forKey: Self.lastKey) ?? Self.general)
    }

    private var id: UUID { editor.id }
    private var template: NotesTemplate? { NotesTemplate.all.first { $0.id == kind } }
    private var task: AIController.AITask { template == nil ? .summary : .notes }
    private var isRunning: Bool { ai.running[id] == task }
    private var summary: String? { template == nil ? editor.document.aiSummary.flatMap { $0.isEmpty ? nil : $0 } : nil }
    private var notes: MeetingNotes? { editor.document.meetingNotes.flatMap { $0.template == kind ? $0 : nil } }
    private var hasResult: Bool { summary != nil || notes != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: TX.Space.s16) {
            HStack(spacing: TX.Space.s8) {
                Picker("", selection: $kind) {
                    Text(TXL.t("notes.template.general", "General")).tag(Self.general)
                    ForEach(NotesTemplate.all) { Text($0.name).tag($0.id) }
                }
                .labelsHidden().fixedSize()
                .accessibilityLabel(TXL.t("notes.template", "Plantilla"))
                Spacer(minLength: 0)
                action
            }
            if template != nil, editor.document.ownNotes != nil || !hasResult {
                NotesField(
                    text: Binding(get: { editor.document.ownNotes ?? "" }, set: { editor.setOwnNotes($0) }),
                    placeholder: TXL.t("notes.own.document", "Tus notas (opcional): qué te interesa de esta grabación"))
                    .frame(height: 72)
            }
            if isRunning {
                VStack(alignment: .leading, spacing: TX.Space.s8) {
                    Text(TXL.f("ai.generating", "Generando con %@…", ai.providerName)).font(TX.Typography.secondary).foregroundStyle(TX.Colors.textSecondary)
                    TXProgressLine(kind: template == nil ? .indeterminate : .determinate(ai.notesProgress[id] ?? 0))
                }
            } else if let error = ai.failures[id]?[task] {
                Text(error).font(TX.Typography.secondary).foregroundStyle(TX.Colors.error).fixedSize(horizontal: false, vertical: true)
            }
            if !isRunning {
                if let summary {
                    SummaryText(markdown: summary).lineSpacing(4).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    CopyButton { summary }.buttonStyle(TXSecondaryButtonStyle(size: .small))
                } else if let notes {
                    result(notes)
                }
            }
            Toggle(TXL.t("ai.summary.always", "Resumir siempre al terminar"), isOn: $summarisesAlways)
                .toggleStyle(.checkbox)
                .font(TX.Typography.secondary)
                .help(TXL.t("ai.summary.always.help", "Cada transcripción nueva se guarda con su resumen."))
        }
        // What has just arrived is what is shown.
        .onChange(of: editor.document.meetingNotes) { _, notes in if let notes { kind = notes.template } }
        .onChange(of: editor.document.aiSummary) { _, summary in if summary?.isEmpty == false { kind = Self.general } }
    }

    @ViewBuilder private var action: some View {
        if isRunning {
            Button(TXL.t("ai.stop", "Detener")) { ai.cancel(task, document: id) }.buttonStyle(TXSecondaryButtonStyle())
        } else {
            let isOff = !isEnabled || ai.running[id] != nil || (template != nil && !editor.hasSegments)
            if hasResult {
                Button(TXL.t("ai.regenerate", "Volver a generar"), action: run).buttonStyle(TXSecondaryButtonStyle()).disabled(isOff)
            } else {
                Button(TXL.t("ai.summarize", "Resumir"), action: run).buttonStyle(TXPrimaryButtonStyle()).disabled(isOff)
            }
        }
    }

    private func run() {
        UserDefaults.standard.set(kind, forKey: Self.lastKey)
        if let template {
            NotesTemplate.preferred = template
            ai.takeNotes(template, editor: editor)
        } else {
            ai.run(.summary, editor: editor)
        }
    }

    @ViewBuilder private func result(_ notes: MeetingNotes) -> some View {
        if notes.isEmpty {
            Text(TXL.t("notes.nothing", "No he encontrado nada para esta plantilla que diga el texto.")).font(TX.Typography.secondary)
                .foregroundStyle(TX.Colors.textSecondary).fixedSize(horizontal: false, vertical: true)
        } else {
            if let summary = notes.summary {
                Text(summary).font(TX.Typography.ui).lineSpacing(4).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(notes.sections.filter { !$0.items.isEmpty }, id: \.title) { section in
                TXGroupHeader(title: section.title)
                ForEach(section.items) { row($0, isTask: notes.isTasks(section)) }
            }
            HStack {
                CopyButton { NotesMarkdown.text(of: editor.document) }.buttonStyle(TXSecondaryButtonStyle(size: .small))
                if NotesDestination.folder != nil {
                    Button(TXL.t("notes.save", "Guardar nota"), action: saveNote).buttonStyle(TXBorderlessButtonStyle())
                }
            }
        }
    }

    private func saveNote() {
        do {
            let file = try NotesDestination.save(editor.document)
            WorkspaceState.shared.showToast(ToastItem(
                icon: .success, text: TXL.f("notes.saved", "Guardada como %@", file.lastPathComponent),
                actionTitle: TXL.t("common.showInFinder", "Mostrar en Finder"), action: { NSWorkspace.shared.activateFileViewerSelecting([file]) }))
        } catch {
            WorkspaceState.shared.showToast(ToastItem(icon: .error, text: error.localizedDescription, duration: 8))
        }
    }

    private func row(_ item: MeetingNotes.Item, isTask: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: TX.Space.s8) {
            Button(TXFormat.timestamp(item.time, documentDuration: editor.documentDuration)) { editor.show(time: item.time) }
                .buttonStyle(.plain)
                .font(TX.Typography.timestamp)
                .foregroundStyle(TX.Colors.textSecondary)
                .underline()
                .help(TXL.t("notes.goTo", "Ir a este momento"))
            VStack(alignment: .leading, spacing: isTask ? TX.Space.s4 : 0) {
                Text((isTask ? "" : item.person.map { "**\($0)** · " } ?? "").asMarkdown + AttributedString(item.text))
                    .font(TX.Typography.ui)
                    .foregroundStyle(TX.Colors.textPrimary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                if isTask { TaskOwner(editor: editor, item: item).padding(.leading, -TX.Space.s4) }
            }
        }
    }
}

/// Who does a task. Without anyone, it asks.
private struct TaskOwner: View {
    @ObservedObject var editor: DocumentEditor
    let item: MeetingNotes.Item
    @State private var isWriting = false
    @State private var name = ""

    var body: some View {
        Menu {
            ForEach(editor.possibleOwners, id: \.self) { person in
                Toggle(person, isOn: Binding(get: { item.person == person }, set: { _ in editor.setOwner(person, of: item.id) }))
            }
            Divider()
            Button(TXL.t("task.owner.other", "Otra persona…")) { name = ""; isWriting = true }
            if item.person != nil { Button(TXL.t("task.owner.none", "Nadie")) { editor.setOwner(nil, of: item.id) } }
        } label: {
            Label(item.person ?? TXL.t("task.owner.ask", "¿Quién?"), systemImage: item.person == nil ? "person.badge.plus" : "person")
                .font(TX.Typography.secondary)
        }
        .menuStyle(.borderlessButton)
        .tint(TX.Colors.textSecondary)
        .fixedSize()
        .accessibilityLabel(TXL.t("task.owner.a11y", "Quién hace esta tarea"))
        .accessibilityValue(item.person ?? TXL.t("task.owner.none", "Nadie"))
        .popover(isPresented: $isWriting, arrowEdge: .bottom) {
            HStack(spacing: TX.Space.s8) {
                TextField(TXL.t("export.name", "Nombre"), text: $name).txField().frame(width: 160).onSubmit(save)
                Button(TXL.t("common.save", "Guardar"), action: save).buttonStyle(TXPrimaryButtonStyle()).disabled(trimmed.isEmpty)
            }
            .padding(TX.Space.s16)
        }
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func save() {
        guard !trimmed.isEmpty else { return }
        editor.setOwner(trimmed, of: item.id)
        isWriting = false
    }
}

private extension String {
    var asMarkdown: AttributedString { (try? AttributedString(markdown: self, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(self) }
}
