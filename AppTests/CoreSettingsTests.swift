import XCTest
import AppKit
import HotKey
import SwiftUI
@testable import AppCore

final class CoreSettingsTests: XCTestCase {

    private func makeDefaults() -> UserDefaults {
        let suite = "AppTests-\(UUID().uuidString)"
        return UserDefaults(suiteName: suite)!
    }

    private func solidImage(_ color: NSColor, size: Int) -> CGImage {
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        color.setFill()
        NSRect(x: 0, y: 0, width: size, height: size).fill()
        NSGraphicsContext.restoreGraphicsState()
        return rep.cgImage!
    }

    // MARK: - CaptureSettings

    @MainActor
    func testSettingsDefaults() {
        let settings = CaptureSettings(defaults: makeDefaults())
        XCTAssertEqual(settings.saveFormat, .png)
        XCTAssertEqual(settings.afterCapture, .show)
        XCTAssertFalse(settings.downscaleRetina)
        XCTAssertEqual(settings.defaultLineWidth, 2)
        XCTAssertEqual(settings.canvasPadding, 24)
        // Auto-close after copy/save is on out of the box.
        XCTAssertTrue(settings.closeAfterCopy)
        XCTAssertTrue(settings.closeAfterSave)
        // Esc-copies-and-closes is opt-in (off by default).
        XCTAssertFalse(settings.escCopiesAndCloses)
    }

    // MARK: - ShortcutSettings (popup, capture and window-tiling shortcuts)

    @MainActor
    func testShortcutDefaults() {
        let shortcuts = ShortcutSettings(defaults: makeDefaults())
        XCTAssertEqual(shortcuts.popupCombo, KeyCombo(key: .e, modifiers: [.command]))
        XCTAssertEqual(shortcuts.areaCombo, KeyCombo(key: .four, modifiers: [.command, .shift, .control]))
        XCTAssertEqual(shortcuts.fullscreenCombo, KeyCombo(key: .three, modifiers: [.command, .shift, .control]))
        XCTAssertEqual(shortcuts.scrollCombo, KeyCombo(key: .five, modifiers: [.command, .shift, .control]))
        XCTAssertEqual(shortcuts.tileLeftCombo, KeyCombo(key: .leftArrow, modifiers: [.control, .command]))
        XCTAssertEqual(shortcuts.tileRightCombo, KeyCombo(key: .rightArrow, modifiers: [.control, .command]))
        // Deliberately inverted: top is ⌃⌘↓ and bottom is ⌃⌘↑, as asked for.
        XCTAssertEqual(shortcuts.tileTopCombo, KeyCombo(key: .downArrow, modifiers: [.control, .command]))
        XCTAssertEqual(shortcuts.tileBottomCombo, KeyCombo(key: .upArrow, modifiers: [.control, .command]))
        XCTAssertEqual(shortcuts.translateEnglishCombo, KeyCombo(key: .e, modifiers: [.command, .shift]))
        XCTAssertEqual(shortcuts.translateHungarianCombo, KeyCombo(key: .e, modifiers: [.command, .option]))
        XCTAssertEqual(shortcuts.translateGermanCombo, KeyCombo(key: .e, modifiers: [.command, .control]))
    }

    @MainActor
    func testTranslateCombosPersistAndReset() {
        let defaults = makeDefaults()
        let first = ShortcutSettings(defaults: defaults)
        first.translateEnglishCombo = KeyCombo(key: .t, modifiers: [.command, .control])
        first.translateHungarianCombo = KeyCombo(key: .y, modifiers: [.command, .control])
        first.translateGermanCombo = KeyCombo(key: .g, modifiers: [.command, .option])

        let second = ShortcutSettings(defaults: defaults)
        XCTAssertEqual(second.translateEnglishCombo, KeyCombo(key: .t, modifiers: [.command, .control]))
        XCTAssertEqual(second.translateHungarianCombo, KeyCombo(key: .y, modifiers: [.command, .control]))
        XCTAssertEqual(second.translateGermanCombo, KeyCombo(key: .g, modifiers: [.command, .option]))

        second.resetToDefaults()
        XCTAssertEqual(second.translateEnglishCombo, ShortcutSettings.defaultTranslateEnglishCombo)
        XCTAssertEqual(second.translateHungarianCombo, ShortcutSettings.defaultTranslateHungarianCombo)
        XCTAssertEqual(second.translateGermanCombo, ShortcutSettings.defaultTranslateGermanCombo)
        XCTAssertEqual(second.translateAutoCombo, ShortcutSettings.defaultTranslateAutoCombo)
    }

