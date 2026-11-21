import Foundation

/// What a tap on the floating ball should do, given the panel's current state.
public enum FloatingPanelBallAction: Equatable, Sendable {
    case show
    case raise
    case close
}

public enum FloatingPanelGeometry {
    /// The panel is only a toggle while it is genuinely in front. If another
    /// window covers it, a ball tap must bring it forward instead of hiding it.
    public static func ballTapAction(
        isPanelVisible: Bool,
        isPanelKey: Bool,
        appIsActive: Bool
    ) -> FloatingPanelBallAction {
        guard isPanelVisible else { return .show }
        return isPanelKey && appIsActive ? .close : .raise
    }

    /// Preserve the panel's offset from the ball while the ball moves, then
    /// clamp the result so the panel cannot disappear beyond a screen edge.
    public static func panelOriginFollowingBall(
        panelStart: CGPoint,
        ballStart: CGPoint,
        ballCurrent: CGPoint,
        panelSize: CGSize,
        visibleFrame: CGRect,
        edgeMargin: CGFloat = 8
    ) -> CGPoint {
        let proposed = CGPoint(
            x: panelStart.x + ballCurrent.x - ballStart.x,
            y: panelStart.y + ballCurrent.y - ballStart.y
        )
        return clampedPanelOrigin(proposed, size: panelSize, in: visibleFrame, edgeMargin: edgeMargin)
    }

    public static func clampedPanelOrigin(
        _ origin: CGPoint,
        size: CGSize,
        in visibleFrame: CGRect,
        edgeMargin: CGFloat = 8
    ) -> CGPoint {
        CGPoint(
            x: max(visibleFrame.minX + edgeMargin, min(origin.x, visibleFrame.maxX - size.width - edgeMargin)),
            y: max(visibleFrame.minY + edgeMargin, min(origin.y, visibleFrame.maxY - size.height - edgeMargin))
        )
    }
}
