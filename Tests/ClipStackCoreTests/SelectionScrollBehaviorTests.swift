import XCTest
@testable import ClipStackCore

final class SelectionScrollBehaviorTests: XCTestCase {
    func testKeepsScrollPositionWhileSelectionRemainsVisible() {
        XCTAssertFalse(
            SelectionScrollBehavior.shouldScroll(
                itemFrame: CGRect(x: 0, y: 40, width: 300, height: 60),
                viewportHeight: 400
            )
        )
    }

    func testScrollsWhenSelectionMovesPastEitherViewportEdge() {
        XCTAssertTrue(
            SelectionScrollBehavior.shouldScroll(
                itemFrame: CGRect(x: 0, y: 360, width: 300, height: 60),
                viewportHeight: 400
            )
        )
        XCTAssertTrue(
            SelectionScrollBehavior.shouldScroll(
                itemFrame: CGRect(x: 0, y: -10, width: 300, height: 60),
                viewportHeight: 400
            )
        )
    }

    func testScrollsWhenSelectedItemHasNotBeenLaidOutYet() {
        XCTAssertTrue(SelectionScrollBehavior.shouldScroll(itemFrame: nil, viewportHeight: 400))
    }
}
