import SwiftUI

/// After changing the person of a piece: offers to change the others that sound the same.
struct SimilarPiecesCallout: View {
    @ObservedObject var editor: DocumentEditor

    var body: some View {
        if let similar = editor.similarPieces {
            TXCallout(icon: "person.2.wave.2", text: TXL.n(
                "similar.text", "%d frase más suena como %@", "%d frases más suenan como %@", similar.ids.count, editor.speakerName(similar.speaker))) {
                Button(TXL.t("similar.show", "Ver")) { editor.showSimilar() }.buttonStyle(TXBorderlessButtonStyle())
                Button(TXL.f("similar.change", "Cambiar a %@", editor.speakerName(similar.speaker))) { editor.correctSimilar() }
                    .buttonStyle(TXSecondaryButtonStyle(size: .small))
                TXCloseButton(label: TXL.t("similar.dismiss", "Dejarlas como están")) { editor.dismissSimilar() }
            }
        }
    }
}
