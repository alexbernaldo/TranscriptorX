import AppKit
import Combine
import SwiftUI

/// The time of the recording, in whole seconds: only this is drawn again with each one.
struct RecordingTime<Content: View>: View {
    @ObservedObject private var meter = SystemAudioRecorder.shared.meter
    @ViewBuilder let content: (TimeInterval) -> Content

    var body: some View { content(meter.seconds) }
}

/// The last moments of what is heard, as a wave that goes to the left. A recording can last hours, so SwiftUI does not draw it.
struct RecordingLevel: View {
    var level = SystemAudioRecorder.shared.meter.level
    let height: CGFloat

    var body: some View {
        LevelBars(level: level, color: TX.Colors.accentFill)
            .frame(width: LevelBarsView.width, height: height)
            .accessibilityHidden(true)
    }
}

private struct LevelBars: NSViewRepresentable {
    let level: CurrentValueSubject<Float, Never>
    let color: Color

    func makeNSView(context: Context) -> LevelBarsView { LevelBarsView(level: level) }

    func updateNSView(_ view: LevelBarsView, context: Context) {
        view.appearance = NSAppearance(named: context.environment.colorScheme == .dark ? .darkAqua : .aqua)
        view.color = NSColor(color)
    }
}

final class LevelBarsView: NSView {
    private static let count = 7
    private static let barWidth: CGFloat = 3
    private static let step: CGFloat = 5
    /// Below this, there is only the noise of the room.
    private static let quiet: Float = 0.12
    static let width = CGFloat(count) * step - (step - barWidth)
    private let bars = (0..<count).map { _ in CALayer() }
    private(set) var levels = [Float](repeating: 0, count: count)
    private var observation: AnyCancellable?
    var color = NSColor.clear { didSet { if color != oldValue { needsDisplay = true } } }

    init(level: CurrentValueSubject<Float, Never>) {
        super.init(frame: .zero)
        wantsLayer = true
        bars.forEach { layer?.addSublayer($0) }
        observation = level.sink { [weak self] in self?.add($0) }
    }

    required init?(coder: NSCoder) { nil }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        withoutAnimation { bars.forEach { $0.backgroundColor = color.cgColor } }
    }

    override func layout() {
        super.layout()
        withoutAnimation { bars.forEach { $0.cornerRadius = Self.barWidth / 2 } }
        show()
    }

    private func add(_ level: Float) {
        levels = levels.dropFirst() + [min(max(level, 0), 1)]
        show()
    }

    private func show() {
        withoutAnimation {
            for (index, bar) in bars.enumerated() {
                let level = levels[index], height = max(Self.barWidth, bounds.height * CGFloat(level))
                bar.frame = CGRect(x: CGFloat(index) * Self.step, y: (bounds.height - height) / 2, width: Self.barWidth, height: height)
                bar.opacity = level > Self.quiet ? 1 : 0.3
            }
        }
    }

    private func withoutAnimation(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }
}
