import SwiftUI
import AppKit

// MARK: - Button families (spec 3.4)
//
// Shared states: hover = bg.hover or one step lighter; pressed = bg.pressed or orange.700;
// focus = system ring in the accent colour; disabled = text.disabled and 50 % fill, no hover.
// Pressed is immediate; release eases out in 120 ms (spec 9.5).

enum TXButtonSize {
    case small, regular, large
    var height: CGFloat {
        switch self {
        case .small: return TX.Size.controlSmall
        case .regular: return TX.Size.control
        case .large: return TX.Size.controlLarge
        }
    }
    var horizontalPadding: CGFloat { self == .large ? 18 : (self == .small ? 10 : 14) }
}

struct HoverTracking<Content: View>: View {
    let content: (Bool) -> Content
    @State private var hovering = false
    var body: some View {
        content(hovering)
            .onHover { hovering = $0 }
    }
}

struct TXPrimaryButtonStyle: ButtonStyle {
    var size: TXButtonSize = .regular
    var fullWidth = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        HoverTracking { hovering in
            configuration.label
                .font(TX.Typography.uiSemibold)
                .foregroundStyle(isEnabled ? TX.Colors.inkOnAccent : TX.Colors.inkOnAccent.opacity(0.6))
                .lineLimit(1)
                .padding(.horizontal, size.horizontalPadding)
                .frame(minHeight: size.height)
                .frame(maxWidth: fullWidth ? .infinity : nil)
                .background(
                    RoundedRectangle(cornerRadius: TX.Radius.control, style: .continuous)
                        .fill(fill(pressed: configuration.isPressed, hovering: hovering))
                )
                .contentShape(Rectangle())
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
                .animation(configuration.isPressed ? nil : TX.Motion.release, value: configuration.isPressed)
                .animation(TX.Motion.hover, value: hovering)
        }
    }

    private func fill(pressed: Bool, hovering: Bool) -> Color {
        guard isEnabled else { return TX.Colors.accentFill.opacity(0.5) }
        if pressed { return TX.Colors.accentFillPressed }
        return hovering ? TX.Colors.accentFillHover : TX.Colors.accentFill
    }
}

struct TXSecondaryButtonStyle: ButtonStyle {
    var size: TXButtonSize = .regular
    var destructive = false
    var fullWidth = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        HoverTracking { hovering in
            configuration.label
                .font(TX.Typography.ui)
                .foregroundStyle(foreground)
                .lineLimit(1)
                .padding(.horizontal, size.horizontalPadding)
                .frame(minHeight: size.height)
                .frame(maxWidth: fullWidth ? .infinity : nil)
                .background(
                    RoundedRectangle(cornerRadius: TX.Radius.control, style: .continuous)
                        .fill(isEnabled ? (hovering ? TX.Colors.bgControlHover : TX.Colors.bgControl) : TX.Colors.bgControl.opacity(0.5))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: TX.Radius.control, style: .continuous)
                        .fill(configuration.isPressed && isEnabled ? TX.Colors.bgPressed : .clear)
                )
                .contentShape(Rectangle())
                .animation(configuration.isPressed ? nil : TX.Motion.release, value: configuration.isPressed)
                .animation(TX.Motion.hover, value: hovering)
        }
    }

    private var foreground: Color {
        guard isEnabled else { return TX.Colors.textDisabled }
        return destructive ? TX.Colors.error : TX.Colors.textPrimary
    }
}

/// Only text until hover. Tertiary actions and links.
struct TXBorderlessButtonStyle: ButtonStyle {
    var tint: Color = TX.Colors.textPrimary
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        HoverTracking { hovering in
            configuration.label
                .font(TX.Typography.uiMedium)
                .foregroundStyle(isEnabled ? tint : TX.Colors.textDisabled)
                .lineLimit(1)
                .padding(.horizontal, TX.Space.s8)
                .frame(minHeight: TX.Size.minHit)
                .background(
                    RoundedRectangle(cornerRadius: TX.Radius.control, style: .continuous)
                        .fill(configuration.isPressed ? TX.Colors.bgPressed : (hovering && isEnabled ? TX.Colors.bgHover : .clear))
                )
                .contentShape(Rectangle())
                .animation(TX.Motion.hover, value: hovering)
        }
    }
}

