import SwiftUI

/// «Contexto» of one audio: what it is about and the names in it.
struct ContextButton: View {
    @Binding var context: String
    let audioName: String
    /// They say which model will read it.
    let settings: TranscriptionSettings
    /// Without its name, where there is no room.
    var isShort = false
    /// Only where there are more audios.
    var useInAll: (() -> Void)?
    @State private var isOpen = false

    var body: some View {
        Button { isOpen = true } label: {
            HStack(spacing: TX.Space.s8) {
                Image(systemName: context.isEmpty ? "text.badge.plus" : "text.badge.checkmark")
                if !isShort { Text(TXL.t("context.button", "Contexto")) }
            }
        }
        .buttonStyle(TXSecondaryButtonStyle(size: .small))
        .help(TXL.t("context.help", "Di de qué trata y qué nombres aparecen, para que se escriban bien"))
        .accessibilityLabel(TXL.f("context.a11y", "Contexto de %@", audioName))
        .accessibilityValue(context)
        .popover(isPresented: $isOpen, arrowEdge: .bottom) {
            ContextEditor(context: $context, audioName: audioName, settings: settings, useInAll: useInAll)
        }
    }
}

/// Where the context is written.
struct ContextField: View {
    @Binding var context: String
    let isWriting: FocusState<Bool>.Binding

    var body: some View {
        TextEditor(text: $context)
            .font(TX.Typography.ui)
            .scrollContentBackground(.hidden)
            .focused(isWriting)
            .frame(height: 96)
            .overlay(alignment: .topLeading) {
                if context.isEmpty {
                    Text(TXL.t("context.placeholder", "Reunión de Conlumen con Andrés Molina. Hablamos de SLURM, Docker y Kubernetes."))
                        .font(TX.Typography.ui)
                        .foregroundStyle(TX.Colors.textTertiary)
                        .padding(.leading, TX.Space.s4)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .padding(.vertical, TX.Space.s8)
            .txField(height: nil)
            .accessibilityLabel(TXL.t("context.button", "Contexto"))
    }
}

struct ContextEditor: View {
    @Binding var context: String
    let audioName: String
    let settings: TranscriptionSettings
    let useInAll: (() -> Void)?
    @State private var terms: [String] = []
    @FocusState private var isWriting: Bool
    @Environment(\.dismiss) private var dismiss

    private var model: ModelDescriptor? {
        ModelCatalog.descriptor(id: ModelSelection.prepare(settings, task: .files).settings.selectedModelId)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: TX.Space.s16) {
            VStack(alignment: .leading, spacing: TX.Space.s4) {
                Text(TXL.t("context.title", "¿De qué trata este audio?")).txStyle(TX.Typography.sectionTitle)
                Text(audioName).font(TX.Typography.secondary).foregroundStyle(TX.Colors.textSecondary)
                    .lineLimit(1).truncationMode(.middle)
            }
            ContextField(context: $context, isWriting: $isWriting)
            VStack(alignment: .leading, spacing: TX.Space.s8) {
                Text(note)
                    .font(TX.Typography.secondary)
                    .foregroundStyle(TX.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if !terms.isEmpty {
                    ScrollView {
                        FlowLayout(spacing: TX.Space.s8) {
                            ForEach(terms, id: \.self) { term in
                                Text(term)
                                    .font(TX.Typography.secondary)
                                    .padding(.horizontal, TX.Space.s8)
                                    .padding(.vertical, TX.Space.s4)
                                    .background(Capsule().fill(TX.Colors.bgControl))
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 76)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: TX.Space.s8) {
                if let useInAll {
                    Button(TXL.t("context.useInAll", "Usar en todos")) { useInAll(); dismiss() }
                        .buttonStyle(TXSecondaryButtonStyle())
                        .help(TXL.t("context.useInAll.help", "Pone este contexto en todos los archivos de la lista"))
                        .disabled(context.isEmpty)
                }
                Spacer()
                Button(TXL.t("common.done", "Hecho")) { dismiss() }
                    .buttonStyle(TXPrimaryButtonStyle())
                    .keyboardShortcut(.return, modifiers: .command)
            }
        }
        .padding(TX.Space.s16)
        .frame(width: 360)
        .onAppear { isWriting = true }
        .task(id: context) {
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            let text = context
            terms = await Task.detached { ContextTerms.terms(in: text) }.value
        }
    }

    /// What the model does with it: only Whisper reads sentences, and only it and the Fast models hear with the terms in mind.
    private var note: String {
        guard let model else { return "" }
        if model.engine == .whisper {
            return TXL.f("context.note.whisper", "%@ lee el texto entero y presta atención a estos nombres.", model.displayName)
        }
        guard model.engine == .parakeet, !model.isEnglishOnly else {
            return TXL.f("context.note.weak", "%@ casi no lo aprovecha: solo corrige palabras muy parecidas a estos términos. Con Rápido funciona mejor.", model.displayName)
        }
        return terms.isEmpty && !context.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? TXL.f("context.note.noTerms", "%@ no lee frases, solo nombres y términos. Escríbelos separados por comas.", model.displayName)
            : TXL.f("context.note.terms", "%@ no lee frases: usa los nombres y términos del texto.", model.displayName)
    }
}
