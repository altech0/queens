import SwiftUI

/// Which sides of a cell lie on a region boundary.
///
/// Region outlines used to be one `Canvas` drawn across the whole board. That
/// layer could not follow the cells during the new-puzzle sweep, so the outlines
/// hung in place while the squares spun away beneath them. Giving every cell its
/// own edges means the borders are part of the square and move with it.
struct RegionEdges: OptionSet {
    let rawValue: Int

    static let top    = RegionEdges(rawValue: 1 << 0)
    static let bottom = RegionEdges(rawValue: 1 << 1)
    static let left   = RegionEdges(rawValue: 1 << 2)
    static let right  = RegionEdges(rawValue: 1 << 3)

    /// The boundary edges of the cell at `row`/`column`.
    ///
    /// An edge is a boundary when the neighbour beyond it belongs to a different
    /// region, or when there is no neighbour because it is the board edge. Each
    /// shared boundary is therefore drawn twice, once by the cell on each side,
    /// which keeps the line whole while one of the two is mid-flight.
    static func at(row: Int, column: Int, in puzzle: StarBattlePuzzle) -> RegionEdges {
        let region = puzzle.regionAt(row: row, column: column)
        var edges: RegionEdges = []

        if row == 0 || puzzle.regionAt(row: row - 1, column: column) != region {
            edges.insert(.top)
        }
        if row == puzzle.size - 1 || puzzle.regionAt(row: row + 1, column: column) != region {
            edges.insert(.bottom)
        }
        if column == 0 || puzzle.regionAt(row: row, column: column - 1) != region {
            edges.insert(.left)
        }
        if column == puzzle.size - 1 || puzzle.regionAt(row: row, column: column + 1) != region {
            edges.insert(.right)
        }
        return edges
    }
}

/// Strokes just the region-boundary sides of a cell.
///
/// The line is inset by half its width so it sits inside the cell instead of
/// straddling the edge: a stroke centred on the boundary would be clipped to
/// half its thickness once the cell scales during the sweep.
struct RegionEdgeShape: Shape {
    let edges: RegionEdges
    let lineWidth: CGFloat

    func path(in rect: CGRect) -> Path {
        let inset = lineWidth / 2
        let minX = rect.minX + inset, maxX = rect.maxX - inset
        let minY = rect.minY + inset, maxY = rect.maxY - inset

        return Path { p in
            if edges.contains(.top) {
                p.move(to: CGPoint(x: rect.minX, y: minY))
                p.addLine(to: CGPoint(x: rect.maxX, y: minY))
            }
            if edges.contains(.bottom) {
                p.move(to: CGPoint(x: rect.minX, y: maxY))
                p.addLine(to: CGPoint(x: rect.maxX, y: maxY))
            }
            if edges.contains(.left) {
                p.move(to: CGPoint(x: minX, y: rect.minY))
                p.addLine(to: CGPoint(x: minX, y: rect.maxY))
            }
            if edges.contains(.right) {
                p.move(to: CGPoint(x: maxX, y: rect.minY))
                p.addLine(to: CGPoint(x: maxX, y: rect.maxY))
            }
        }
    }
}
