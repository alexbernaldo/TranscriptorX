import SwiftUI

/// Voices of this document that sound like people that the user knows. Nobody gets a name until the user says so.
struct VoiceCallout: View {
    @ObservedObject var editor: DocumentEditor

    var body: some View {
        let names = editor.suggestedNames
        if !names.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: TX.Space.s8) {
                Image(systemName: "person.wave.2")
                    .foregroundStyle(TX.Colors.textSecondary)
                    .font(TX.Typography.secondary)
                    .accessibilityHidden(true)
                Text(text(names))
                    .font(TX.Typography.secondary)
                    .foregroundStyle(TX.Colors.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: TX.Space.s8)
                Button(TXL.t("voices.review", "Revisar")) { WorkspaceState.shared.showInspector(tab: .speakers) }
                    .buttonStyle(TXBorderlessButtonStyle())
                Button(names.count == 1 ? TXL.t("voices.accept.one", "Poner nombre") : TXL.t("voices.accept.many", "Poner los nombres")) {
                    editor.acceptSuggestedNames(of: Array(names.keys))
                }
                .buttonStyle(TXSecondaryButtonStyle(size: .small))
                Button { editor.rejectSuggestedNames(of: Array(names.keys)) } label: { Image(systemName: "xmark") }
                    .buttonStyle(TXIconButtonStyle(iconSize: 12))
                    .help(TXL.t("voices.dismiss", "No poner ningún nombre"))
                    .accessibilityLabel(TXL.t("voices.dismiss", "No poner ningún nombre"))
            }
            .padding(.vertical, TX.Space.s4)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(RoundedRectangle(cornerRadius: TX.Radius.row, style: .continuous).strokeBorder(TX.Colors.border))
            .accessibilityElement(children: .contain)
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
