import AppKit
import XCTest
@testable import AppCore

final class PasterTests: XCTestCase {
    func testRequiresBothOriginalFocusAndUnchangedClipboard() {
        XCTAssertNil(Paster.Result.validate(expectedChangeCount: 8, actualChangeCount: 8, focusMatches: true))
        XCTAssertEqual(Paster.Result.validate(expectedChangeCount: 8, actualChangeCount: 8, focusMatches: false),
                       .focusChanged)
        XCTAssertEqual(Paster.Result.validate(expectedChangeCount: 8, actualChangeCount: 9, focusMatches: true),
                       .clipboardChanged)
    }

    /// Chromium and Electron apps expose no focused element; pasting into them
    /// must still work, but only while they are in front.
    func testTargetWithoutElementOnlyNeedsItsAppInFront() {
        XCTAssertTrue(ActiveAppTracker.focusMatches(targetPID: 10, element: nil, frontmostPID: 10,
                                                    focusedElement: nil))
        XCTAssertFalse(ActiveAppTracker.focusMatches(targetPID: 10, element: nil, frontmostPID: 11,
                                                     focusedElement: nil))
        XCTAssertFalse(ActiveAppTracker.focusMatches(targetPID: 10, element: nil, frontmostPID: nil,
                                                     focusedElement: nil))
    }

    func testTargetWithElementRejectsADifferentOne() {
        let original = AXUIElementCreateApplication(10)
        let other = AXUIElementCreateApplication(11)
        XCTAssertTrue(ActiveAppTracker.focusMatches(targetPID: 10, element: original, frontmostPID: 10,
                                                    focusedElement: AXUIElementCreateApplication(10)))
        XCTAssertFalse(ActiveAppTracker.focusMatches(targetPID: 10, element: original, frontmostPID: 10,
                                                     focusedElement: other))
        XCTAssertFalse(ActiveAppTracker.focusMatches(targetPID: 10, element: original, frontmostPID: 10,
                                                     focusedElement: nil))
    }

    @MainActor
    func testClipboardWriteRequiresItsOwnMarkerAndGeneration() throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }

        let first = NSPasteboardItem()
        XCTAssertTrue(first.setString("same content", forType: .string))
        let firstWrite = try XCTUnwrap(Paster.ClipboardWrite.write([first], to: pasteboard))
        XCTAssertTrue(firstWrite.isCurrent(on: pasteboard))

        let replacement = NSPasteboardItem()
        XCTAssertTrue(replacement.setString("same content", forType: .string))
        pasteboard.clearContents()
        XCTAssertTrue(pasteboard.writeObjects([replacement]))
        XCTAssertFalse(firstWrite.isCurrent(on: pasteboard))
        let wrongWrite = Paster.ClipboardWrite(changeCount: pasteboard.changeCount, identity: firstWrite.identity)
        XCTAssertFalse(wrongWrite.isCurrent(on: pasteboard))

        let second = NSPasteboardItem()
        XCTAssertTrue(second.setString("same content", forType: .string))
        let secondWrite = try XCTUnwrap(Paster.ClipboardWrite.write([second], to: pasteboard))
        XCTAssertTrue(secondWrite.isCurrent(on: pasteboard))
        XCTAssertFalse(firstWrite.isCurrent(on: pasteboard))
    }

    @MainActor
    func testFileCopyPreservesAndVerifiesAllFileURLs() throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let urls = [URL(fileURLWithPath: "/tmp/first file"), URL(fileURLWithPath: "/tmp/second file")]
        let write = try XCTUnwrap(Paster.ClipboardWrite.write(urls.map { $0 as NSURL }, to: pasteboard))
        XCTAssertTrue(write.isCurrent(on: pasteboard))
        let actual = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        XCTAssertEqual(actual, urls)
        pasteboard.clearContents()
        XCTAssertTrue(pasteboard.writeObjects([urls[1] as NSURL]))
        let replaced = Paster.ClipboardWrite(changeCount: pasteboard.changeCount, identity: write.identity)
        XCTAssertFalse(replaced.isCurrent(on: pasteboard))
    }

    @MainActor
    func testSharedFieldEditorMustStillBelongToOriginalDelegate() throws {
        let nameField = FieldEditorDelegate()
        let keywordField = FieldEditorDelegate()
        let sharedEditor = NSTextView()
        sharedEditor.isFieldEditor = true
        sharedEditor.delegate = nameField
        let target = try XCTUnwrap(ActiveAppTracker.TextFocus(sharedEditor))
        XCTAssertTrue(target.matches(sharedEditor))

        sharedEditor.delegate = keywordField
        XCTAssertFalse(target.matches(sharedEditor))
        sharedEditor.delegate = nil
        XCTAssertFalse(target.matches(sharedEditor))
        XCTAssertNil(ActiveAppTracker.TextFocus(sharedEditor))
    }

    private final class FieldEditorDelegate: NSObject, NSTextViewDelegate {}
}