/// 28 × 28 pt icon button. Callers must add `.help(...)` with the shortcut (mandatory tooltip).
struct TXIconButtonStyle: ButtonStyle {
    var iconSize: CGFloat = TX.Size.iconToolbar
    var isActive = false
    var tint: Color? = nil
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        HoverTracking { hovering in
            configuration.label
                .font(.system(size: iconSize * TX.Typography.scale, weight: .regular))
                .foregroundStyle(foreground)
                .frame(width: TX.Size.minHit, height: TX.Size.minHit)
                .background(
                    RoundedRectangle(cornerRadius: TX.Radius.control, style: .continuous)
                        .fill(configuration.isPressed ? TX.Colors.bgPressed : (hovering && isEnabled ? TX.Colors.bgHover : .clear))
                )
                .contentShape(Rectangle())
                .animation(TX.Motion.hover, value: hovering)
        }
    }

    private var foreground: Color {
        guard isEnabled else { return TX.Colors.textDisabled }
        if let tint { return tint }
        return isActive ? TX.Colors.textPrimary : TX.Colors.textSecondary
    }
}

/// Full-width row button (history, settings lists): responds on its whole width.
struct TXRowButtonStyle: ButtonStyle {
    var isSelected = false
    var listFocused = true

    func makeBody(configuration: Configuration) -> some View {
        HoverTracking { hovering in
            configuration.label
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: TX.Radius.row, style: .continuous)
                        .fill(background(pressed: configuration.isPressed, hovering: hovering))
                )
                .contentShape(Rectangle())
        }
    }

    private func background(pressed: Bool, hovering: Bool) -> Color {
        if isSelected { return listFocused ? TX.Colors.selectionRow : TX.Colors.selectionRowInactive }
        if pressed { return TX.Colors.bgPressed }
        return hovering ? TX.Colors.bgHover : .clear
    }
}

// MARK: - Status tag (18 pt, radius 4, 11 Medium, fill 14 %)

enum TXTagKind {
    case neutral, success, warning, error

    var color: Color {
        switch self {
        case .neutral: return TX.Colors.textSecondary
        case .success: return TX.Colors.success
        case .warning: return TX.Colors.warning
        case .error: return TX.Colors.error
        }
    }
}

struct TXStatusTag: View {
    let text: String
    var kind: TXTagKind = .neutral

    var body: some View {
        Text(text)
            .font(TX.Typography.meta)
            .foregroundStyle(kind == .neutral ? TX.Colors.textSecondary : TX.Colors.textPrimary)
            .lineLimit(1)
            .padding(.horizontal, TX.Space.s8)
            .frame(height: 18)
            .background(
                RoundedRectangle(cornerRadius: TX.Radius.tag, style: .continuous)
                    .fill(kind.color.opacity(0.14))
            )
    }
}

/// Chip used for AI tags and settings summaries (radius 4, 11 Medium).
struct TXChip: View {
    let text: String
    var body: some View {
        Text(text)
            .font(TX.Typography.meta)
            .foregroundStyle(TX.Colors.textSecondary)
            .lineLimit(1)
            .padding(.horizontal, TX.Space.s8)
            .frame(height: 18)
            .background(RoundedRectangle(cornerRadius: TX.Radius.tag, style: .continuous).fill(TX.Colors.bgControl))
    }
}

// MARK: - Progress (spec 3.4 + 8.2 rule: never simulate a percentage)

enum TXProgressKind: Equatable {
    /// Process reports progress.
    case determinate(Double)
    /// Working without a measure.
    case indeterminate
    /// Waiting for its turn or a resource: static dashed track.
    case waiting
}

