import SwiftUI

extension View {
    /// What floats over the content: system glass on macOS 26 or later, a solid fill with its shadow before.
    @ViewBuilder func txFloatingSurface(in shape: some InsettableShape) -> some View {
        if #available(macOS 26.0, *) {
            glassEffect(.regular, in: shape)
        } else {
            background {
                shape.fill(TX.Colors.bgElevated)
                    .shadow(color: .black.opacity(0.28), radius: 10, y: 4)
            }
            .overlay { shape.strokeBorder(.primary.opacity(0.08), lineWidth: 1) }
        }
    }
}
