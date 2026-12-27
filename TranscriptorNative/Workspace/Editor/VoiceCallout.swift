import SwiftUI

/// Voices of this document that sound like people that the user knows. Nobody gets a name until the user says so.
struct VoiceCallout: View {
    @ObservedObject var editor: DocumentEditor

    var body: some View {
        let names = editor.suggestedNames
        if !names.isEmpty {
            TXCallout(icon: "person.wave.2", text: text(names)) {
                Button(TXL.t("voices.review", "Revisar")) { WorkspaceState.shared.showInspector(tab: .speakers) }
                    .buttonStyle(TXBorderlessButtonStyle())
                Button(names.count == 1 ? TXL.t("voices.accept.one", "Poner nombre") : TXL.t("voices.accept.many", "Poner los nombres")) {
                    editor.acceptSuggestedNames(of: Array(names.keys))
                }
                .buttonStyle(TXSecondaryButtonStyle(size: .small))
                TXCloseButton(label: TXL.t("voices.dismiss", "No poner ningún nombre")) { editor.rejectSuggestedNames(of: Array(names.keys)) }
            }
        }
    }

    private func text(_ names: [Int: String]) -> String {
        if names.count == 1, let (speaker, name) = names.first {
            return TXL.f("voices.known.one", "%@ suena como %@.", editor.speakerName(speaker), name)
        }
        let list = names.sorted { $0.key < $1.key }.map(\.value).formatted(.list(type: .and).locale(TXL.locale))
        return TXL.f("voices.known.many", "Hay voces que suenan como %@.", list)
    }
}
