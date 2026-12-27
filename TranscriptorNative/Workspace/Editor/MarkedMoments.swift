import SwiftUI

/// The moments that were marked while it was recorded, each one with its star, its minute and what was being said.
struct MarkedMoments: View {
    @ObservedObject var editor: DocumentEditor
    @State private var showsAll = false

    /// More would push the text out of the window.
    private static let limit = 4

    var body: some View {
        let marks = editor.document.marks ?? []
        if !marks.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array((showsAll ? marks : Array(marks.prefix(Self.limit))).enumerated()), id: \.offset) { _, mark in row(mark) }
                if marks.count > Self.limit, !showsAll {
                    Button(TXL.f("marks.all", "Ver los %d momentos", marks.count)) { showsAll = true }
                        .buttonStyle(TXBorderlessButtonStyle())
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(TXL.t("marks.title", "Momentos marcados"))
        }
    }

    private func row(_ mark: TimeInterval) -> some View {
        Button { editor.go(toMark: mark) } label: {
            HStack(spacing: TX.Space.s8) {
                Image(systemName: "star.fill").font(TX.Typography.meta).foregroundStyle(TX.Colors.accentText).accessibilityHidden(true)
                Text(TXFormat.timestamp(mark, documentDuration: editor.documentDuration))
                    .txStyle(TX.Typography.timestamp)
                    .foregroundStyle(TX.Colors.textSecondary)
                Text(editor.document.segmentIndex(at: mark).flatMap { editor.document.segments?[$0].text } ?? "")
                    .font(TX.Typography.ui)
                    .foregroundStyle(TX.Colors.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, TX.Space.s8)
            .frame(minHeight: TX.Size.minHit)
        }
        .buttonStyle(TXRowButtonStyle())
        .help(TXL.t("marks.go", "Ir a este momento"))
        .contextMenu { Button(TXL.t("marks.remove", "Quitar la marca")) { editor.remove(mark: mark) } }
    }
}
