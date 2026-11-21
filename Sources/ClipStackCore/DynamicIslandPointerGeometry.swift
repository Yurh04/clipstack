import Foundation

public enum DynamicIslandPointerGeometry {
    public static func topCenteredWindowFrame(
        screenFrame: CGRect,
        windowSize: CGSize,
        topInset: CGFloat,
        backingScale: CGFloat
    ) -> CGRect {
        let scale = max(backingScale, 1)
        let x = ((screenFrame.midX - windowSize.width / 2) * scale).rounded() / scale
        return CGRect(
            x: x,
            y: screenFrame.maxY - topInset - windowSize.height,
            width: windowSize.width,
            height: windowSize.height
        )
    }

    /// The panel stays at its largest size. The visible surface is centered and
    /// pinned to the top edge inside that fixed window.
    public static func interactiveRect(contentSize: CGSize, windowSize: CGSize) -> CGRect {
        CGRect(
            x: (windowSize.width - contentSize.width) / 2,
            y: windowSize.height - contentSize.height,
            width: contentSize.width,
            height: contentSize.height
        )
    }

    /// Entering uses the exact surface. Leaving gets a small margin so pointer
    /// jitter around a rounded edge cannot repeatedly open and close the island.
    public static func contains(
        _ point: CGPoint,
        in rect: CGRect,
        wasInside: Bool,
        exitMargin: CGFloat = 0
    ) -> Bool {
        let target = wasInside ? rect.insetBy(dx: -exitMargin, dy: -exitMargin) : rect
        return target.contains(point)
    }
}
