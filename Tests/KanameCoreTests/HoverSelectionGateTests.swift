import XCTest
@testable import KanameCore

/// 悬停改选要经过三道闸：指针真的动了、在那行停够 `dwell`、期间键盘没有抢先。
///
/// 这三条不是审美问题，各自对着一个看得见的毛病：面板在指针底下弹出时拿它压着的那行
/// 当初始选中；列表在静止的指针下面滚动，把方向键刚换到的行又抢回去；鼠标横扫整个列表时
/// 沿途每一行都闪一下选中。
nonisolated final class HoverSelectionGateTests: XCTestCase {
    private let origin = CGPoint(x: 100, y: 500)

    /// 面板打开时指针就在某一行上，那不算"移过去"。
    func testNoTravelIsRefused() {
        var gate = HoverSelectionGate()
        gate.reset(pointerAt: origin)
        XCTAssertFalse(gate.arm(rowID: "row-3", at: origin, now: 0))
        XCTAssertNil(gate.settle(now: HoverSelectionGate.dwell))
    }

    /// 指针移动了、并且停够了 dwell，才交回那一行。
    func testTravelThenDwellSelects() {
        var gate = HoverSelectionGate()
        gate.reset(pointerAt: origin)
        let moved = CGPoint(x: origin.x + 12, y: origin.y - 30)
        XCTAssertTrue(gate.arm(rowID: "row-3", at: moved, now: 0))
        XCTAssertNil(gate.settle(now: 0.01), "停得不够久，不该选中")
        XCTAssertEqual(gate.settle(now: HoverSelectionGate.dwell), "row-3")
        XCTAssertNil(gate.settle(now: 10), "同一行列只交回一次")
    }

    /// 位移不到 `travel`（手抖）不算移动。
    func testTremorIsRefused() {
        var gate = HoverSelectionGate()
        gate.reset(pointerAt: origin)
        XCTAssertFalse(gate.arm(rowID: "row-3", at: CGPoint(x: origin.x + 1, y: origin.y), now: 0))
    }

    /// 键盘刚改过选中，指针里挂着的那个候选作废——方向键不能被静止的指针拽回去。
    func testKeyboardCancelsPending() {
        var gate = HoverSelectionGate()
        gate.reset(pointerAt: origin)
        XCTAssertTrue(gate.arm(rowID: "row-3", at: CGPoint(x: 140, y: 470), now: 0))
        gate.keyboard()
        XCTAssertNil(gate.settle(now: HoverSelectionGate.dwell))
    }

    /// 横扫：先过 A 再进 B，只有 B 会被选中，A 从来不算数。
    func testSweepSelectsOnlyTheRowItRestsOn() {
        var gate = HoverSelectionGate()
        gate.reset(pointerAt: origin)
        XCTAssertTrue(gate.arm(rowID: "row-A", at: CGPoint(x: 120, y: 500), now: 0))
        XCTAssertTrue(gate.arm(rowID: "row-B", at: CGPoint(x: 120, y: 460), now: 0.03))
        XCTAssertNil(gate.settle(now: 0.05), "B 也还没停够")
        XCTAssertEqual(gate.settle(now: 0.03 + HoverSelectionGate.dwell), "row-B")
    }

    /// 离开 A 只取消 A：A 的 exit 可能晚于 B 的 enter，不能顺手把 B 也删掉。
    func testLeaveOnlyCancelsItsOwnRow() {
        var gate = HoverSelectionGate()
        gate.reset(pointerAt: origin)
        XCTAssertTrue(gate.arm(rowID: "row-B", at: CGPoint(x: 120, y: 460), now: 0))
        gate.leave(rowID: "row-A")
        XCTAssertEqual(gate.settle(now: HoverSelectionGate.dwell), "row-B")
    }

    /// 停够之前指针离开，这一行不再被选中。
    func testLeavingThePendingRowCancels() {
        var gate = HoverSelectionGate()
        gate.reset(pointerAt: origin)
        XCTAssertTrue(gate.arm(rowID: "row-B", at: CGPoint(x: 120, y: 460), now: 0))
        gate.leave(rowID: "row-B")
        XCTAssertNil(gate.settle(now: HoverSelectionGate.dwell))
    }
}
