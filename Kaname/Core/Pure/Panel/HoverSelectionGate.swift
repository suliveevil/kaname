import CoreGraphics
import Foundation

/// Decides whether the pointer may move the selection, and when.
///
/// Hover-to-select used to be unconditional, and three things followed from that: a panel
/// that opened under a resting cursor took its first selection from whatever row happened
/// to be beneath it, a list scrolling under a resting cursor kept taking the selection back
/// from the arrow keys, and sweeping the pointer across a visible list flashed every row it
/// crossed into the selection.
///
/// Three conditions replace that:
///
/// * **Travel.** The pointer must have moved at least `travel` points since the last
///   reading. The baseline is reset whenever a surface is shown or its rows are rebuilt,
///   so "the pointer happens to be here" never counts as a movement.
/// * **Dwell.** It must then stay on that row for `dwell` seconds. Crossing a row on the
///   way somewhere else does not select it.
/// * **Keyboard wins.** A keyboard selection cancels whatever is pending, so arrowing
///   through a list can never be undone by a pointer that has not moved.
///
/// Time is passed in rather than read, so every threshold here is asserted without a
/// window or a timer.
struct HoverSelectionGate: Equatable, Sendable {
    /// How far the pointer must travel before a hover counts as deliberate. Two points is
    /// about one pixel of hand tremor on a Retina display, and well under one row.
    static let travel: CGFloat = 2
    /// How long the pointer must rest on the row. 80 ms is long enough to swallow a
    /// sweep and short enough that a deliberate move still feels immediate.
    static let dwell: TimeInterval = 0.08

    private var lastLocation: CGPoint?
    private var pendingID: String?
    private var pendingAt: TimeInterval = 0

    init() {}

    /// Take the pointer's current position as the baseline and drop anything pending.
    /// Called when a surface opens and when its rows are rebuilt: after either, the cursor
    /// is somewhere by accident, not by moving there.
    mutating func reset(pointerAt location: CGPoint) {
        lastLocation = location
        pendingID = nil
    }

    /// A row reported the pointer entry. Returns true when the pointer actually travelled
    /// to it; the caller then waits `dwell` and calls `settle`.
    mutating func arm(rowID: String, at location: CGPoint, now: TimeInterval) -> Bool {
        defer { lastLocation = location }
        let travelled: Bool
        if let last = lastLocation {
            let dx = Double(location.x - last.x)
            let dy = Double(location.y - last.y)
            travelled = (dx * dx + dy * dy).squareRoot() >= Double(Self.travel)
        } else {
            travelled = false
        }
        guard travelled else {
            pendingID = nil
            return false
        }
        pendingID = rowID
        pendingAt = now
        return true
    }

    /// The dwell has elapsed (or the caller asks again). Returns the row to select, once.
    mutating func settle(now: TimeInterval) -> String? {
        guard let pendingID, now - pendingAt >= Self.dwell else { return nil }
        self.pendingID = nil
        return pendingID
    }

    /// The pointer left this row. Only that row's pending selection is dropped — leaving A
    /// after entering B must not cancel B, because the two events can arrive either way.
    mutating func leave(rowID: String) {
        if pendingID == rowID { pendingID = nil }
    }

    /// A key moved the selection: the pointer has lost the argument until it moves again.
    mutating func keyboard() {
        pendingID = nil
    }
}
