import SwiftUI
import UniformTypeIdentifiers

/// Which style each app has.
struct DictationStylesSettings: View {
    @AppStorage(DictationStyle.isOnKey) private var isOn = false
    @ObservedObject private var ai = AIController.shared
    @State private var apps: [(id: String, name: String)] = []

    var body: some View {
        SettingsGroup(
            title: TXL.t("dictation.styles.title", "Estilo según la app"),
            footer: TXL.t("dictation.styles.footer", "Mensaje, Correo y Notas ordenan la puntuación y las líneas con la IA, sin cambiar tus palabras. Si tarda más de un segundo, se pega lo que has dictado. Código y Literal no usan IA. La app solo mira qué app está delante, nunca su contenido.")
        ) {
            SettingsRow(label: TXL.t("dictation.styles.toggle", "Escribir según la app"), help: TXL.t("dictation.styles.help", "Un correo con párrafos, un mensaje sin punto final, una lista en Notas.")) {
                Toggle("", isOn: $isOn).toggleStyle(.switch).labelsHidden()
            }
            if isOn {
                ForEach(apps, id: \.id) { app in
                    SettingsRow(label: app.name) {
                        if DictationStyle.isAdded(app.id) {
                            Button { DictationStyle.remove(app.id); reload() } label: { Image(systemName: "minus.circle") }
                                .buttonStyle(TXIconButtonStyle(iconSize: 12))
                                .help(TXL.f("dictation.styles.remove", "Quitar %@", app.name))
                                .accessibilityLabel(TXL.f("dictation.styles.remove", "Quitar %@", app.name))
                        }
                        Picker("", selection: Binding(
                            get: { DictationStyle.style(of: app.id) },
                            set: { DictationStyle.set($0, for: app.id); reload() })
                        ) {
                            Text(TXL.t("dictation.style.none", "Sin estilo")).tag(DictationStyle?.none)
                            ForEach(DictationStyle.allCases) { Text($0.title).tag(DictationStyle?.some($0)) }
                        }
                        .labelsHidden().fixedSize()
                    }
                }
                Button(TXL.t("dictation.styles.add", "Añadir app…"), action: add).buttonStyle(TXSecondaryButtonStyle(size: .small))
                ProcessingLine(work: .ai, place: ai.place)
                CloudPermissionNotice()
                if case .unavailable = ai.availability {
                    Text(TXL.t("dictation.styles.noAI", "Sin una IA disponible, Correo y Notas se pegan como los dictas. Elígela en Ajustes › IA."))
                        .font(TX.Typography.secondary)
                        .foregroundStyle(TX.Colors.warning)
                }
            }
        }
        .onAppear(perform: reload)
    }

    private func reload() { apps = DictationStyle.apps() }

    private func add() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        guard panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier else { return }
        if DictationStyle.style(of: id) == nil { DictationStyle.set(.message, for: id) }
        reload()
    }
}