struct TXProgressLine: View {
    var kind: TXProgressKind
    var height: CGFloat = 3
    var tint: Color = TX.Colors.accentFill
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                switch kind {
                case .determinate(let value):
                    Capsule().fill(TX.Colors.bgControl)
                    Capsule().fill(tint)
                        .frame(width: max(height, geo.size.width * CGFloat(min(max(value, 0), 1))))
                case .indeterminate:
                    Capsule().fill(TX.Colors.bgControl)
                    if reduceMotion {
                        Capsule().fill(tint).frame(width: geo.size.width * 0.3, height: height).offset(x: geo.size.width * 0.35)
                    } else {
                        EndlessAnimation(kind: .sweep, color: tint)
                    }
                case .waiting:
                    DashedTrack(height: height)
                }
            }
            .clipShape(Capsule())
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// Static dashed track: 6 pt fragments and 4 pt gaps.
struct DashedTrack: View {
    var height: CGFloat = 3
    var color: Color = TX.Colors.border
    var body: some View {
        GeometryReader { geo in
            Path { p in
                p.move(to: CGPoint(x: 0, y: height / 2))
                p.addLine(to: CGPoint(x: geo.size.width, y: height / 2))
            }
            .stroke(color, style: StrokeStyle(lineWidth: height, dash: [6, 4]))
        }
        .frame(height: height)
    }
}

// MARK: - Fragments indicator (waiting for next live segment, AI streaming)

/// Three 6 pt horizontal fragments that pulse in opacity (1.2 s cycle, 150 ms offset).
/// Static at 60 % with Reduce Motion.
struct WaitingFragments: View {
    var color: Color = TX.Colors.textTertiary
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if reduceMotion {
                HStack(spacing: TX.Space.s4) {
                    ForEach(0..<3, id: \.self) { _ in Capsule().fill(color).opacity(0.6).frame(width: 6, height: 2) }
                }
            } else {
                EndlessAnimation(kind: .fragments, color: color)
            }
        }
        .frame(width: 26, height: 2)
        .accessibilityHidden(true)
    }
}

// MARK: - Speaker mark (shape + colour)

struct SpeakerMark: View {
    let index: Int
    var size: CGFloat = 8

