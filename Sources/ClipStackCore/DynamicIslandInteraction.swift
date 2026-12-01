/// Deterministic interaction state for the Dynamic Island presentation.
/// Timing and AppKit window effects stay in the app target; this reducer keeps
/// hover races and explicit keyboard/menu actions testable.
public struct DynamicIslandInteraction: Equatable, Sendable {
    public enum ExpansionReason: Equatable, Sendable {
        case hover
        case explicit
    }

    public enum Command: Equatable, Sendable {
        case none
        case scheduleExpansion
        case cancelPendingExpansion
        case expandWithoutActivation
        case expandFromClick
        case expandAndActivate
        case scheduleCollapse
        case cancelPendingCollapse
        case collapse
    }

    public private(set) var isPointerInside = false
    public private(set) var expansionReason: ExpansionReason?

    public init() {}

    public var isExpanded: Bool { expansionReason != nil }

    public mutating func pointerEntered() -> Command {
        guard !isPointerInside else { return .none }
        isPointerInside = true
        return isExpanded ? .cancelPendingCollapse : .scheduleExpansion
    }

    public mutating func pointerExited() -> Command {
        guard isPointerInside else { return .none }
        isPointerInside = false
        return isExpanded ? .scheduleCollapse : .cancelPendingExpansion
    }

    public mutating func hoverExpansionElapsed() -> Command {
        guard isPointerInside, !isExpanded else { return .none }
        expansionReason = .hover
        return .expandWithoutActivation
    }

    public mutating func expandExplicitly() -> Command {
        expansionReason = .explicit
        return .expandAndActivate
    }

    public mutating func expandFromClick() -> Command {
        expansionReason = .explicit
        return .expandFromClick
    }

    public mutating func toggleExplicitly() -> Command {
        if isExpanded {
            expansionReason = nil
            return .collapse
        }
        return expandExplicitly()
    }

    public mutating func autoCollapseElapsed(isInteractionProtected: Bool) -> Command {
        guard isExpanded, !isPointerInside else { return .none }
        if isInteractionProtected { return .scheduleCollapse }
        expansionReason = nil
        return .collapse
    }

    public mutating func collapse() -> Command {
        expansionReason = nil
        return .collapse
    }
}
