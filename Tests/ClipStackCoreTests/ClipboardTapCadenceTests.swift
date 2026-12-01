import XCTest
import ClipStackCore

final class ClipboardTapCadenceTests: XCTestCase {
    func testFirstTapIsNeverDouble() {
        var cadence = ClipboardTapCadence()
        XCTAssertFalse(cadence.registerTap(itemID: 7, at: 100, interval: 0.5))
    }

    func testSameItemWithinIntervalIsDouble() {
        var cadence = ClipboardTapCadence()
        cadence.registerTap(itemID: 7, at: 100)
        XCTAssertTrue(cadence.registerTap(itemID: 7, at: 100.4, interval: 0.5))
    }

    func testDifferentItemIsNotDouble() {
        var cadence = ClipboardTapCadence()
        cadence.registerTap(itemID: 7, at: 100)
        XCTAssertFalse(cadence.registerTap(itemID: 8, at: 100.1, interval: 0.5))
    }

    func testSlowSecondTapIsNotDouble() {
        var cadence = ClipboardTapCadence()
        cadence.registerTap(itemID: 7, at: 100)
        XCTAssertFalse(cadence.registerTap(itemID: 7, at: 100.6, interval: 0.5))
    }

    func testNilItemIDNeverMatches() {
        var cadence = ClipboardTapCadence()
        cadence.registerTap(itemID: nil, at: 100)
        XCTAssertFalse(cadence.registerTap(itemID: nil, at: 100.1, interval: 0.5))
    }

    func testRapidTripleTapCountsSecondAndThirdAsDouble() {
        var cadence = ClipboardTapCadence()
        cadence.registerTap(itemID: 7, at: 100)
        XCTAssertTrue(cadence.registerTap(itemID: 7, at: 100.2, interval: 0.5))
        XCTAssertTrue(cadence.registerTap(itemID: 7, at: 100.4, interval: 0.5))
    }
}