    @MainActor
    func testShortcutsPersistAcrossInstances() {
        let defaults = makeDefaults()
        let first = ShortcutSettings(defaults: defaults)
        first.popupCombo = KeyCombo(key: .j, modifiers: [.command, .option])
        first.areaCombo = KeyCombo(key: .a, modifiers: [.command])
        first.tileLeftCombo = KeyCombo(key: .h, modifiers: [.command, .option])

        let second = ShortcutSettings(defaults: defaults)
        XCTAssertEqual(second.popupCombo, KeyCombo(key: .j, modifiers: [.command, .option]))
        XCTAssertEqual(second.areaCombo, KeyCombo(key: .a, modifiers: [.command]))
        XCTAssertEqual(second.tileLeftCombo, KeyCombo(key: .h, modifiers: [.command, .option]))
    }

    @MainActor
    func testResetToDefaultsRestoresEveryCombo() {
        let shortcuts = ShortcutSettings(defaults: makeDefaults())
        shortcuts.popupCombo = KeyCombo(key: .z, modifiers: [.control])
        shortcuts.scrollCombo = KeyCombo(key: .z, modifiers: [.control])
        shortcuts.tileTopCombo = KeyCombo(key: .z, modifiers: [.control])
        shortcuts.tileBottomCombo = KeyCombo(key: .z, modifiers: [.control])
        shortcuts.resetToDefaults()
        XCTAssertEqual(shortcuts.popupCombo, ShortcutSettings.defaultPopupCombo)
        XCTAssertEqual(shortcuts.scrollCombo, ShortcutSettings.defaultScrollCombo)
        // The inverted vertical pair has to survive a reset too.
        XCTAssertEqual(shortcuts.tileTopCombo, KeyCombo(key: .downArrow, modifiers: [.control, .command]))
        XCTAssertEqual(shortcuts.tileBottomCombo, KeyCombo(key: .upArrow, modifiers: [.control, .command]))
    }

    // MARK: - WindowTilingSettings

    @MainActor
    func testWindowTilingDefaults() {
        let settings = WindowTilingSettings(defaults: makeDefaults())
        // Tiling is on out of the box; the gap is zero, so halves meet flush.
        XCTAssertTrue(settings.isEnabled)
        XCTAssertEqual(settings.gap, 0)
    }

    @MainActor
    func testWindowTilingPersistsAcrossInstances() {
        let defaults = makeDefaults()
        let first = WindowTilingSettings(defaults: defaults)
        first.isEnabled = false
        first.gap = 12

        let second = WindowTilingSettings(defaults: defaults)
        XCTAssertFalse(second.isEnabled)
        XCTAssertEqual(second.gap, 12)
    }

    @MainActor
    func testSettingsPersistAcrossInstances() {
        let defaults = makeDefaults()
        let first = CaptureSettings(defaults: defaults)
        first.saveFormat = .jpeg
        first.afterCapture = .copy
        first.downscaleRetina = true
        first.closeAfterCopy = false
        first.closeAfterSave = false
        first.escCopiesAndCloses = true
        first.canvasPadding = 80

        let second = CaptureSettings(defaults: defaults)
        XCTAssertEqual(second.saveFormat, .jpeg)
        XCTAssertEqual(second.afterCapture, .copy)
        XCTAssertTrue(second.downscaleRetina)
        XCTAssertFalse(second.closeAfterCopy)
        XCTAssertFalse(second.closeAfterSave)
        XCTAssertTrue(second.escCopiesAndCloses)
        XCTAssertEqual(second.canvasPadding, 80)
    }

    // MARK: - Editor tool shortcuts

    @MainActor
    func testToolKeyDefaultsToBuiltIn() {
        let settings = CaptureSettings(defaults: makeDefaults())
        XCTAssertEqual(EditorShortcuts.effective(.arrow, settings), "a")
        XCTAssertEqual(EditorShortcuts.tool(forKey: "r", settings), .roundedRectangle)
        XCTAssertEqual(EditorShortcuts.tool(forKey: "o", settings), .rectangle)
    }

