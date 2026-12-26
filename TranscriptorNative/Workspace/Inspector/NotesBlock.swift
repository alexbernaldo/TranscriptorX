import SwiftUI

/// A few lines of notes of the user.
struct NotesField: View {
    @Binding var text: String
    let placeholder: String

    var body: some View {
        TextEditor(text: $text)
            .font(TX.Typography.ui)
            .scrollContentBackground(.hidden)
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text(placeholder)
                        .font(TX.Typography.ui)
                        .foregroundStyle(TX.Colors.textTertiary)
                        .padding(.leading, 5)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .padding(.vertical, TX.Space.s8)
            .txField(height: nil)
            .accessibilityLabel(TXL.t("notes.own", "Tus notas"))
    }
}

/// «Apuntes» in the AI tab: a template, and what it finds with the minute in which it was said.
struct NotesBlock: View {
    @ObservedObject var editor: DocumentEditor
    @ObservedObject private var ai = AIController.shared
    @State private var template = NotesTemplate.preferred
    let isEnabled: Bool

    private var id: UUID { editor.id }
    private var isRunning: Bool { ai.running[id] == .notes }

    var body: some View {
        VStack(alignment: .leading, spacing: TX.Space.s8) {
            HStack(spacing: TX.Space.s8) {
                if isRunning {
                    Button(TXL.t("ai.stop", "Detener")) { ai.cancel(.notes, document: id) }.buttonStyle(TXSecondaryButtonStyle(size: .small))
                } else {
                    Button(TXL.t("notes.take", "Tomar apuntes")) {
                        NotesTemplate.preferred = template
                        ai.takeNotes(template, editor: editor)
                    }
                    .buttonStyle(TXSecondaryButtonStyle(size: .small))
                    .disabled(!isEnabled || ai.running[id] != nil || !editor.hasSegments)
                }
                Spacer(minLength: 0)
                Picker("", selection: $template) { ForEach(NotesTemplate.all) { Text($0.name).tag($0) } }
                    .labelsHidden().fixedSize().controlSize(.small)
                    .accessibilityLabel(TXL.t("notes.template", "Plantilla"))
            }
            if editor.document.ownNotes != nil || editor.document.meetingNotes == nil {
                NotesField(
                    text: Binding(get: { editor.document.ownNotes ?? "" }, set: { editor.setOwnNotes($0) }),
                    placeholder: TXL.t("notes.own.document", "Tus notas (opcional): qué te interesa de esta grabación"))
                    .frame(height: 72)
            }
            if isRunning {
                Text(TXL.f("ai.generating", "Generando con %@…", ai.providerName)).font(TX.Typography.secondary).foregroundStyle(TX.Colors.textSecondary)
                TXProgressLine(kind: .determinate(ai.notesProgress[id] ?? 0))
            } else if let error = ai.failures[id]?[.notes] {
                Text(error).font(TX.Typography.secondary).foregroundStyle(TX.Colors.error).fixedSize(horizontal: false, vertical: true)
            }
            if let notes = editor.document.meetingNotes, !isRunning { result(notes) }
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
                ForEach(section.items) { row($0) }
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

    private func row(_ item: MeetingNotes.Item) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: TX.Space.s8) {
            Button(TXFormat.timestamp(item.time, documentDuration: editor.documentDuration)) { editor.show(time: item.time) }
                .buttonStyle(.plain)
                .font(TX.Typography.timestamp)
                .foregroundStyle(TX.Colors.textSecondary)
                .underline()
                .help(TXL.t("notes.goTo", "Ir a este momento"))
            Text((item.person.map { "**\($0)** · " } ?? "").asMarkdown + AttributedString(item.text))
                .font(TX.Typography.ui)
                .foregroundStyle(TX.Colors.textPrimary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private extension String {
    var asMarkdown: AttributedString { (try? AttributedString(markdown: self, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(self) }
}
