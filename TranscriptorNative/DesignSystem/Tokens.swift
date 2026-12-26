import SwiftUI
import AppKit

// MARK: - Transcriptor X design tokens
//
// Single source for colour, type, spacing, radii, borders, sizes and motion.
// Values come from the design specification (sections 3.1–3.3 and 9.5).
// Dark is the reference appearance; light is its translation.

enum TX {}

// MARK: Colour

extension NSColor {
    /// Dynamic colour resolved against the effective appearance.
    /// `contrast` variants are used when Increase Contrast is on (spec 10.3).
    static func tx(dark: NSColor, light: NSColor,
                   darkContrast: NSColor? = nil, lightContrast: NSColor? = nil) -> NSColor {
        NSColor(name: nil) { appearance in
            switch appearance.bestMatch(from: [.darkAqua, .aqua,
                                               .accessibilityHighContrastDarkAqua,
                                               .accessibilityHighContrastAqua]) {
            case .accessibilityHighContrastDarkAqua: return darkContrast ?? dark
            case .accessibilityHighContrastAqua: return lightContrast ?? light
            case .darkAqua: return dark
            default: return light
            }
        }
    }

    convenience init(txHex hex: UInt32, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255,
                  alpha: alpha)
    }
}

extension TX {
    enum Palette {
        // Raw values (only used to build semantic tokens and the brand mark).
        static let orangeX = NSColor(txHex: 0xFF5E00)
        static let orange300 = NSColor(txHex: 0xFFB07A)
        static let orange600 = NSColor(txHex: 0xCC4B00)
        static let ink = NSColor(txHex: 0x1A1A1A)
        static let paper = NSColor(txHex: 0xECECEC)
        static let window = NSColor(txHex: 0x1A1A1A)
        static let surface = NSColor(txHex: 0x212121)
        static let hud = NSColor(txHex: 0x121212)
    }

    enum Colors {
        private static func c(_ dark: UInt32, _ light: UInt32) -> Color {
            Color(nsColor: .tx(dark: NSColor(txHex: dark), light: NSColor(txHex: light)))
        }

        // Surfaces and lines
        static let bgWindow = c(0x1A1A1A, 0xFFFFFF)
        static let bgSidebarTint = Color(nsColor: .tx(dark: NSColor(txHex: 0x161616, alpha: 0.88),
                                                       light: NSColor(txHex: 0xF0F0F0, alpha: 0.92)))
        static let bgSidebarSolid = c(0x161616, 0xF0F0F0)
        static let bgSurface = c(0x212121, 0xF6F6F6)
        static let bgElevated = c(0x292929, 0xFFFFFF)
        static let bgControl = c(0x333333, 0xE8E8E8)
        static let bgControlHover = c(0x3C3C3C, 0xDEDEDE)
        static let bgHover = overlay(dark: 0.05, light: 0.04)
        static let bgPressed = overlay(dark: 0.09, light: 0.08)
        static let separator = c(0x2E2E2E, 0xE2E2E2)
        static let border = Color(nsColor: .tx(dark: NSColor(txHex: 0x3D3D3D), light: NSColor(txHex: 0xD0D0D0),
                                               darkContrast: NSColor(txHex: 0x6A6A6A),
                                               lightContrast: NSColor(txHex: 0x8C8C8C)))
        /// At least 3:1 on the window: it can be the only outline of something.
        static let borderStrong = c(0x6A6A6A, 0x8C8C8C)

        // Text
        static let textPrimary = Color(nsColor: NSColors.textPrimary)
        static let textSecondary = Color(nsColor: NSColors.textSecondary)
        /// On the window, a surface or something elevated; never on a control or a selected row.
        static let textTertiary = Color(nsColor: .tx(dark: NSColor(txHex: 0x939393), light: NSColor(txHex: 0x666666),
                                                     darkContrast: NSColor(txHex: 0xABABAB),
                                                     lightContrast: NSColor(txHex: 0x565656)))
        static let textDisabled = c(0x6B6B6B, 0xA3A3A3)

        // Orange: the main button, what plays, what advances, the audio level and the focus. Nothing else.
        static let accentFill = Color(nsColor: Palette.orangeX)
        static let accentFillHover = Color(nsColor: NSColor(txHex: 0xFF7421))
        static let accentFillPressed = Color(nsColor: NSColor(txHex: 0xE65500))
        static let inkOnAccent = Color(nsColor: NSColor(txHex: 0x1A0D04))
        /// The time of the segment that plays.
        static let accentText = Color(nsColor: NSColors.accentText)

        static let selectionRow = Color(nsColor: .tx(dark: NSColor(white: 1, alpha: 0.10), light: NSColor(white: 0, alpha: 0.10),
                                                     darkContrast: NSColor(white: 1, alpha: 0.20),
                                                     lightContrast: NSColor(white: 0, alpha: 0.18)))
        static let selectionRowInactive = overlay(dark: 0.06, light: 0.05)

