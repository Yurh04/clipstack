import Foundation

/// 在“单击立即响应”的前提下识别双击。SwiftUI 的多击手势会把每次单击推迟
/// 一整个双击间隔等待判定，因此列表用单击手势立即处理选择，再用这里的时间
/// 窗识别第二次点击是否属于双击（双击打开预览）。
public struct ClipboardTapCadence: Equatable, Sendable {
    private var lastItemID: Int64?
    private var lastTapTime: TimeInterval

    public init() {
        lastItemID = nil
        lastTapTime = 0
    }

    /// 记录一次点击，返回这次点击是否构成双击（同一记录、间隔不超过 interval）。
    @discardableResult
    public mutating func registerTap(
        itemID: Int64?,
        at time: TimeInterval,
        interval: TimeInterval = 0.5
    ) -> Bool {
        let isDoubleTap = lastItemID == itemID
            && lastItemID != nil
            && (time - lastTapTime) <= interval
        lastItemID = itemID
        lastTapTime = time
        return isDoubleTap
    }
}
