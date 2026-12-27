import SwiftUI

/// Follows the new text while the reader is at the end; scrolling up releases it.
struct LiveEdgeScroll<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        if #available(macOS 15.0, *) {
            TrackedLiveEdgeScroll(content: content)
        } else {
            ScrollView { content() }.defaultScrollAnchor(.bottom)
        }
    }
}

/// How far the reader is from the end of the text.
struct LiveEdge: Equatable {
    /// Closer than this counts as being at the end.
    static let margin: CGFloat = 56

    let contentHeight: CGFloat
    let distance: CGFloat

    var isAtEnd: Bool { distance < Self.margin }

    /// New text does not release the reader: only scrolling does.
    static func follows(_ wasFollowing: Bool, from old: LiveEdge, to new: LiveEdge) -> Bool {
        new.contentHeight > old.contentHeight ? wasFollowing : new.isAtEnd
    }
}

@available(macOS 15.0, *)
private struct TrackedLiveEdgeScroll<Content: View>: View {
    @ViewBuilder var content: () -> Content
    @State private var isFollowing = true
    @State private var position = ScrollPosition()

    var body: some View {
        ScrollView { content() }
            .scrollPosition($position)
            .onScrollGeometryChange(for: LiveEdge.self) { geometry in
                LiveEdge(contentHeight: geometry.contentSize.height, distance: geometry.contentSize.height - geometry.visibleRect.maxY)
            } action: { old, new in
                isFollowing = LiveEdge.follows(isFollowing, from: old, to: new)
                if isFollowing, new.distance > 1, new.contentHeight > old.contentHeight { position.scrollTo(edge: .bottom) }
            }
            .overlay(alignment: .bottom) {
                if !isFollowing {
                    Button(TXL.t("live.toEnd", "Ir al final")) { position.scrollTo(edge: .bottom) }
                        .buttonStyle(PillButtonStyle())
                        .padding(.bottom, TX.Space.s16)
                }
            }
    }
}
