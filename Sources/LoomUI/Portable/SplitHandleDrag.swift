import Foundation

public enum LoomSplitState: Int {
    case none = -1
    case single = 0
    case dual = 1
    case triple = 2
    case minimisize = 3
}

public enum LoomSplitSidebarSide: String {
    case leading
    case trailing

    func isRight(rightToLeft: Bool) -> Bool {
        (self == .trailing) != rightToLeft
    }
}

struct LoomSplitHandleDrag: Equatable {
    private(set) var isDown = false
    private var origin = CGPoint.zero
    private var start = CGPoint.zero
    private var accepted = false

    mutating func begin(at point: CGPoint) {
        isDown = true
        origin = point
    }

    func point(movedBy translation: CGPoint) -> CGPoint {
        CGPoint(x: origin.x + translation.x, y: origin.y + translation.y)
    }

    mutating func accepts(_ point: CGPoint, threshold: CGFloat) -> Bool {
        if start == .zero {
            start = point
            accepted = false
        }
        accepted = accepted || abs(start.x - point.x) > threshold || abs(start.y - point.y) > threshold
        return accepted
    }

    mutating func end() -> Bool {
        guard isDown else { return false }
        isDown = false
        start = .zero
        accepted = false
        return true
    }
}

struct LoomSplitCollapse {
    enum Change: Equatable {
        case minimize
        case restore
    }

    private let edge: CGFloat
    private let restoresAtEdge: Bool

    init(threshold: CGFloat, side: LoomSplitSidebarSide, rightToLeft: Bool, accessorySide: LoomSplitSidebarSide?, expandedAccessoryWidth: CGFloat, collapsedAccessoryWidth: CGFloat) {
        edge = threshold + max(expandedAccessoryWidth, collapsedAccessoryWidth)
        restoresAtEdge = side == .leading && !rightToLeft
            && (accessorySide == nil || (accessorySide == .leading && expandedAccessoryWidth == collapsedAccessoryWidth))
    }

    func change(at x: CGFloat, state: LoomSplitState) -> Change? {
        guard state == .minimisize else { return x <= edge ? .minimize : nil }
        return x > edge || (restoresAtEdge && x == edge) ? .restore : nil
    }
}
