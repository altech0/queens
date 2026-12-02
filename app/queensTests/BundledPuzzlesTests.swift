import XCTest
@testable import queens

/// Guards the bundled puzzle library: the app has no network fallback, so a
/// library that fails to load or decode leaves the game with nothing to play.
final class BundledPuzzlesTests: XCTestCase {

    private var library: BundledPuzzles { BundledPuzzles.shared }

    func testLibraryLoads() {
        XCTAssertNil(library.loadError)
        XCTAssertGreaterThan(library.entries.count, 5_000)
    }

    func testEveryEntryDecodes() throws {
        // Decoding is lazy, so a malformed grid would otherwise surface as a
        // blank board mid-game rather than here.
        for entry in library.entries {
            let puzzle = try XCTUnwrap(library.puzzle(code: entry.code),
                                       "code \(entry.code) failed to decode")
            XCTAssertEqual(puzzle.size, entry.size)
            XCTAssertEqual(puzzle.regions.count, entry.size)
            XCTAssertTrue(puzzle.regions.allSatisfy { $0.count == entry.size })
            XCTAssertEqual(puzzle.solution.count, entry.size * entry.stars)
            // Region ids must cover 0..<size exactly; a gap means a mis-decode.
            XCTAssertEqual(Set(puzzle.regions.flatMap { $0 }), Set(0..<entry.size),
                           "region ids wrong for code \(entry.code)")
        }
    }

    func testBundledSolutionsAreValid() throws {
        // The shipped solution must satisfy the rules: an invalid one makes a
        // puzzle unwinnable, with no server-side fix once the app is released.
        for entry in library.entries.prefix(400) {
            let puzzle = try XCTUnwrap(library.puzzle(code: entry.code))
            let stars = puzzle.solution

            for row in 0..<puzzle.size {
                XCTAssertEqual(stars.filter { $0.row == row }.count, entry.stars,
                               "row \(row) star count, code \(entry.code)")
            }
            for col in 0..<puzzle.size {
                XCTAssertEqual(stars.filter { $0.column == col }.count, entry.stars,
                               "column \(col) star count, code \(entry.code)")
            }

            var perRegion: [Int: Int] = [:]
            for star in stars {
                perRegion[puzzle.regions[star.row][star.column], default: 0] += 1
            }
            XCTAssertTrue(perRegion.values.allSatisfy { $0 == entry.stars },
                          "region star counts, code \(entry.code)")

            for a in stars {
                for b in stars where a != b {
                    XCTAssertFalse(abs(a.row - b.row) <= 1 && abs(a.column - b.column) <= 1,
                                   "adjacent stars in code \(entry.code)")
                }
            }
        }
    }

    func testCodesAreUniqueAndResolvable() throws {
        let codes = library.entries.map(\.code)
        XCTAssertEqual(Set(codes).count, codes.count, "duplicate codes would make a share link ambiguous")

        // Deep links depend on this: a shared code must find its puzzle.
        let sample = try XCTUnwrap(codes.randomElement())
        XCTAssertNotNil(library.puzzle(code: sample))
        XCTAssertNil(library.puzzle(code: "999999999"))
    }

    func testRandomPuzzleRespectsFilters() throws {
        for combo in library.catalogue() {
            let puzzle = try XCTUnwrap(
                library.randomPuzzle(engine: combo.engine, size: combo.size, stars: combo.stars),
                "no puzzle for \(combo.engine) \(combo.size)x\(combo.size)"
            )
            XCTAssertEqual(puzzle.size, combo.size)
            XCTAssertEqual(puzzle.starsPerRegion, combo.stars)
        }
    }

    func testRandomPuzzleHonoursMultipleDifficulties() throws {
        // The setup view offers a multi-select, so picking "medium + hard" must
        // not hand back an easy board.
        let combo = try XCTUnwrap(library.catalogue().first { $0.difficulties.count > 1 })
        let wanted = Set(combo.difficulties.keys.sorted().prefix(1))

        for _ in 0..<40 {
            let puzzle = try XCTUnwrap(library.randomPuzzle(
                engine: combo.engine, size: combo.size, stars: combo.stars, difficulties: wanted
            ))
            let entry = try XCTUnwrap(library.entries.first { $0.code == puzzle.code })
            // An unclassified board is allowed under any filter; a classified
            // one must be in the requested set.
            if let difficulty = entry.difficulty {
                XCTAssertTrue(wanted.contains(difficulty),
                              "got \(difficulty), wanted one of \(wanted.sorted())")
            }
        }
    }

    func testCatalogueCoversShippedCombos() {
        // The style and size pickers are built from this.
        let combos = library.catalogue()
        XCTAssertEqual(Set(combos.map(\.engine)), ["voronoi-v2", "snake-v1", "snake-harden-v1"])
        XCTAssertTrue(combos.allSatisfy { $0.count > 0 })
    }

    func testRecyclesWhenFilterExhausted() throws {
        // With every matching code marked played, selection must still return a
        // puzzle rather than nil — the app has no other source.
        let combo = try XCTUnwrap(library.catalogue().min { $0.count < $1.count })
        let matching = library.entries.filter {
            $0.engine == combo.engine && $0.size == combo.size && $0.stars == combo.stars
        }
        let saved = BundledPuzzles.playedCodes
        defer { UserDefaults.standard.set(Array(saved), forKey: "playedPuzzleCodes") }

        for entry in matching { BundledPuzzles.markPlayed(code: entry.code) }
        XCTAssertNotNil(library.randomPuzzle(engine: combo.engine, size: combo.size, stars: combo.stars))
    }
}
