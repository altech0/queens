import XCTest
@testable import queens

/// The sweep's timing has to hold together across board sizes: the view delays
/// each cell by hand, and `loadPuzzleAnimated` sleeps for the collapse before
/// swapping the puzzle, so a wrong figure shows a cell changing colour in view.
final class NewPuzzleAnimationTests: XCTestCase {

    private let sizes = [5, 6, 8, 9, 10]

    func testTotalDurationIsStableAcrossSizes() {
        // The stagger is scaled by board size precisely so a 10x10 sweep does
        // not run a quarter longer than an 8x8 one.
        let totals = sizes.map { NewPuzzleAnimation.totalDuration(forSize: $0) }
        let spread = (totals.max() ?? 0) - (totals.min() ?? 0)
        XCTAssertLessThan(spread, 0.1, "sweep length varies too much by size: \(totals)")
        for total in totals {
            XCTAssertEqual(total, 1.42, accuracy: 0.05, "tuned against the A1 prototype")
        }
    }

    func testStaggerShrinksAsBoardGrows() {
        let staggers = sizes.map { NewPuzzleAnimation.stagger(forSize: $0) }
        XCTAssertEqual(staggers, staggers.sorted(by: >), "larger boards need a tighter stagger")
        XCTAssertEqual(NewPuzzleAnimation.stagger(forSize: 8), 0.038, accuracy: 0.0001)
    }

    func testFirstCellStartsImmediatelyAndLastStartsLatest() {
        for size in sizes {
            XCTAssertEqual(NewPuzzleAnimation.delay(row: 0, column: 0, size: size), 0)

            let last = NewPuzzleAnimation.delay(row: size - 1, column: size - 1, size: size)
            for row in 0..<size {
                for col in 0..<size {
                    let d = NewPuzzleAnimation.delay(row: row, column: col, size: size)
                    XCTAssertGreaterThanOrEqual(d, 0)
                    XCTAssertLessThanOrEqual(d, last, "cell \(row),\(col) starts after the far corner")
                }
            }
        }
    }

    func testCellsOnTheSameDiagonalMoveTogether() {
        // The sweep reads as a diagonal wipe only if (row + col) is the key.
        for size in sizes {
            XCTAssertEqual(NewPuzzleAnimation.delay(row: 0, column: 3, size: size),
                           NewPuzzleAnimation.delay(row: 3, column: 0, size: size))
            XCTAssertEqual(NewPuzzleAnimation.delay(row: 1, column: 2, size: size),
                           NewPuzzleAnimation.delay(row: 2, column: 1, size: size))
        }
    }

    func testColourSwapHappensWhileCellIsCollapsed() {
        // The swap must land after the cell has finished shrinking and before it
        // starts coming back, or the colour change is visible mid-flight.
        for size in sizes {
            for (row, col) in [(0, 0), (size / 2, size / 2), (size - 1, size - 1)] {
                let start = NewPuzzleAnimation.delay(row: row, column: col, size: size)
                let swap = NewPuzzleAnimation.colourSwapDelay(row: row, column: col, size: size)
                XCTAssertGreaterThanOrEqual(swap, start + NewPuzzleAnimation.outDuration - 0.0001)
            }
        }
    }

    func testSwapWaitCoversEveryCellsCollapse() {
        // loadPuzzleAnimated waits on the far corner before swapping; no cell may
        // still be shrinking at that point.
        for size in sizes {
            let wait = NewPuzzleAnimation.delay(row: size - 1, column: size - 1, size: size)
                + NewPuzzleAnimation.outDuration
            for row in 0..<size {
                for col in 0..<size {
                    let done = NewPuzzleAnimation.delay(row: row, column: col, size: size)
                        + NewPuzzleAnimation.outDuration
                    XCTAssertLessThanOrEqual(done, wait + 0.0001,
                                             "cell \(row),\(col) on \(size)x\(size) still collapsing at swap")
                }
            }
        }
    }
}
