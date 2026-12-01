import XCTest
@testable import ClipStackCore

final class DynamicIslandInteractionTests: XCTestCase {
    func testBriefPassDoesNotExpand() {
        var interaction = DynamicIslandInteraction()

        XCTAssertEqual(interaction.pointerEntered(), .scheduleExpansion)
        XCTAssertEqual(interaction.pointerEntered(), .none)
        XCTAssertEqual(interaction.pointerExited(), .cancelPendingExpansion)
        XCTAssertEqual(interaction.pointerExited(), .none)
        XCTAssertEqual(interaction.hoverExpansionElapsed(), .none)
        XCTAssertFalse(interaction.isExpanded)
    }

    func testHoverExpandsWithoutRequestingActivation() {
        var interaction = DynamicIslandInteraction()

        _ = interaction.pointerEntered()
        XCTAssertEqual(interaction.hoverExpansionElapsed(), .expandWithoutActivation)
        XCTAssertTrue(interaction.isExpanded)
        XCTAssertEqual(interaction.expansionReason, .hover)
    }

    func testLeavingExpandedIslandSchedulesAndCompletesCollapse() {
        var interaction = DynamicIslandInteraction()

        _ = interaction.pointerEntered()
        _ = interaction.hoverExpansionElapsed()
        XCTAssertEqual(interaction.pointerExited(), .scheduleCollapse)
        XCTAssertEqual(interaction.autoCollapseElapsed(isInteractionProtected: false), .collapse)
        XCTAssertFalse(interaction.isExpanded)
    }

    func testReturningBeforeDelayCancelsCollapse() {
        var interaction = DynamicIslandInteraction()

        _ = interaction.pointerEntered()
        _ = interaction.hoverExpansionElapsed()
        _ = interaction.pointerExited()
        XCTAssertEqual(interaction.pointerEntered(), .cancelPendingCollapse)
        XCTAssertEqual(interaction.autoCollapseElapsed(isInteractionProtected: false), .none)
        XCTAssertTrue(interaction.isExpanded)
    }

    func testProtectedInteractionRetriesInsteadOfCollapsing() {
        var interaction = DynamicIslandInteraction()

        XCTAssertEqual(interaction.expandExplicitly(), .expandAndActivate)
        _ = interaction.pointerExited()
        XCTAssertEqual(interaction.autoCollapseElapsed(isInteractionProtected: true), .scheduleCollapse)
        XCTAssertTrue(interaction.isExpanded)
    }

    func testExplicitToggleStillOpensAndClosesIsland() {
        var interaction = DynamicIslandInteraction()

        XCTAssertEqual(interaction.toggleExplicitly(), .expandAndActivate)
        XCTAssertEqual(interaction.expansionReason, .explicit)
        XCTAssertEqual(interaction.toggleExplicitly(), .collapse)
        XCTAssertFalse(interaction.isExpanded)
    }

    func testClickExpansionDoesNotRequestApplicationActivation() {
        var interaction = DynamicIslandInteraction()

        XCTAssertEqual(interaction.expandFromClick(), .expandFromClick)
        XCTAssertTrue(interaction.isExpanded)
        XCTAssertEqual(interaction.expansionReason, .explicit)
    }
}
