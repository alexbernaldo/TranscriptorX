import SwiftUI

/// The notes in Obsidian or any other folder, and a shortcut when a transcription ends.
struct NotesDestinationSettings: View {
    @AppStorage(NotesDestination.folderKey) private var folder = ""
    @AppStorage(NotesDestination.savesKey) private var saves = false
    @AppStorage(NotesDestination.transcriptKey) private var withTranscript = true
    @AppStorage(NotesDestination.shortcutKey) private var shortcut = ""
    @State private var isAdding = false
    @State private var failure: String?

    var body: some View {
        SettingsGroup(
            title: TXL.t("notes.destination", "Obsidian y otras apps"),
            footer: TXL.t("notes.destination.footer", "Cada nota es un archivo Markdown nuevo: nunca se escribe encima de otro. El atajo recibe ese archivo cuando termina una transcripción.")
        ) {
            SettingsRow(label: TXL.t("notes.folder", "Carpeta de las notas"), help: folder.isEmpty ? TXL.t("notes.folder.none", "Por ejemplo, la de tu bóveda de Obsidian") : TXFormat.displayPath(folder)) {
                if !folder.isEmpty {
                    Button(TXL.t("notes.folder.remove", "Quitar")) { (folder, saves) = ("", false) }.buttonStyle(TXBorderlessButtonStyle())
                }
                Button(TXL.t("common.choose", "Elegir…"), action: choose).buttonStyle(TXSecondaryButtonStyle(size: .small))
            }
            if !folder.isEmpty {
                SettingsRow(label: TXL.t("notes.folder.automatic", "Guardar una nota al terminar cada transcripción")) {
                    Toggle("", isOn: $saves).toggleStyle(.switch).labelsHidden()
                }
            }
            SettingsRow(label: TXL.t("notes.shortcut", "Atajo al terminar"), help: TXL.t("notes.shortcut.help", "El nombre de un atajo de la app Atajos. Vacío, ninguno.")) {
                TextField("", text: $shortcut).textFieldStyle(.roundedBorder).labelsHidden().frame(width: 180)
            }
            if let failure { Text(failure).font(TX.Typography.secondary).foregroundStyle(TX.Colors.error) }
            SettingsRow(label: TXL.t("shortcut.example", "Atajos de ejemplo"), help: TXL.t("shortcut.example.help", "Mandan la nota a tu canal de Slack o crean una página en Notion. Al añadirlos te piden la dirección o la clave.")) {
                ForEach(ExampleShortcut.allCases) { example in
                    Button(example.app) { add(example) }.buttonStyle(TXSecondaryButtonStyle(size: .small))
                }
            }
            .disabled(isAdding)
            if !folder.isEmpty || !shortcut.isEmpty {
                SettingsRow(label: TXL.t("notes.folder.transcript", "Incluir la transcripción entera"), help: TXL.t("notes.folder.transcript.help", "Sin ella, la nota lleva solo el resumen.")) {
                    Toggle("", isOn: $withTranscript).toggleStyle(.switch).labelsHidden()
                }
            }
        }
    }

    private func add(_ example: ExampleShortcut) {
        isAdding = true
        Task {
            defer { isAdding = false }
            do {
                try await example.add()
                if shortcut.isEmpty { shortcut = example.name }
            } catch {
                AppLogger.shared.logError(error, context: "Example shortcut", category: .app)
                failure = error.localizedDescription
            }
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url { folder = url.path }
    }
}
