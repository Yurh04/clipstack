import Foundation

public enum SelectionNavigationDirection: Sendable {
    case up
    case down
}

public enum SelectionScrollBehavior {
    public static func shouldScroll(itemFrame: CGRect?, viewportHeight: CGFloat) -> Bool {
        guard let itemFrame else { return true }
        return itemFrame.minY < 0 || itemFrame.maxY > viewportHeight
    }
}
