import XCTest
@testable import ClipStackCore

final class FloatingPanelGeometryTests: XCTestCase {
    func testHiddenPanelAlwaysShows() {
        XCTAssertEqual(
            FloatingPanelGeometry.ballTapAction(
                isPanelVisible: false,
                isPanelKey: false,
                appIsActive: false
            ),
            .show
        )
    }

    func testFrontmostPanelCloses() {
        XCTAssertEqual(
            FloatingPanelGeometry.ballTapAction(
                isPanelVisible: true,
                isPanelKey: true,
                appIsActive: true
            ),
            .close
        )
    }

    func testCoveredPanelRaisesInsteadOfClosing() {
        XCTAssertEqual(
            FloatingPanelGeometry.ballTapAction(
                isPanelVisible: true,
                isPanelKey: false,
                appIsActive: false
            ),
            .raise
        )
    }

    func testPanelWithoutAppFocusRaises() {
        XCTAssertEqual(
            FloatingPanelGeometry.ballTapAction(
                isPanelVisible: true,
                isPanelKey: true,
                appIsActive: false
            ),
            .raise
        )
    }

    func testPanelKeepsItsOffsetWhileBallMoves() {
        let origin = FloatingPanelGeometry.panelOriginFollowingBall(
            panelStart: CGPoint(x: 900, y: 400),
            ballStart: CGPoint(x: 1000, y: 500),
            ballCurrent: CGPoint(x: 940, y: 460),
            panelSize: CGSize(width: 380, height: 430),
            visibleFrame: CGRect(x: 0, y: 0, width: 1600, height: 1000)
        )

        XCTAssertEqual(origin, CGPoint(x: 840, y: 360))
    }

    func testFollowingPanelClampsToScreenEdges() {
        let origin = FloatingPanelGeometry.panelOriginFollowingBall(
            panelStart: CGPoint(x: 20, y: 20),
            ballStart: CGPoint(x: 100, y: 100),
            ballCurrent: CGPoint(x: 1590, y: 990),
            panelSize: CGSize(width: 380, height: 430),
            visibleFrame: CGRect(x: 0, y: 0, width: 1600, height: 1000)
        )

        XCTAssertEqual(origin, CGPoint(x: 1212, y: 562))
    }

    func testPanelLargerThanScreenStaysAtTopLeftMargin() {
        let origin = FloatingPanelGeometry.clampedPanelOrigin(
            CGPoint(x: -40, y: -40),
            size: CGSize(width: 2000, height: 1400),
            in: CGRect(x: 0, y: 0, width: 1600, height: 1000)
        )

        XCTAssertEqual(origin, CGPoint(x: 8, y: 8))
    }
}
