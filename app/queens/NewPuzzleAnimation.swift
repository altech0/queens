import SwiftUI

/// The "new puzzle" board transition: each cell shrinks away while spinning,
/// then the new region colour spins back in with a slight overshoot, staggered
/// along the diagonal so the change sweeps across the board.
///
/// Timings come from the A1 variant of the prototype: 330ms out, 560ms back,
/// 38ms per diagonal step.
enum NewPuzzleAnimation {
    /// Shrink-and-spin-out duration.
    static let outDuration = 0.33
    /// Spring-back-in duration.
    static let inDuration = 0.56
    /// Delay added per diagonal step (row + column) on an 8×8 board.
    private static let baseStagger = 0.038
    /// The board size the stagger was tuned against.
    private static let baseSize = 8.0

    /// Per-step delay for a board of `size`, scaled so a 10×10 sweep takes about
    /// as long as an 8×8 one — the diagonal is 19 steps there against 15, which
    /// would otherwise stretch the whole transition by a quarter.
    static func stagger(forSize size: Int) -> Double {
        baseStagger * (baseSize / Double(max(size, 1)))
    }

    /// When the cell at `row`/`column` starts moving.
    static func delay(row: Int, column: Int, size: Int) -> Double {
        Double(row + column) * stagger(forSize: size)
    }

    /// How long the whole sweep lasts, including the last cell's return.
    static func totalDuration(forSize size: Int) -> Double {
        let lastCell = Double((size - 1) * 2) * stagger(forSize: size)
        return lastCell + outDuration + inDuration
    }

    /// The point in a cell's own timeline at which its colour should change —
    /// while it is scaled to nothing, so the swap is never visible.
    static func colourSwapDelay(row: Int, column: Int, size: Int) -> Double {
        delay(row: row, column: column, size: size) + outDuration
    }
}

/// Drives one cell's half of the transition.
///
/// A cell is either settled (scale 1, no rotation) or mid-flight. Rather than
/// animating a single value through zero and back — which SwiftUI would
/// interpolate straight through, skipping the hold at zero — the phase is
/// stepped explicitly: out, then back.
struct NewPuzzleCellPhase: ViewModifier {
    enum Phase { case settled, collapsed }

    let phase: Phase

    func body(content: Content) -> some View {
        content
            .scaleEffect(phase == .collapsed ? 0.001 : 1)
            .rotationEffect(.degrees(phase == .collapsed ? -135 : 0))
    }
}

extension View {
    /// Applies the collapse/expand transform for the new-puzzle sweep.
    func newPuzzlePhase(_ phase: NewPuzzleCellPhase.Phase) -> some View {
        modifier(NewPuzzleCellPhase(phase: phase))
    }
}