    @MainActor
    func testAssignOverridesAndPersists() {
        let defaults = makeDefaults()
        let settings = CaptureSettings(defaults: defaults)
        EditorShortcuts.assign("k", to: .arrow, settings)
        XCTAssertEqual(EditorShortcuts.effective(.arrow, settings), "k")
        XCTAssertEqual(EditorShortcuts.tool(forKey: "k", settings), .arrow)

        // Persists across instances.
        let reloaded = CaptureSettings(defaults: defaults)
        XCTAssertEqual(EditorShortcuts.effective(.arrow, reloaded), "k")
    }

    @MainActor
    func testAssignDuplicateSwapsKeys() {
        let settings = CaptureSettings(defaults: makeDefaults())
        // Give the rectangle tool arrow's key 'a'; arrow should take rectangle's 'o'.
        EditorShortcuts.assign("a", to: .rectangle, settings)
        XCTAssertEqual(EditorShortcuts.effective(.rectangle, settings), "a")
        XCTAssertEqual(EditorShortcuts.effective(.arrow, settings), "o")
        // Every tool still resolves to exactly one key.
        let keys = Tool.allCases.map { EditorShortcuts.effective($0, settings) }
        XCTAssertEqual(Set(keys).count, keys.count)
    }

    @MainActor
    func testAssignIgnoresNonLetter() {
        let settings = CaptureSettings(defaults: makeDefaults())
        EditorShortcuts.assign("5", to: .arrow, settings)
        XCTAssertEqual(EditorShortcuts.effective(.arrow, settings), "a")
    }

    // MARK: - ImageExporter

    func testJPEGEncodingProducesData() {
        let image = solidImage(.blue, size: 40)
        XCTAssertNotNil(ImageExporter.data(from: image, format: .jpeg))
        XCTAssertNotNil(ImageExporter.data(from: image, format: .png))
    }

    func testDownscaleHalvesDimensionsAtScale2() {
        let image = solidImage(.red, size: 100)
        let scaled = ImageExporter.downscaled(image, by: 2)
        XCTAssertEqual(scaled.width, 50)
        XCTAssertEqual(scaled.height, 50)
    }

    func testDownscaleNoOpAtScale1() {
        let image = solidImage(.red, size: 100)
        let scaled = ImageExporter.downscaled(image, by: 1)
        XCTAssertEqual(scaled.width, 100)
    }

    // MARK: - ShortcutRecorderField & Color+Hex & ScrollMaxHeight

    func testShortcutRecorderDisplayTitleHandlesAKey() {
        // Carbon kVK_ANSI_A is 0 — must display the shortcut, not "Record Shortcut".
        let cmdShiftA = KeyCombo(key: .a, modifiers: [.command, .shift])
        XCTAssertEqual(cmdShiftA.carbonKeyCode, 0)
        XCTAssertEqual(ShortcutRecorderField.displayTitle(for: cmdShiftA), cmdShiftA.description)
        XCTAssertNotEqual(ShortcutRecorderField.displayTitle(for: cmdShiftA), "Record Shortcut")

        let empty = KeyCombo(carbonKeyCode: 0, carbonModifiers: 0)
        XCTAssertEqual(ShortcutRecorderField.displayTitle(for: empty), "Record Shortcut")
    }

    func testColorHexClampsWideGamutAndRejectsInvalidPrefix() {
        // Extended sRGB color with out-of-gamut channels must still serialize to 8 hex digits.
        let wide = Color(NSColor(colorSpace: .extendedSRGB, components: [1.3, -0.2, 0.5, 1.0], count: 4))
        let hex = wide.hexRGBA
        XCTAssertEqual(hex.count, 9) // "#RRGGBBAA"
        XCTAssertNotNil(Color(hex: hex))

        XCTAssertNil(Color(hex: "+12345"))
        XCTAssertNil(Color(hex: "#+12345"))
        XCTAssertNotNil(Color(hex: "#FF8A00FF"))
    }

    @MainActor
    func testScrollMaxHeightClampsOutOfBoundsValues() {
        let settings = CaptureSettings(defaults: makeDefaults())
        settings.scrollMaxHeight = -500
        XCTAssertEqual(settings.scrollMaxHeight, CaptureSettings.scrollMaxHeightRange.lowerBound)
        settings.scrollMaxHeight = 999_999_999
        XCTAssertEqual(settings.scrollMaxHeight, CaptureSettings.scrollMaxHeightRange.upperBound)
    }
}
