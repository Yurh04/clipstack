import XCTest
@testable import ClipStackCore

final class DynamicIslandPointerGeometryTests: XCTestCase {
    func testWindowIsCenteredAtTopOnAnOffsetDisplay() {
        let frame = DynamicIslandPointerGeometry.topCenteredWindowFrame(
            screenFrame: CGRect(x: 1728, y: -200, width: 1920, height: 1080),
            windowSize: CGSize(width: 420, height: 520),
            topInset: 4,
            backingScale: 2
        )

        XCTAssertEqual(frame, CGRect(x: 2478, y: 356, width: 420, height: 520))
    }

    func testCollapsedHitRectIsCenteredAtTopOfFixedWindow() {
        let rect = DynamicIslandPointerGeometry.interactiveRect(
            contentSize: CGSize(width: 240, height: 42),
            windowSize: CGSize(width: 420, height: 520)
        )

        XCTAssertEqual(rect, CGRect(x: 90, y: 478, width: 240, height: 42))
    }

    func testExpandedHitRectFillsFixedWindow() {
        let size = CGSize(width: 420, height: 520)
        XCTAssertEqual(
            DynamicIslandPointerGeometry.interactiveRect(contentSize: size, windowSize: size),
            CGRect(origin: .zero, size: size)
        )
    }

    func testExitHysteresisKeepsBoundaryJitterInside() {
        let rect = CGRect(x: 100, y: 100, width: 200, height: 40)
        let justOutside = CGPoint(x: 95, y: 120)

        XCTAssertFalse(DynamicIslandPointerGeometry.contains(justOutside, in: rect, wasInside: false))
        XCTAssertTrue(
            DynamicIslandPointerGeometry.contains(
                justOutside,
                in: rect,
                wasInside: true,
                exitMargin: 10
            )
        )
    }
}
