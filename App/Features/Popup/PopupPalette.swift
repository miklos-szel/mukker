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

    /// Forced to match a custom background, so the dynamic `PopupTheme` colors
    /// resolve to the variant that is readable on it.
    static var customAppearance: NSAppearance? {
        guard let luminance = customLuminance else { return nil }
        return NSAppearance(named: luminance > 0.179 ? .aqua : .darkAqua)
    }

    private static var customForeground: NSColor? {
        customLuminance.flatMap(foregroundOverride(forLuminance:))
    }

    private static var customLuminance: CGFloat? {
        custom.flatMap { luminance(of: NSColor($0)) }
    }

    /// Plain black or white, whichever contrasts more, for a mid-tone background
    /// where the theme's grays would be hard to read. Nil on a clearly light or
    /// dark one: there the theme colors read well, and flattening them all to
    /// black makes the whole list look bold.
    nonisolated static func foregroundOverride(forLuminance luminance: CGFloat) -> NSColor? {
        guard luminance > 0.05, luminance < 0.8 else { return nil }
        return luminance > 0.179 ? .black : .white
    }

    /// WCAG relative luminance, 0 (black) to 1 (white).
    nonisolated static func luminance(of color: NSColor) -> CGFloat? {
        guard let rgb = color.usingColorSpace(.sRGB) else { return nil }
        func linear(_ value: CGFloat) -> CGFloat {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(rgb.redComponent)
            + 0.7152 * linear(rgb.greenComponent) + 0.0722 * linear(rgb.blueComponent)
    }
}