        // Semantic
        static let success = c(0x3FCF8E, 0x12875A)
        static let warning = c(0xF2B441, 0x9A6400)
        static let error = c(0xFF4D5E, 0xD92B3D)
        static let record = error
        static let searchMatch = warning

        private static func overlay(dark: CGFloat, light: CGFloat) -> Color {
            Color(nsColor: .tx(dark: NSColor(white: 1, alpha: dark), light: NSColor(white: 0, alpha: light)))
        }
    }
}

extension TX {
    /// AppKit versions of the tokens used by AppKit-drawn views (dynamic per appearance).
    enum NSColors {
        static let textPrimary = NSColor.tx(dark: Palette.paper, light: Palette.ink)
        static let textSecondary = NSColor.tx(dark: NSColor(txHex: 0xABABAB), light: NSColor(txHex: 0x565656))
        static let accentText = NSColor.tx(dark: NSColor(txHex: 0xFF8533), light: NSColor(txHex: 0xB84300))
        static let wordActive = NSColor.tx(dark: Palette.orangeX.withAlphaComponent(0.34), light: Palette.orangeX.withAlphaComponent(0.20))
        static let searchMatch = NSColor.tx(dark: NSColor(txHex: 0xF2B441), light: NSColor(txHex: 0x9A6400))
    }
}

// MARK: Speakers (colour + shape + name, never colour alone)

enum SpeakerShapeKind: CaseIterable {
    case circle, square, triangle, diamond, hexagon, invertedTriangle
}

extension TX {
    enum Speakers {
        /// Far from the orange of the interface and from each other; the shape tells them apart too.
        static let colors: [Color] = [
            (0x6BA6FF, 0x1F62C4), (0x5CCFA0, 0x16754E), (0xF58BC0, 0xB02A72),
            (0x4FC3D9, 0x0E7287), (0xB9A7F5, 0x6A4FC0), (0xC3CC62, 0x656C10)
        ].map { pair in Color(nsColor: .tx(dark: NSColor(txHex: UInt32(pair.0)), light: NSColor(txHex: UInt32(pair.1)))) }
        static func color(_ index: Int) -> Color { colors[((index % 6) + 6) % 6] }
        static func shape(_ index: Int) -> SpeakerShapeKind { SpeakerShapeKind.allCases[((index % 6) + 6) % 6] }
        /// From the seventh speaker on, the palette repeats and the number is shown ("H7").
        static func needsNumber(_ index: Int) -> Bool { index >= 6 }
    }
}

// MARK: Typography

extension TX {
    struct TextStyle: Equatable {
        let size: CGFloat
        let lineHeight: CGFloat
        let weight: Font.Weight
        var design: Font.Design = .default
        var tracking: CGFloat = 0
        var tabular = false

        var font: Font {
            let f = Font.system(size: size, weight: weight, design: design)
            return tabular ? f.monospacedDigit() : f
        }
        /// About 75–80 characters per line.
        var readingWidth: CGFloat { size * 36 }
        /// The text with its times and margins: a job and its document use the same, so nothing jumps when it ends.
        func columnWidth(withTimes: Bool = true) -> CGFloat {
            readingWidth + (withTimes ? Size.timestampGutter : 0) + Size.segmentMargin + 2 * Space.s32
        }
        /// The same style with digits of equal width.
        var digits: TextStyle {
            var style = self
            style.tabular = true
            return style
        }
        /// SwiftUI adds `lineSpacing` on top of the font's natural line height.
        var lineSpacing: CGFloat {
            let f = NSFont.systemFont(ofSize: size)
            let natural = ceil(f.ascender - f.descender + f.leading)
            return max(0, lineHeight - natural)
        }
    }

    enum Typography {
        static let display = TextStyle(size: 26, lineHeight: 32, weight: .semibold)
        static let documentTitle = TextStyle(size: 20, lineHeight: 26, weight: .semibold)
        static let sectionTitle = TextStyle(size: 15, lineHeight: 20, weight: .semibold)
        static let transcript = TextStyle(size: 15, lineHeight: 24, weight: .regular)
        static let ui = TextStyle(size: 13, lineHeight: 18, weight: .regular)
        static let uiMedium = TextStyle(size: 13, lineHeight: 18, weight: .medium)
        static let uiSemibold = TextStyle(size: 13, lineHeight: 18, weight: .semibold)
        static let secondary = TextStyle(size: 12, lineHeight: 16, weight: .regular)
        static let secondaryMedium = TextStyle(size: 12, lineHeight: 16, weight: .medium)
        static let meta = TextStyle(size: 11, lineHeight: 14, weight: .medium, tabular: true)
        static let timestamp = TextStyle(size: 11, lineHeight: 14, weight: .medium, design: .monospaced, tabular: true)
        static let technical = TextStyle(size: 12, lineHeight: 16, weight: .regular, design: .monospaced)
        static let caption = TextStyle(size: 22, lineHeight: 28, weight: .semibold)
        static let playerTime = TextStyle(size: 13, lineHeight: 18, weight: .regular, design: .monospaced, tabular: true)
        /// Elapsed time of a recording.
        static let clock = TextStyle(size: 15, lineHeight: 20, weight: .medium, design: .monospaced, tabular: true)
        static let icon = TextStyle(size: 15, lineHeight: 20, weight: .regular)
        static let emptyIcon = TextStyle(size: 40, lineHeight: 48, weight: .regular)
    }

