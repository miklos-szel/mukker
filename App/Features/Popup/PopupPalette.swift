import AppKit
import SwiftUI

/// Resolves the popup's region backgrounds (panel, search row, list, preview),
/// honoring the user's custom background color from `ClipboardSettings`. When the
/// custom color is off, each region falls back to its appearance-adaptive
/// `PopupTheme` color — so the whole box, not just the gaps between regions,
/// follows the chosen color.
@MainActor
enum PopupPalette {
    private static var custom: Color? {
        let settings = ClipboardSettings.shared
        return settings.popupCustomBackgroundEnabled ? settings.popupBackgroundColor : nil
    }

    static var panel: Color { custom ?? PopupTheme.panelBackground }
    /// When a custom background is active, `PopupRootView` paints it once so a
    /// translucent custom color isn't double-composited inside child regions.
    static var list: Color { custom != nil ? .clear : PopupTheme.listBackground }
    static var preview: Color { custom != nil ? .clear : PopupTheme.previewBackground }
    static var search: Color { custom != nil ? .clear : PopupTheme.searchBackground }

    static var primaryText: Color { customForeground.map { Color(nsColor: $0) } ?? PopupTheme.primaryText }
    static var secondaryText: Color { customForeground.map { Color(nsColor: $0) } ?? PopupTheme.secondaryText }
    static var accent: Color { customForeground.map { Color(nsColor: $0) } ?? PopupTheme.accent }
    static var star: Color { customForeground.map { Color(nsColor: $0) } ?? PopupTheme.star }
    static var searchTextColor: NSColor { customForeground ?? PopupTheme.searchTextColor }
    static var searchPlaceholderColor: NSColor { customForeground ?? PopupTheme.searchPlaceholderColor }

    static var customAppearance: NSAppearance? {
        guard let customForeground else { return nil }
        return NSAppearance(named: customForeground == .black ? .aqua : .darkAqua)
    }

    private static var customForeground: NSColor? {
        guard let custom, let rgb = NSColor(custom).usingColorSpace(.sRGB) else { return nil }
        func linear(_ value: CGFloat) -> CGFloat {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        let luminance = 0.2126 * linear(rgb.redComponent)
            + 0.7152 * linear(rgb.greenComponent) + 0.0722 * linear(rgb.blueComponent)
        // Choose the higher contrast of black and white, including mid-tone colors.
        return luminance > 0.179 ? .black : .white
    }
}
