import SwiftUI
import AppKit

/// cubic-bezier(x1, y1, x2, y2) evaluated at time fraction t (the symbol is drawn by time).
struct CubicBezier {
    let x1, y1, x2, y2: Double

    func callAsFunction(_ t: Double) -> Double {
        let t = min(max(t, 0), 1)
        // Solve x(u) = t with Newton steps, then return y(u).
        var u = t
        for _ in 0..<8 {
            let x = bez(u, x1, x2) - t
            let dx = dbez(u, x1, x2)
            if abs(x) < 1e-5 || dx == 0 { break }
            u -= x / dx
            u = min(max(u, 0), 1)
        }
        return bez(u, y1, y2)
    }

    private func bez(_ u: Double, _ a: Double, _ b: Double) -> Double {
        let iu = 1 - u
        return 3 * iu * iu * u * a + 3 * iu * u * u * b + u * u * u
    }
    private func dbez(_ u: Double, _ a: Double, _ b: Double) -> Double {
        let iu = 1 - u
        return 3 * iu * iu * a + 6 * iu * u * (b - a) + 3 * u * u * (1 - b)
    }

    static let enter = CubicBezier(x1: 0.23, y1: 1, x2: 0.32, y2: 1)
    static let draw = CubicBezier(x1: 0.77, y1: 0, x2: 0.175, y2: 1)
}

/// Progress of a segment [start, end] (ms) of the timeline at `ms`, eased.
func timelineProgress(_ ms: Double, _ start: Double, _ end: Double, _ curve: CubicBezier) -> CGFloat {
    CGFloat(curve((ms - start) / (end - start)))
}

/// The symbol of Inicio. After launch it draws itself once in its place, with everything else already usable.
struct HomeMark: View {
    private static var hasDrawn = false
    private static let length = 420.0
    @State private var start: Date?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if let start {
                TimelineView(.animation) { context in symbol(at: context.date.timeIntervalSince(start) * 1000) }
            } else {
                symbol(at: Self.length)
            }
        }
        .task {
            guard !Self.hasDrawn, !reduceMotion else { return }
            Self.hasDrawn = true
            start = Date()
            try? await Task.sleep(for: .milliseconds(Self.length))
            start = nil
        }
        .accessibilityHidden(true)
    }

    private func symbol(at time: Double) -> some View {
        CruceSymbol(style: .mono(TX.Colors.textTertiary), reduced: false,
                    dotProgress: timelineProgress(time, 0, 100, .enter), fragmentProgress: timelineProgress(time, 40, 140, .enter),
                    continuousProgress: timelineProgress(time, 80, 320, .enter), strokeAProgress: timelineProgress(time, 180, Self.length, .enter))
    }
}

/// First launch variant (spec 9.4): 1400 ms, fragments offset by 140 ms, 400 ms strokes, stays at 64 pt.
struct WelcomeSymbol: View {
    @State private var start = Date()
    @State private var isDrawn = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(paused: reduceMotion || isDrawn)) { context in
            let ms = reduceMotion || isDrawn ? 10_000 : context.date.timeIntervalSince(start) * 1000
            CruceSymbol(style: .brand, reduced: false,
                        dotProgress: timelineProgress(ms, 0, 200, .enter),
                        fragmentProgress: timelineProgress(ms, 140, 340, .enter),
                        continuousProgress: timelineProgress(ms, 280, 680, .draw),
                        strokeAProgress: timelineProgress(ms, 420, 820, .draw))
        }
        .frame(width: 64, height: 64)
        .task {
            start = Date()
            try? await Task.sleep(for: .milliseconds(1000))
            isDrawn = true
        }
        .accessibilityHidden(true)
    }
}