    /// Transcript size setting (Ajustes › Comportamiento, spec 3.2).
    enum TranscriptSize: String, CaseIterable, Identifiable {
        case small, normal, large, extraLarge
        var id: String { rawValue }
        var style: TextStyle {
            switch self {
            case .small: return TextStyle(size: 13, lineHeight: 21, weight: .regular)
            case .normal: return Typography.transcript
            case .large: return TextStyle(size: 17, lineHeight: 27, weight: .regular)
            case .extraLarge: return TextStyle(size: 20, lineHeight: 31, weight: .regular)
            }
        }
    }
}

extension View {
    func txStyle(_ style: TX.TextStyle) -> some View {
        self.font(style.font)
            .tracking(style.tracking)
            .lineSpacing(style.lineSpacing)
    }

    func font(_ style: TX.TextStyle) -> some View {
        self.font(style.font)
    }
}

// MARK: Geometry

extension TX {
    enum Space {
        static let s2: CGFloat = 2, s4: CGFloat = 4, s8: CGFloat = 8, s12: CGFloat = 12
        static let s16: CGFloat = 16, s20: CGFloat = 20, s24: CGFloat = 24, s32: CGFloat = 32
        static let s40: CGFloat = 40, s48: CGFloat = 48
    }

    enum Radius {
        static let tag: CGFloat = 4
        static let control: CGFloat = 6
        static let row: CGFloat = 8
        static let popover: CGFloat = 10
        static let dropZone: CGFloat = 12
        static let panel: CGFloat = 14
        static let caption: CGFloat = 18
    }

    enum Size {
        static let controlSmall: CGFloat = 22
        static let control: CGFloat = 28
        static let controlLarge: CGFloat = 36
        static let iconRow: CGFloat = 13
        static let iconToolbar: CGFloat = 15
        static let iconSidebar: CGFloat = 16
        static let iconEmpty: CGFloat = 40
        static let minHit: CGFloat = 28
        static let historyRow: CGFloat = 52
        static let historyRowSearch: CGFloat = 72
        static let queueRow: CGFloat = 56
        static let settingsRow: CGFloat = 36
        static let timestampGutter: CGFloat = 72
        /// Star and menu of a segment, at the right of the text.
        static let segmentMargin: CGFloat = 60
        static let toolbar: CGFloat = 52
        static let compactBar: CGFloat = 44
        static let playerBar: CGFloat = 56
        static let playerBarCompact: CGFloat = 44
        static let sidebar: CGFloat = 260
        static let sidebarMin: CGFloat = 220
        static let sidebarMax: CGFloat = 360
        static let inspector: CGFloat = 300
        static let inspectorMin: CGFloat = 280
        static let inspectorMax: CGFloat = 400
        static let workspaceMin: CGFloat = 480
        static let inspectorCollapseWidth: CGFloat = 1040
        static let narrowWorkArea: CGFloat = 640
    }

    enum Window {
        static let initial = CGSize(width: 1280, height: 820)
        static let minimum = CGSize(width: 720, height: 520)
        static let compactHeight: CGFloat = 600
    }
}

// MARK: Motion (spec 9.5)

extension TX {
    enum Motion {
        /// What enters, and what leaves in less time.
        static func enter(_ duration: Double) -> Animation { .timingCurve(0.23, 1, 0.32, 1, duration: duration) }
        /// What goes to another place.
        static func move(_ duration: Double) -> Animation { .timingCurve(0.77, 0, 0.175, 1, duration: duration) }
        static let hover = Animation.linear(duration: 0.08)
        static let release = enter(0.12)
        static let fade = enter(0.12)
        static let liveSegment = enter(0.18)
        static let followPlayback = move(0.24)
        static let dropTarget = enter(0.15)
        static let banner = enter(0.22)
        static let bannerClose = enter(0.12)
        static let toast = enter(0.2)
        static let jobCompleted = move(0.24)

        /// Returns `animation` unless Reduce Motion asks for `reduced` (default: none).
        static func respecting(_ reduceMotion: Bool, _ animation: Animation, reduced: Animation? = nil) -> Animation? {
            reduceMotion ? reduced : animation
        }
    }
}
