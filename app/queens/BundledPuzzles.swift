import Foundation
import OSLog

/// The puzzle library shipped inside the app.
///
/// Replaces the network fetch: every puzzle is read from `puzzles.csv.gz` in the
/// app bundle, so a board appears immediately and play works with no connection.
/// Codes come from the generator's database unchanged, so a `queens://puzzle/<code>`
/// link shared from one install resolves on every other install of the same build.
///
/// The file is one puzzle per line, gzip-compressed, written by
/// `api/scripts/buildPuzzleBundle.ts`:
///
///     code,engine,size,stars,difficulty,regions,solution
///
/// `regions` is the grid flattened to one base-36 digit per cell; `solution` is
/// one base-36 digit per star, `stars` digits per row. See that script for why
/// this rather than nested JSON.
@Observable
final class BundledPuzzles {
    static let shared = BundledPuzzles()

    private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "com.app.queens",
        category: "BundledPuzzles"
    )

    /// One puzzle, parsed lazily into `StarBattlePuzzle` only when played.
    /// Holding the encoded strings keeps ~6k entries cheap: decoding every grid
    /// up front would allocate ~600k small arrays for boards nobody opens.
    struct Entry {
        let code: String
        let engine: String
        let size: Int
        let stars: Int
        let difficulty: String?   // nil for rows predating the difficulty backfill
        fileprivate let regions: Substring
        fileprivate let solution: Substring
    }

    /// Every bundled puzzle, in file order.
    private(set) var entries: [Entry] = []
    /// Code → index into `entries`, for deep-link and manual code lookup.
    private var byCode: [String: Int] = [:]
    /// Backing storage the `Substring`s in `entries` point into.
    private var raw: String = ""

    private(set) var loadError: String?

    private init() {
        load()
    }

    // MARK: - Loading

    private func load() {
        let started = Date()
        guard let url = Bundle.main.url(forResource: "puzzles", withExtension: "csv.gz") else {
            loadError = "Puzzle library missing from the app bundle."
            Self.logger.error("❌ puzzles.csv.gz not found in bundle")
            return
        }
        do {
            let gz = try Data(contentsOf: url)
            let data = try Gzip.inflate(gz)
            guard let text = String(data: data, encoding: .utf8) else {
                throw CocoaError(.fileReadInapplicableStringEncoding)
            }
            raw = text
            parse(raw)
            Self.logger.info("✅ Loaded \(self.entries.count) puzzles in \(Int(Date().timeIntervalSince(started) * 1000))ms")
        } catch {
            loadError = "Could not read the puzzle library."
            Self.logger.error("❌ Failed to load bundle: \(error.localizedDescription)")
        }
    }

    private func parse(_ text: String) {
        var parsed: [Entry] = []
        parsed.reserveCapacity(6_000)
        var index: [String: Int] = [:]
        index.reserveCapacity(6_000)

        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            // Split into exactly 7 fields; a malformed line is skipped rather
            // than failing the whole load, so one bad row cannot brick the app.
            let f = line.split(separator: ",", omittingEmptySubsequences: false)
            guard f.count == 7,
                  let size = Int(f[2]),
                  let stars = Int(f[3]),
                  f[5].count == size * size,
                  f[6].count == size * stars
            else {
                Self.logger.warning("⚠️ Skipping malformed line: \(String(line.prefix(40)))")
                continue
            }
            let code = String(f[0])
            parsed.append(Entry(
                code: code,
                engine: String(f[1]),
                size: size,
                stars: stars,
                difficulty: Self.difficultyName(f[4]),
                regions: f[5],
                solution: f[6]
            ))
            index[code] = parsed.count - 1
        }

        entries = parsed
        byCode = index
        if parsed.isEmpty { loadError = "The puzzle library is empty." }
    }

    private static func difficultyName(_ code: Substring) -> String? {
        switch code {
        case "e": return "easy"
        case "m": return "medium"
        case "h": return "hard"
        default:  return nil   // '?' — unclassified, matches any difficulty filter
        }
    }

    // MARK: - Lookup

    /// The puzzle with this code, or nil if it is not in this build's library.
    func puzzle(code: String) -> StarBattlePuzzle? {
        guard let i = byCode[code] else {
            Self.logger.info("ℹ️ Code \(code) not in bundled library")
            return nil
        }
        return decode(entries[i])
    }

    /// A random puzzle matching the filters, preferring ones not played yet.
    ///
    /// `difficulties` is the set the player has selected; empty means no
    /// preference. Once every match has been played the history for that filter
    /// is cleared and selection starts over, so the app never reports "no
    /// puzzles left".
    func randomPuzzle(engine: String? = nil,
                      size: Int? = nil,
                      stars: Int? = nil,
                      difficulties: Set<String> = []) -> StarBattlePuzzle? {
        let matches = entries.indices.filter { i in
            let e = entries[i]
            if let engine, e.engine != engine { return false }
            if let size, e.size != size { return false }
            if let stars, e.stars != stars { return false }
            // An unclassified puzzle (nil difficulty) is eligible under any
            // filter rather than being unreachable.
            if !difficulties.isEmpty, let d = e.difficulty, !difficulties.contains(d) { return false }
            return true
        }
        guard !matches.isEmpty else {
            Self.logger.warning("⚠️ No bundled puzzle matches engine=\(engine ?? "any") size=\(size ?? 0) stars=\(stars ?? 0) difficulties=\(difficulties.sorted().joined(separator: "/"))")
            return nil
        }

        let played = Self.playedCodes
        let fresh = matches.filter { !played.contains(entries[$0].code) }
        if fresh.isEmpty {
            // Exhausted this filter: forget the matching codes so they can come
            // round again, leaving history for other filters intact.
            Self.forget(codes: matches.map { entries[$0].code })
            Self.logger.info("ℹ️ All matching puzzles played — recycling")
        }
        guard let pick = (fresh.isEmpty ? matches : fresh).randomElement() else { return nil }
        return decode(entries[pick])
    }

    // MARK: - Decoding

    private func decode(_ e: Entry) -> StarBattlePuzzle? {
        var grid: [[Int]] = []
        grid.reserveCapacity(e.size)
        var cursor = e.regions.startIndex
        for _ in 0..<e.size {
            var row: [Int] = []
            row.reserveCapacity(e.size)
            for _ in 0..<e.size {
                guard let id = e.regions[cursor].hexDigitValue ?? Int(String(e.regions[cursor]), radix: 36) else { return nil }
                row.append(id)
                cursor = e.regions.index(after: cursor)
            }
            grid.append(row)
        }

        var solution = Set<GridPosition>()
        var sCursor = e.solution.startIndex
        for row in 0..<e.size {
            for _ in 0..<e.stars {
                guard let col = Int(String(e.solution[sCursor]), radix: 36) else { return nil }
                solution.insert(GridPosition(row: row, column: col))
                sCursor = e.solution.index(after: sCursor)
            }
        }

        return StarBattlePuzzle(
            size: e.size,
            starsPerRegion: e.stars,
            regions: grid,
            solution: solution,
            code: e.code
        )
    }

    // MARK: - Played history

    private static let playedKey = "playedPuzzleCodes"

    static var playedCodes: Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: playedKey) ?? [])
    }

    /// Records a code so `randomPuzzle` stops offering it until recycled.
    static func markPlayed(code: String?) {
        guard let code else { return }
        var played = playedCodes
        guard played.insert(code).inserted else { return }
        UserDefaults.standard.set(Array(played), forKey: playedKey)
    }

    private static func forget(codes: [String]) {
        var played = playedCodes
        for code in codes { played.remove(code) }
        UserDefaults.standard.set(Array(played), forKey: playedKey)
    }

    /// One shipped style/size/stars combo, with how many puzzles back it.
    struct Combo {
        let engine: String
        let size: Int
        let stars: Int
        let count: Int
        /// Puzzles per difficulty bucket, so a picker can hide empty ones.
        let difficulties: [String: Int]
    }

    /// Distinct style/size/stars combos present in the library, for the pickers.
    /// Replaces the `/catalogue` endpoint: the app can only offer what it ships.
    func catalogue() -> [Combo] {
        var counts: [String: (engine: String, size: Int, stars: Int, count: Int, difficulties: [String: Int])] = [:]
        for e in entries {
            let key = "\(e.engine):\(e.size):\(e.stars)"
            var combo = counts[key] ?? (e.engine, e.size, e.stars, 0, [:])
            combo.count += 1
            // Unclassified puzzles are playable but cannot be offered as a
            // difficulty choice, so they count only towards the total.
            if let d = e.difficulty { combo.difficulties[d, default: 0] += 1 }
            counts[key] = combo
        }
        return counts.values
            .map { Combo(engine: $0.engine, size: $0.size, stars: $0.stars, count: $0.count, difficulties: $0.difficulties) }
            .sorted { ($0.engine, $0.size, $0.stars) < ($1.engine, $1.size, $1.stars) }
    }
}
