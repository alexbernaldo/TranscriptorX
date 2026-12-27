import SwiftUI

/// Hears a recording again with a bigger model and with what the user says of it.
struct ImproveButton: View {
    @ObservedObject var editor: DocumentEditor
    let isShort: Bool
    @State private var isOpen = false

    var body: some View {
        let title = TXL.t("improve.button", "Mejorar transcripción")
        Button { isOpen = true } label: {
            HStack(spacing: TX.Space.s8) {
                Image(systemName: "waveform.badge.magnifyingglass").accessibilityHidden(true)
                if !isShort { Text(title) }
            }
        }
        .buttonStyle(TXSecondaryButtonStyle(size: .small))
        .help(TXL.t("improve.help", "Vuelve a escuchar la grabación y acierta más en las palabras"))
        .accessibilityLabel(title)
        .popover(isPresented: $isOpen, arrowEdge: .bottom) { ImproveOptions(document: editor.document) }
    }
}

/// In the place of the other one, once it is improved and until the app is closed.
struct UndoImprovementButton: View {
    let id: UUID
    let isShort: Bool
    @ObservedObject private var jobs = JobManager.shared

    var body: some View {
        if jobs.beforeImproving[id] != nil {
            let title = TXL.t("improve.undo", "Revertir mejora")
            Button { jobs.undoImprovement(of: id) } label: {
                HStack(spacing: TX.Space.s8) {
                    Image(systemName: "arrow.uturn.backward").accessibilityHidden(true)
                    if !isShort { Text(title) }
                }
            }
            .buttonStyle(TXSecondaryButtonStyle(size: .small))
            .help(TXL.t("improve.undo.help", "Vuelve al texto de antes de mejorar, hasta que cierres la app. Quita los cambios que hayas hecho después."))
            .accessibilityLabel(title)
        }
    }
}

struct ImproveOptions: View {
    let document: Transcription
    @State private var context: String
    @State private var detectsSpeakers: Bool
    @State private var people = 2
    @State private var preset = ""
    @FocusState private var isWriting: Bool
    @Environment(\.dismiss) private var dismiss

    init(document: Transcription, detectsSpeakers: Bool = true) {
        self.document = document
        _detectsSpeakers = State(initialValue: detectsSpeakers)
        _context = State(initialValue: document.context ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: TX.Space.s16) {
            Text(TXL.t("improve.button", "Mejorar transcripción")).txStyle(TX.Typography.sectionTitle)
            VStack(alignment: .leading, spacing: TX.Space.s8) {
                Text(TXL.t("context.button", "Contexto")).font(TX.Typography.ui)
                ContextField(context: $context, isWriting: $isWriting)
            }
            VStack(alignment: .leading, spacing: TX.Space.s8) {
                option(TXL.t("improve.speakers", "Detectar hablantes")) {
                    Toggle("", isOn: $detectsSpeakers).toggleStyle(.switch).controlSize(.small).labelsHidden()
                        .accessibilityLabel(TXL.t("improve.speakers", "Detectar hablantes"))
                }
                if !detectsSpeakers {
                    option(TXL.t("improve.people", "Número de hablantes")) {
                        Picker("", selection: $people) {
                            ForEach(1...SpeakerCountPicker.counts.upperBound, id: \.self) { Text("\($0)").tag($0) }
                        }
                        .labelsHidden()
                        .fixedSize()
                        .accessibilityLabel(TXL.t("improve.people", "Número de hablantes"))
                    }
                }
                option(TXL.t("improve.preset", "Perfil (opcional)")) {
                    Picker("", selection: $preset) {
                        Text(TXL.t("preset.none", "Ninguno")).tag("")
                        ForEach(QuickSettingsModel.presetIds, id: \.self) { Text(QuickSettingsModel.presetTitle($0) ?? $0).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .accessibilityLabel(TXL.t("preset.a11y", "Perfil"))
                }
            }
            HStack(spacing: TX.Space.s16) {
                Text(TXL.t("improve.note", "Sustituye el texto y los cambios que hayas hecho en él."))
                    .font(TX.Typography.secondary)
                    .foregroundStyle(TX.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button(TXL.t("improve.confirm", "Mejorar")) {
                    dismiss()
                    JobManager.shared.improve(document, context: context, people: detectsSpeakers ? nil : people, preset: preset)
                }
                .buttonStyle(TXPrimaryButtonStyle())
                .fixedSize()
                .keyboardShortcut(.return, modifiers: .command)
            }
        }
        .padding(TX.Space.s16)
        .frame(width: 360)
        .onAppear { isWriting = true }
    }

    private func option(_ title: String, @ViewBuilder control: () -> some View) -> some View {
        HStack(spacing: TX.Space.s8) {
            Text(title).font(TX.Typography.ui).foregroundStyle(TX.Colors.textPrimary).accessibilityHidden(true)
            Spacer(minLength: 0)
            control()
        }
        .frame(minHeight: TX.Size.minHit)
    }
}
