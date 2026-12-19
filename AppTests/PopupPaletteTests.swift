import AppKit
import XCTest
@testable import AppCore

final class PopupPaletteTests: XCTestCase {
    private func override(_ white: CGFloat) throws -> NSColor? {
        let color = NSColor(srgbRed: white, green: white, blue: white, alpha: 1)
        return PopupPalette.foregroundOverride(forLuminance: try XCTUnwrap(PopupPalette.luminance(of: color)))
    }

    func testLightAndDarkBackgroundsKeepTheThemeColors() throws {
        XCTAssertNil(try override(1))
        XCTAssertNil(try override(0.95))
        XCTAssertNil(try override(0))
        XCTAssertNil(try override(0.15))
    }

    func testMidToneBackgroundsUseBlackOrWhite() throws {
        XCTAssertEqual(try override(0.7), .black)
        XCTAssertEqual(try override(0.35), .white)
    }
}
