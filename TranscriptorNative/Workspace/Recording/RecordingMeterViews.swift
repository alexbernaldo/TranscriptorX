import AppKit
import Combine
import SwiftUI

/// The time of the recording, in whole seconds: only this is drawn again with each one.
struct RecordingTime<Content: View>: View {
    @ObservedObject private var meter = SystemAudioRecorder.shared.meter
    @ViewBuilder let content: (TimeInterval) -> Content

    var body: some View { content(meter.seconds) }
}

/// `LevelFragments` for a recording, which can last hours: the bars follow the microphone without SwiftUI.
struct RecordingLevel: View {
    let height: CGFloat

    var body: some View {
        LevelBars(level: SystemAudioRecorder.shared.meter.level, color: TX.Colors.accentFill)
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
    static let width: CGFloat = 5 * 3 + 4 * 2
    private let bars = (0..<LevelFragments.shape.count).map { _ in CALayer() }
    private var observation: AnyCancellable?
    var color = NSColor.clear { didSet { if color != oldValue { needsDisplay = true } } }

    init(level: CurrentValueSubject<Float, Never>) {
        super.init(frame: .zero)
        wantsLayer = true
        bars.forEach { layer?.addSublayer($0) }
        observation = level.sink { [weak self] in self?.show($0) }
    }

    required init?(coder: NSCoder) { nil }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        withoutAnimation { bars.forEach { $0.backgroundColor = color.cgColor } }
    }

    override func layout() {
        super.layout()
        withoutAnimation { bars.forEach { $0.cornerRadius = 1.5 } }
        show(0)
    }

    private func show(_ level: Float) {
        withoutAnimation {
            for (index, bar) in bars.enumerated() {
                let height = LevelFragments.barHeight(index, level: level, of: bounds.height)
                bar.frame = CGRect(x: CGFloat(index) * 5, y: (bounds.height - height) / 2, width: 3, height: height)
                bar.opacity = LevelFragments.isActive(index, level: level) ? 1 : 0.3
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
