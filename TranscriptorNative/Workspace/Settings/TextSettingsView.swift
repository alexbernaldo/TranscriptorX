import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct TextSettingsView: View {
    @AppStorage(TextCleanupPreferences.keyEnabled) private var enabled = true
    @AppStorage(TextCleanupPreferences.keyWholeWords) private var wholeWords = true
    @AppStorage(TextCleanupPreferences.keyCaseSensitive) private var caseSensitive = false
    @AppStorage(TextCleanupPreferences.keyRemoveLeadingDash) private var removeLeadingDash = true

    @AppStorage(DoubtfulWords.enabledKey) private var marksDoubtful = true
    @AppStorage(VocabularySuggestions.key) private var suggests = true

    @State private var userIgnored: [String] = TextCleanupPreferences.userIgnored
    @State private var rejectedDefaults: [String] = TextCleanupPreferences.rejectedDefaults
    @State private var replacements: [GlobalReplaceItem] = TextCleanupPreferences.replacements
    @State private var draftIgnored = ""

    private var activeDefaults: [String] {
        let rejected = Set(rejectedDefaults.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
        return TextCleanupPreferences.defaultIgnored.filter {
            !rejected.contains($0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
        }
    }

    var body: some View {
        SettingsForm {
            // Group 1: General cleanup toggle (without header)
            SettingsGroup {
                SettingsRow(
                    label: TXL.t("settings.text.enabled", "Limpiar las transcripciones"),
                    help: TXL.t("settings.text.enabled.help", "Quita frases que el modelo inventa en silencios o con música y aplica tus reemplazos. No cambia los documentos ya guardados.")
                ) {
                    Toggle("", isOn: $enabled).toggleStyle(.switch).labelsHidden()
                }
            }

            SettingsGroup(title: TXL.t("settings.text.vocabulary", "Vocabulario")) {
                VocabularyEditor()
                SettingsRow(
                    label: TXL.t("settings.text.suggest", "Proponer las palabras que corriges"),
                    help: TXL.t("settings.text.suggest.help", "Al corregir una palabra o poner nombre a un hablante, pregunta si quieres guardarla. Nunca la guarda sola. Después de un dictado mira durante un minuto el campo donde lo pegó, y nunca los de contraseña.")
                ) {
                    Toggle("", isOn: $suggests).toggleStyle(.switch).labelsHidden()
                }
            }

            SettingsGroup(title: TXL.t("settings.text.review", "Revisión")) {
                SettingsRow(
                    label: TXL.t("settings.text.doubtful", "Subrayar las palabras dudosas"),
                    help: TXL.t("settings.text.doubtful.help", "Marca con puntos lo que el modelo no oyó con claridad. Solo con los modelos Rápido.")
                ) {
                    Toggle("", isOn: $marksDoubtful).toggleStyle(.switch).labelsHidden()
                }
            }

            // Group 2: Ignored phrases
            SettingsGroup(title: TXL.t("settings.text.ignored.group", "Frases que se ignoran")) {
                HStack(spacing: TX.Space.s8) {
                    Text(TXL.t("settings.text.ignored.custom", "Frases personalizadas"))
                        .font(TX.Typography.ui)
                        .foregroundStyle(TX.Colors.textPrimary)
                    Spacer(minLength: 12)
                    TextField("", text: $draftIgnored, prompt: Text(TXL.t("settings.text.ignored.placeholder", "Añadir frase")))
                        .textFieldStyle(.roundedBorder)
                        .labelsHidden()
                        .frame(width: 160)
                        .onSubmit(addIgnored)
                        .accessibilityLabel(TXL.t("settings.text.ignored.placeholder", "Añadir frase"))
                }

                if !userIgnored.isEmpty {
                    FlowLayout(spacing: TX.Space.s8) {
                        ForEach(userIgnored, id: \.self) { phrase in
                            RemovableTag(text: phrase) { removeUserIgnored(phrase) }
                        }
                    }
                }

                DisclosureGroup {
                    VStack(alignment: .leading, spacing: TX.Space.s8) {
                        FlowLayout(spacing: TX.Space.s8) {
                            ForEach(activeDefaults, id: \.self) { phrase in
                                RemovableTag(text: phrase) { removeDefault(phrase) }
                            }
                        }
                        .padding(.top, TX.Space.s4)

                        HStack {
                            Spacer()
                            Button(TXL.t("settings.text.resetDefaults", "Restablecer las predeterminadas")) {
                                resetDefaultIgnored()
                            }
                            .buttonStyle(TXBorderlessButtonStyle())
                            .disabled(rejectedDefaults.isEmpty)
                        }
                    }
                } label: {
                    Text(TXL.f("settings.text.defaults", "%d frases predeterminadas", TextCleanupPreferences.defaultIgnored.count))
                        .font(TX.Typography.ui)
                        .foregroundStyle(TX.Colors.textPrimary)
                }
            }

            // Group 3: Replacements
            SettingsGroup(title: TXL.t("settings.text.replacements.title", "Reemplazos")) {
                ForEach($replacements) { $item in
                    HStack(spacing: TX.Space.s8) {
                        TextField("", text: $item.original, prompt: Text(TXL.t("settings.text.replace.original", "Texto original")))
                            .textFieldStyle(.roundedBorder)
                            .labelsHidden()
                            .frame(width: 170)
                            .accessibilityLabel(TXL.t("settings.text.replace.original", "Texto original"))
                        Image(systemName: "arrow.right")
                            .font(TX.Typography.meta)
                            .foregroundStyle(TX.Colors.textTertiary)
                        TextField("", text: $item.replacement, prompt: Text(TXL.t("settings.text.replace.replacement", "Reemplazo")))
                            .textFieldStyle(.roundedBorder)
                            .labelsHidden()
                            .frame(width: 170)
                            .accessibilityLabel(TXL.t("settings.text.replace.replacement", "Reemplazo"))
                        Button {
                            deleteReplacement(item.id)
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(TXIconButtonStyle(iconSize: 12))
                        .help(TXL.t("settings.text.replace.delete", "Eliminar reemplazo"))
                        .accessibilityLabel(TXL.t("settings.text.replace.delete", "Eliminar reemplazo"))
                    }
                }

                HStack {
                    Button(TXL.t("settings.text.replace.add", "Añadir reemplazo")) {
                        addReplacement()
                    }
                    .buttonStyle(TXBorderlessButtonStyle())
                    Spacer()
                }

                SettingsRow(label: TXL.t("settings.text.replace.wholeWords", "Solo palabras completas")) {
                    Toggle("", isOn: $wholeWords).toggleStyle(.switch).labelsHidden()
                }

                SettingsRow(label: TXL.t("settings.text.replace.caseSensitive", "Distinguir mayúsculas")) {
                    Toggle("", isOn: $caseSensitive).toggleStyle(.switch).labelsHidden()
                }

                HStack(spacing: TX.Space.s8) {
                    Spacer()
                    Button(TXL.t("settings.text.import", "Importar…")) {
                        importReplacements()
                    }
                    .buttonStyle(TXSecondaryButtonStyle(size: .small))

                    Button(TXL.t("settings.text.export", "Exportar…")) {
                        exportReplacements()
                    }
                    .buttonStyle(TXSecondaryButtonStyle(size: .small))
                    .disabled(replacements.isEmpty)
                }
            }

            // Group 4: Dialogs
            SettingsGroup(title: TXL.t("settings.text.dialogs.title", "Diálogos")) {
                SettingsRow(
                    label: TXL.t("settings.text.dialogs.removeLeadingDash", "Quitar el guion inicial de cada segmento"),
                    help: TXL.t("settings.text.dialogs.removeLeadingDash.help", "Útil con subtítulos que marcan los turnos con «- ».")
                ) {
                    Toggle("", isOn: $removeLeadingDash).toggleStyle(.switch).labelsHidden()
                }
            }
        }
        .txOnChange(of: replacements) { newReplacements in
            TextCleanupPreferences.replacements = newReplacements
        }
        .onAppear {
            userIgnored = TextCleanupPreferences.userIgnored
            rejectedDefaults = TextCleanupPreferences.rejectedDefaults
            replacements = TextCleanupPreferences.replacements
        }
    }

    private func addIgnored() {
        let phrase = draftIgnored.trimmingCharacters(in: .whitespacesAndNewlines)
        draftIgnored = ""
        guard !phrase.isEmpty else { return }
        guard !userIgnored.contains(where: { $0.caseInsensitiveCompare(phrase) == .orderedSame }) else { return }
        userIgnored.append(phrase)
        TextCleanupPreferences.userIgnored = userIgnored
    }

    private func removeUserIgnored(_ phrase: String) {
        userIgnored.removeAll { $0 == phrase }
        TextCleanupPreferences.userIgnored = userIgnored
    }

    private func removeDefault(_ phrase: String) {
        let norm = phrase.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !rejectedDefaults.map({ $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }).contains(norm) else { return }
        rejectedDefaults.append(phrase)
        TextCleanupPreferences.rejectedDefaults = rejectedDefaults
    }

    private func resetDefaultIgnored() {
        rejectedDefaults.removeAll()
        TextCleanupPreferences.rejectedDefaults = []
    }

    private func addReplacement() {
        replacements.append(GlobalReplaceItem(original: "", replacement: ""))
        TextCleanupPreferences.replacements = replacements
    }

    private func deleteReplacement(_ id: UUID) {
        replacements.removeAll { $0.id == id }
        TextCleanupPreferences.replacements = replacements
    }

    private func importReplacements() {
        let panel = NSOpenPanel()
        panel.title = TXL.t("settings.text.importTitle", "Importar reemplazos")
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            let imported = try TextCleanupPreferences.importReplacements(data)
            var updated = replacements
            for item in imported {
                if let idx = updated.firstIndex(where: { $0.original.caseInsensitiveCompare(item.original) == .orderedSame }) {
                    updated[idx] = item
                } else {
                    updated.append(item)
                }
            }
            replacements = updated
            TextCleanupPreferences.replacements = updated
        } catch {
            let alert = NSAlert()
            alert.messageText = TXL.t("settings.text.importError", "No se pudo importar el archivo. Comprueba que es un JSON de reemplazos.")
            alert.alertStyle = .warning
            alert.runModal()
        }
    }

    private func exportReplacements() {
        let panel = NSSavePanel()
        panel.title = TXL.t("settings.text.exportTitle", "Exportar reemplazos")
        panel.nameFieldStringValue = TXL.t("settings.text.exportFilename", "Reemplazos de Transcriptor X.json")
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try TextCleanupPreferences.exportReplacements(replacements)
            try data.write(to: url, options: .atomic)
        } catch {
            AppLogger.shared.log("Error exporting replacements: \(error.localizedDescription)", level: .error, category: .app)
        }
    }
}

/// Names and terms every engine should spell right.
private struct VocabularyEditor: View {
    @State private var words = Vocabulary.words
    @State private var draft = ""

    var body: some View {
        VStack(alignment: .leading, spacing: TX.Space.s8) {
            HStack(spacing: TX.Space.s8) {
                VStack(alignment: .leading, spacing: TX.Space.s4) {
                    Text(TXL.t("settings.dictation.words", "Palabras que debe conocer"))
                        .font(TX.Typography.ui).foregroundStyle(TX.Colors.textPrimary)
                    Text(TXL.t("settings.dictation.words.help", "Nombres, marcas o términos técnicos, escritos como quieres verlos. Para archivos y dictado."))
                        .font(TX.Typography.secondary).foregroundStyle(TX.Colors.textSecondary)
                }
                Spacer(minLength: 12)
                TextField("", text: $draft, prompt: Text(TXL.t("settings.dictation.words.placeholder", "Añadir palabra")))
                    .textFieldStyle(.roundedBorder)
                    .labelsHidden()
                    .frame(width: 160)
                    .onSubmit(add)
                    .accessibilityLabel(TXL.t("settings.dictation.words.placeholder", "Añadir palabra"))
            }
            if !words.isEmpty {
                FlowLayout(spacing: TX.Space.s8) {
                    ForEach(words, id: \.self) { word in
                        RemovableTag(text: word) { remove(word) }
                    }
                }
            }
        }
        // The words that the app proposes are saved from other places.
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).receive(on: RunLoop.main)) { _ in
            if words != Vocabulary.words { words = Vocabulary.words }
        }
    }

    private func add() {
        let word = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        draft = ""
        guard !word.isEmpty, !words.contains(where: { $0.caseInsensitiveCompare(word) == .orderedSame }) else { return }
        words.append(word)
        Vocabulary.words = words
    }

    private func remove(_ word: String) {
        words.removeAll { $0 == word }
        Vocabulary.words = words
    }
}

private struct RemovableTag: View {
    let text: String
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Text(text).font(TX.Typography.secondary)
            Button(action: onRemove) {
                Image(systemName: "xmark")
                    .font(TX.Typography.meta)
                    .frame(width: TX.Size.controlSmall, height: TX.Size.controlSmall)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(TX.Colors.textSecondary)
            .accessibilityLabel(TXL.f("settings.text.ignored.remove", "Quitar %@", text))
        }
        .padding(.leading, TX.Space.s8)
        .background(Capsule().fill(TX.Colors.bgControl))
    }
}
