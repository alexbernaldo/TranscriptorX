import SwiftUI

/// Something that moves without end. Core Animation draws it out of the app: with `repeatForever` or a `TimelineView`
/// the main thread would draw each frame, 60 or 120 times a second, while the user waits.
struct EndlessAnimation: NSViewRepresentable {
    enum Kind { case fragments, sweep, spinner, ring }

    let kind: Kind
    let color: Color

    func makeNSView(context: Context) -> EndlessAnimationView { EndlessAnimationView(kind: kind) }

    func updateNSView(_ view: EndlessAnimationView, context: Context) {
        view.appearance = NSAppearance(named: context.environment.colorScheme == .dark ? .darkAqua : .aqua)
        view.color = NSColor(color)
    }
}

final class EndlessAnimationView: NSView {
    private let kind: EndlessAnimation.Kind
    private let pieces: [CALayer]
    var color = NSColor.clear { didSet { if color != oldValue { needsDisplay = true } } }

    init(kind: EndlessAnimation.Kind) {
        self.kind = kind
        pieces = (0..<(kind == .fragments ? 3 : 1)).map { _ in kind == .spinner ? CAShapeLayer() : CALayer() }
        super.init(frame: .zero)
        wantsLayer = true
        pieces.forEach { layer?.addSublayer($0) }
    }

    required init?(coder: NSCoder) { nil }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for piece in pieces {
            if let shape = piece as? CAShapeLayer { shape.strokeColor = color.cgColor } else { piece.backgroundColor = color.cgColor }
        }
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        move()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // Out of a window the layers lose their animations.
        if window != nil { move() }
    }

    private func move() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        switch kind {
        case .fragments:
            for (index, piece) in pieces.enumerated() {
                piece.frame = CGRect(x: CGFloat(index) * 10, y: 0, width: 6, height: 2)
                piece.cornerRadius = 1
                let pulse = CABasicAnimation(keyPath: "opacity")
                pulse.fromValue = 0.3
                pulse.toValue = 1
                pulse.duration = 0.6
                pulse.autoreverses = true
                pulse.timeOffset = 1.2 - Double(index) * 0.15
                pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                repeatForever(pulse, on: piece)
            }
        case .sweep:
            let width = bounds.width * 0.3
            pieces[0].frame = CGRect(x: -width, y: 0, width: width, height: bounds.height)
            pieces[0].cornerRadius = bounds.height / 2
            let slide = CABasicAnimation(keyPath: "transform.translation.x")
            slide.fromValue = 0
            slide.toValue = bounds.width + width
            slide.duration = 1.2
            repeatForever(slide, on: pieces[0])
        case .spinner:
            guard let shape = pieces[0] as? CAShapeLayer else { return }
            shape.frame = bounds
            shape.path = CGPath(ellipseIn: bounds.insetBy(dx: 1, dy: 1), transform: nil)
            shape.fillColor = nil
            shape.lineWidth = 2
            shape.lineCap = .round
            shape.strokeEnd = 0.25
            let turn = CABasicAnimation(keyPath: "transform.rotation.z")
            turn.toValue = -2 * Double.pi
            turn.duration = 0.7
            repeatForever(turn, on: shape)
        case .ring:
            pieces[0].frame = bounds
            pieces[0].cornerRadius = bounds.width / 2
            pieces[0].opacity = 0
            let grow = CABasicAnimation(keyPath: "transform.scale")
            grow.fromValue = 1.0 / 3
            grow.toValue = 1
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0.32
            fade.toValue = 0
            let wave = CAAnimationGroup()
            wave.animations = [grow, fade]
            wave.animations?.forEach { $0.duration = 1.33 }
            wave.duration = 1.9
            repeatForever(wave, on: pieces[0])
        }
    }

    private func repeatForever(_ animation: CAAnimation, on piece: CALayer) {
        animation.repeatCount = .infinity
        piece.add(animation, forKey: "endless")
    }
}
