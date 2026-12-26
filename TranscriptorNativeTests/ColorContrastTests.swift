import SwiftUI
import XCTest
@testable import TranscriptorNative

/// WCAG contrast of the pairs that the interface uses, in dark and light.
final class ColorContrastTests: XCTestCase {
    func testTextIsReadable() {
        let surfaces = [TX.Colors.bgWindow, TX.Colors.bgSurface, TX.Colors.bgElevated, TX.Colors.bgSidebarSolid]
        for (mode, appearance) in Self.appearances {
            for (index, surface) in surfaces.enumerated() {
                for text in [TX.Colors.textPrimary, TX.Colors.textSecondary, TX.Colors.textTertiary] + TX.Speakers.colors {
                    XCTAssertGreaterThanOrEqual(Self.contrast(text, on: [surface], appearance), 4.5, "\(mode), surface \(index), \(text)")
                }
            }
            for text in [TX.Colors.textPrimary, TX.Colors.textSecondary] {
                XCTAssertGreaterThanOrEqual(Self.contrast(text, on: [TX.Colors.bgControl], appearance), 4.5, "\(mode), control")
                for surface in surfaces {
                    XCTAssertGreaterThanOrEqual(Self.contrast(text, on: [surface, TX.Colors.selectionRow], appearance), 4.5, "\(mode), selected row")
                }
            }
            for color in [TX.Colors.accentText, TX.Colors.error, TX.Colors.warning, TX.Colors.success] {
                XCTAssertGreaterThanOrEqual(Self.contrast(color, on: [TX.Colors.bgWindow], appearance), 4.4, "\(mode), \(color)")
            }
            for fill in [TX.Colors.accentFill, TX.Colors.accentFillHover, TX.Colors.accentFillPressed] {
                XCTAssertGreaterThanOrEqual(Self.contrast(TX.Colors.inkOnAccent, on: [fill], appearance), 4.5, "\(mode), main button")
            }
            XCTAssertGreaterThanOrEqual(Self.contrast(TX.Colors.borderStrong, on: [TX.Colors.bgWindow], appearance), 3, "\(mode), outline")
        }
    }

    private static let appearances = [("dark", NSAppearance(named: .darkAqua)!), ("light", NSAppearance(named: .aqua)!)]

    private static func contrast(_ color: Color, on layers: [Color], _ appearance: NSAppearance) -> Double {
        let background = layers.reduce([0, 0, 0]) { blend($1, over: $0, appearance) }
        let first = luminance(blend(color, over: background, appearance)), second = luminance(background)
        return (max(first, second) + 0.05) / (min(first, second) + 0.05)
    }

    private static func blend(_ color: Color, over background: [Double], _ appearance: NSAppearance) -> [Double] {
        var resolved = NSColor.black
        appearance.performAsCurrentDrawingAppearance { resolved = NSColor(cgColor: NSColor(color).cgColor)!.usingColorSpace(.sRGB)! }
        let parts = [resolved.redComponent, resolved.greenComponent, resolved.blueComponent].map(Double.init)
        let alpha = Double(resolved.alphaComponent)
        return zip(parts, background).map { $0 * alpha + $1 * (1 - alpha) }
    }

    private static func luminance(_ color: [Double]) -> Double {
        let linear = color.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
    }
}
