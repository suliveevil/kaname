import CoreGraphics
import Foundation

/// Runs `HoverSelectionGate`'s clock for one surface: waits out the dwell, then hands the
/// row to whoever can move the selection.
///
/// The gate itself stays pure and assertable; this class only owns the timer and the
/// cancellation. Everything here is main-actor bound because a selection change is.
@MainActor
final class HoverSelectionScheduler {
    private var gate = HoverSelectionGate()
    private var pending: DispatchWorkItem?

    /// Forget the pointer and anything pending. Called when a surface opens or its rows
    /// are rebuilt: right after that the cursor is somewhere by accident, not by moving.
    func reset(pointerAt location: CGPoint) {
        cancelPending()
        gate.reset(pointerAt: location)
    }

    /// The pointer entered a row. If the gate accepts the travel, the row is selected one
    /// dwell later — unless a key moved the selection first, or the pointer left.
    func enter(rowID: String, at location: CGPoint, apply: @escaping (String) -> Void) {
        cancelPending()
        guard gate.arm(rowID: rowID, at: location, now: Date().timeIntervalSinceReferenceDate) else {
            return
        }
        let item = DispatchWorkItem { [weak self] in
            // `asyncAfter` on the main queue runs on the main actor; the item itself is
            // nonisolated as far as the type system knows.
            MainActor.assumeIsolated {
                guard let self,
                      let rowID = self.gate.settle(now: Date().timeIntervalSinceReferenceDate)
                else { return }
                self.pending = nil
                apply(rowID)
            }
        }
        pending = item
        DispatchQueue.main.asyncAfter(deadline: .now() + HoverSelectionGate.dwell, execute: item)
    }

    func leave(rowID: String) {
        gate.leave(rowID: rowID)
    }

    /// A key moved the selection. The pointer loses until it moves again.
    func keyboard() {
        cancelPending()
        gate.keyboard()
    }

    private func cancelPending() {
        pending?.cancel()
        pending = nil
    }
}