    var body: some View {
        SpeakerShape(kind: TX.Speakers.shape(index))
            .fill(TX.Speakers.color(index))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

struct SpeakerShape: Shape {
    let kind: SpeakerShapeKind
    func path(in r: CGRect) -> Path {
        var p = Path()
        switch kind {
        case .circle:
            p.addEllipse(in: r)
        case .square:
            p.addRect(r.insetBy(dx: r.width * 0.06, dy: r.height * 0.06))
        case .triangle:
            p.move(to: CGPoint(x: r.midX, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
            p.closeSubpath()
        case .diamond:
            p.move(to: CGPoint(x: r.midX, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.midY))
            p.addLine(to: CGPoint(x: r.midX, y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX, y: r.midY))
            p.closeSubpath()
        case .hexagon:
            for i in 0..<6 {
                let a = CGFloat(i) * .pi / 3
                let pt = CGPoint(x: r.midX + cos(a) * r.width / 2, y: r.midY + sin(a) * r.height / 2)
                i == 0 ? p.move(to: pt) : p.addLine(to: pt)
            }
            p.closeSubpath()
        case .invertedTriangle:
            p.move(to: CGPoint(x: r.minX, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
            p.addLine(to: CGPoint(x: r.midX, y: r.maxY))
            p.closeSubpath()
        }
        return p
    }
}

// MARK: - Fold

/// A title that shows and hides what is below it.
struct TXFoldButton: View {
    let title: String
    /// What is inside that matters even when it is closed.
    var detail: String? = nil
    @Binding var isOpen: Bool

    var body: some View {
        Button { isOpen.toggle() } label: {
            HStack(spacing: TX.Space.s8) {
                Image(systemName: "chevron.right")
                    .font(TX.Typography.meta)
                    .foregroundStyle(TX.Colors.textSecondary)
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                    .frame(width: 10)
                    .accessibilityHidden(true)
                Text(title)
                if let detail, !isOpen {
                    Text(detail)
                        .font(TX.Typography.secondary)
                        .foregroundStyle(TX.Colors.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(isOpen ? TXL.t("a11y.open", "abierto") : [TXL.t("a11y.closed", "cerrado"), detail].compactMap { $0 }.joined(separator: ", "))
    }
}

// MARK: - Callout

/// One line above the text with something to decide about the document.
struct TXCallout<Actions: View>: View {
    let icon: String
    let text: String
    @ViewBuilder let actions: Actions

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: TX.Space.s8) {
            Image(systemName: icon)
                .foregroundStyle(TX.Colors.textSecondary)
                .accessibilityHidden(true)
            Text(text)
                .foregroundStyle(TX.Colors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: TX.Space.s8)
            HStack(spacing: TX.Space.s4) { actions }.fixedSize()
        }
        .font(TX.Typography.secondary)
        .padding(.vertical, TX.Space.s4)
        .padding(.leading, TX.Space.s16)
        .padding(.trailing, TX.Space.s4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(TX.Colors.bgSurface, in: RoundedRectangle(cornerRadius: TX.Radius.row, style: .continuous))
        .accessibilityElement(children: .contain)
    }
}

struct TXCloseButton: View {
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) { Image(systemName: "xmark") }
            .buttonStyle(TXIconButtonStyle(iconSize: 12))
            .help(label)
            .accessibilityLabel(label)
    }
}

// MARK: - Group header

struct TXGroupHeader: View {
    let title: String
    var trailing: String? = nil
    var body: some View {
        HStack(spacing: TX.Space.s8) {
            Text(title)
                .font(TX.Typography.uiSemibold)
                .foregroundStyle(TX.Colors.textSecondary)
            if let trailing {
                Text(trailing)
                    .font(TX.Typography.meta)
                    .foregroundStyle(TX.Colors.textTertiary)
            }
            Spacer(minLength: 0)
        }
        .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Empty state (centred, one action)

struct TXEmptyState<Action: View>: View {
    var systemImage: String? = nil
    var showsMark = false
    let title: String
    var message: String? = nil
    @ViewBuilder var action: () -> Action

    var body: some View {
        VStack(spacing: TX.Space.s16) {
            if showsMark {
                CruceSymbol(style: .mono(TX.Colors.textTertiary)).frame(width: 40, height: 40)
            } else if let systemImage {
                Image(systemName: systemImage)
                    .font(TX.Typography.emptyIcon)
                    .foregroundStyle(TX.Colors.textTertiary)
                    .accessibilityHidden(true)
            }
            Text(title)
                .txStyle(TX.Typography.sectionTitle)
                .foregroundStyle(TX.Colors.textPrimary)
                .multilineTextAlignment(.center)
            if let message {
                Text(message)
                    .txStyle(TX.Typography.ui)
                    .foregroundStyle(TX.Colors.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 360)
                    .fixedSize(horizontal: false, vertical: true)
            }
            action()
                .padding(.top, TX.Space.s4)
        }
        .frame(maxWidth: .infinity)
    }
}

extension TXEmptyState where Action == EmptyView {
    init(systemImage: String? = nil, showsMark: Bool = false, title: String, message: String? = nil) {
        self.systemImage = systemImage
        self.showsMark = showsMark
        self.title = title
        self.message = message
        self.action = { EmptyView() }
    }
}

// MARK: - Text field (28 pt, bg.surface, 1 px border, radius 6)

struct TXFieldChrome: ViewModifier {
    var isError = false
    var height: CGFloat? = TX.Size.control
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .font(TX.Typography.ui)
            .padding(.horizontal, TX.Space.s8)
            .frame(minHeight: height)
            .background(RoundedRectangle(cornerRadius: TX.Radius.control, style: .continuous).fill(TX.Colors.bgSurface))
            .overlay(
                RoundedRectangle(cornerRadius: TX.Radius.control, style: .continuous)
                    .strokeBorder(isError ? TX.Colors.error : (hovering ? TX.Colors.borderStrong : TX.Colors.border), lineWidth: 1)
            )
            .onHover { hovering = $0 }
    }
}

extension View {
    func txField(error: Bool = false, height: CGFloat? = TX.Size.control) -> some View {
        modifier(TXFieldChrome(isError: error, height: height))
    }
}

// MARK: - Separator

struct TXSeparator: View {
    var vertical = false
    var body: some View {
        Rectangle()
            .fill(TX.Colors.separator)
            .frame(width: vertical ? 1 : nil, height: vertical ? nil : 1)
            .accessibilityHidden(true)
    }
}

// MARK: - Copy button

/// Says «Copiado» only if it was copied, without changing its width.
struct CopyButton: View {
    private let title: String
    private let icon: String?
    private let text: () async -> String?
    @State private var copied = false
    @State private var reset: Task<Void, Never>?

    /// Nothing is copied when there is no text. With `icon` the title is only for VoiceOver.
    init(title: String = TXL.t("common.copy", "Copiar"), icon: String? = nil, text: @escaping () async -> String?) {
        self.title = title
        self.icon = icon
        self.text = text
    }

    var body: some View {
        let done = TXL.t("common.copied", "Copiado")
        Button {
            reset?.cancel()
            reset = Task {
                guard let text = await text(), Clipboard.copy(text) else { return }
                copied = true
                try? await Task.sleep(for: .seconds(1.6))
                if !Task.isCancelled { copied = false }
            }
        } label: {
            ZStack {
                if let icon {
                    Image(systemName: icon).opacity(copied ? 0 : 1)
                    Image(systemName: "checkmark").opacity(copied ? 1 : 0)
                } else {
                    Text(title).opacity(copied ? 0 : 1)
                    Text(done).opacity(copied ? 1 : 0)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(copied ? done : title)
        }
        .onDisappear { reset?.cancel() }
    }
}

@MainActor
enum Clipboard {
    @discardableResult
    static func copy(_ text: String) -> Bool {
        NSPasteboard.general.clearContents()
        return NSPasteboard.general.setString(text, forType: .string)
    }

    /// For the menus, which close before they can say anything.
    static func copyAndTell(_ text: String) {
        guard copy(text) else { return }
        WorkspaceState.shared.showToast(ToastItem(icon: .success, text: TXL.t("common.copied", "Copiado")))
    }
}

/// One of several options, of which one is chosen: a radio button, its text and what goes at the end.
struct TXChoiceRow<Label: View, Trailing: View>: View {
    let isSelected: Bool
    let action: () -> Void
    @ViewBuilder let label: () -> Label
    @ViewBuilder let trailing: () -> Trailing
    @State private var hovering = false

    init(isSelected: Bool, action: @escaping () -> Void, @ViewBuilder label: @escaping () -> Label,
         @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }) {
        self.isSelected = isSelected
        self.action = action
        self.label = label
        self.trailing = trailing
    }

    var body: some View {
        HStack(spacing: TX.Space.s8) {
            Button(action: action) {
                HStack(spacing: TX.Space.s8) {
                    Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                        .font(TX.Typography.icon)
                        .foregroundStyle(isSelected ? TX.Colors.accentFill : TX.Colors.textSecondary)
                        .accessibilityHidden(true)
                    label().frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            trailing()
        }
        .padding(TX.Space.s16)
        .background(RoundedRectangle(cornerRadius: TX.Radius.control, style: .continuous)
            .fill(isSelected ? TX.Colors.selectionRow : hovering ? TX.Colors.bgHover : .clear))
        .onHover { hovering = $0 }
    }
}
