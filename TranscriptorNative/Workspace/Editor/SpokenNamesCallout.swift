import SwiftUI

/// Tells which names the app has put because of what is said, and lets the user take them away.
struct SpokenNamesCallout: View {
    @ObservedObject var editor: DocumentEditor

    var body: some View {
        let names = editor.spokenNames
        if !names.isEmpty {
            TXCallout(icon: "text.bubble", text: text(names)) {
                Button(TXL.t("voices.review", "Revisar")) { WorkspaceState.shared.showInspector(tab: .speakers) }
                    .buttonStyle(TXBorderlessButtonStyle())
                Button(TXL.t("names.spoken.remove", "Quitar")) { editor.removeSpokenNames() }
                    .buttonStyle(TXSecondaryButtonStyle(size: .small))
                    .accessibilityLabel(TXL.t("names.spoken.remove.a11y", "Quitar los nombres"))
                TXCloseButton(label: TXL.t("names.spoken.keep", "Dejar los nombres y cerrar el aviso")) { editor.keepSpokenNames() }
            }
        }
    }

    private func text(_ names: [Int: SpokenName]) -> String {
        let list = names.sorted { $0.key < $1.key }.map(\.value.name).formatted(.list(type: .and).locale(TXL.locale))
        return TXL.f("names.spoken.notice", "Nombres puestos por lo que se dice: %@.", list)
    }
}
