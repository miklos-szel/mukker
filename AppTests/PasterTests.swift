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
}
