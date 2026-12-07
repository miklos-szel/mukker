import AppKit
import SwiftUI

/// Hex (de)serialization for `Color`, used to persist user-selected popup colors
/// in `UserDefaults`. Always round-trips through the sRGB color space and encodes
/// alpha, so a stored color renders identically regardless of system appearance.
extension Color {
    /// `#RRGGBBAA` representation in the sRGB color space. Wide-gamut / extended
    /// sRGB channels are clamped to `0...1` so the result always stays 8 hex digits.
    var hexRGBA: String {
        let ns = NSColor(self).usingColorSpace(.sRGB) ?? .black
        func byte(_ c: CGFloat) -> Int {
            Int((min(max(c, 0), 1) * 255).rounded())
        }
        return String(format: "#%02X%02X%02X%02X",
                      byte(ns.redComponent),
                      byte(ns.greenComponent),
                      byte(ns.blueComponent),
                      byte(ns.alphaComponent))
    }

    /// Parses `#RRGGBB` or `#RRGGBBAA` (the leading `#` is optional). Returns nil
    /// for malformed input so callers can fall back to a default.
    init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6 || s.count == 8,
              s.allSatisfy(\.isHexDigit),
              let value = UInt64(s, radix: 16) else { return nil }

        let r, g, b, a: Double
        switch s.count {
        case 6:
            r = Double((value >> 16) & 0xFF) / 255
            g = Double((value >> 8) & 0xFF) / 255
            b = Double(value & 0xFF) / 255
            a = 1
        case 8:
            r = Double((value >> 24) & 0xFF) / 255
            g = Double((value >> 16) & 0xFF) / 255
            b = Double((value >> 8) & 0xFF) / 255
            a = Double(value & 0xFF) / 255
        default:
            return nil
        }
        self.init(.sRGB, red: r, green: g, blue: b, opacity: a)
    }

    /// True when the color is light enough that dark text reads better on it.
    /// Uses Rec. 601 luma over the sRGB components. Drives the popup's forced
    /// appearance so a custom background always contrasts with its text.
    var isLight: Bool {
        let ns = NSColor(self).usingColorSpace(.sRGB) ?? .white
        let r = min(max(ns.redComponent, 0), 1)
        let g = min(max(ns.greenComponent, 0), 1)
        let b = min(max(ns.blueComponent, 0), 1)
        let luma = 0.299 * r + 0.587 * g + 0.114 * b
        return luma > 0.55
    }
}
