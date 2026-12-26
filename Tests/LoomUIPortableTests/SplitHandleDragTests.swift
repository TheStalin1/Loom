@testable import LoomUI
import XCTest

final class SplitHandleDragTests: XCTestCase {
    func testDragStartsBeyondTheThresholdAndThenAcceptsEveryPoint() {
        var drag = LoomSplitHandleDrag()
        XCTAssertFalse(drag.end())
        drag.begin(at: CGPoint(x: 300, y: 40))
        XCTAssertTrue(drag.isDown)
        XCTAssertEqual(drag.point(movedBy: CGPoint(x: -12, y: 5)), CGPoint(x: 288, y: 45))
        XCTAssertFalse(drag.accepts(CGPoint(x: 300, y: 40), threshold: 5))
        XCTAssertFalse(drag.accepts(CGPoint(x: 305, y: 35), threshold: 5))
        XCTAssertTrue(drag.accepts(CGPoint(x: 294.5, y: 40), threshold: 5))
        XCTAssertTrue(drag.accepts(CGPoint(x: 300, y: 40), threshold: 5), "a started drag may return to where it began")
        XCTAssertTrue(drag.end())
        XCTAssertFalse(drag.isDown)
        XCTAssertFalse(drag.accepts(CGPoint(x: 100, y: 40), threshold: 5), "the next press measures from its own point")
        XCTAssertTrue(drag.accepts(CGPoint(x: 100, y: 46), threshold: 5))
    }

    private func change(_ x: CGFloat, _ state: LoomSplitState, side: LoomSplitSidebarSide = .leading, rightToLeft: Bool = false,
                        accessory: LoomSplitSidebarSide? = nil, expanded: CGFloat = 0, collapsed: CGFloat = 0) -> LoomSplitCollapse.Change? {
        LoomSplitCollapse(threshold: 200, side: side, rightToLeft: rightToLeft, accessorySide: accessory,
                          expandedAccessoryWidth: expanded, collapsedAccessoryWidth: collapsed).change(at: x, state: state)
    }

    func testSidebarCollapsesAndRestoresAtTheSamePoint() {
        XCTAssertNil(change(201, .dual))
        XCTAssertEqual(change(200, .dual), .minimize)
        XCTAssertEqual(change(200, .minimisize), .restore)
        XCTAssertNil(change(199, .minimisize))
        XCTAssertEqual(change(270, .dual, accessory: .leading, expanded: 70, collapsed: 70), .minimize)
        XCTAssertNil(change(269, .minimisize, accessory: .leading, expanded: 70, collapsed: 70))
        XCTAssertEqual(change(270, .minimisize, accessory: .leading, expanded: 70, collapsed: 70), .restore)
    }

    func testOtherSidesRestoreOnlyBeyondTheThresholdAndSkipTheAccessory() {
        for (side, rightToLeft, accessory) in [(LoomSplitSidebarSide.trailing, false, nil), (.leading, true, nil), (.leading, false, LoomSplitSidebarSide.trailing)] {
            XCTAssertNil(change(200, .minimisize, side: side, rightToLeft: rightToLeft, accessory: accessory))
            XCTAssertEqual(change(200.5, .minimisize, side: side, rightToLeft: rightToLeft, accessory: accessory), .restore)
        }
        XCTAssertEqual(change(270, .single, accessory: .leading, expanded: 70, collapsed: 40), .minimize)
        XCTAssertNil(change(271, .triple, accessory: .leading, expanded: 40, collapsed: 70))
        XCTAssertNil(change(270, .minimisize, accessory: .leading, expanded: 70, collapsed: 40))
        XCTAssertEqual(change(271, .minimisize, accessory: .leading, expanded: 70, collapsed: 40), .restore)
    }

    func testSidebarSideFollowsTheLayoutDirection() {
        XCTAssertFalse(LoomSplitSidebarSide.leading.isRight(rightToLeft: false))
        XCTAssertTrue(LoomSplitSidebarSide.leading.isRight(rightToLeft: true))
        XCTAssertTrue(LoomSplitSidebarSide.trailing.isRight(rightToLeft: false))
        XCTAssertFalse(LoomSplitSidebarSide.trailing.isRight(rightToLeft: true))
    }
}
