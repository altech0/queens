//
//  PuzzleCatalogue.swift
//  queens
//
//  What puzzle styles ship in the app, and which sizes and difficulties exist
//  for each. Drives the style and size pickers, built from the bundled puzzle
//  library rather than fetched, so the pickers only ever offer playable combos.
//

import Foundation
import os.log

// MARK: - Model

/// One size/stars combination of a style, with how many puzzles exist.
struct CatalogueSize: Codable, Hashable {
    let size: Int
    let stars: Int
    let count: Int
    /// Counts per difficulty bucket, so the picker can hide ones with no puzzles.
    let difficulties: [String: Int]

    /// Difficulty buckets that have at least one puzzle, in display order.
    var availableDifficulties: [String] {
        PuzzleConfig.allDifficulties.filter { (difficulties[$0] ?? 0) > 0 }
    }
}

/// One playable style, e.g. Original / Winding / Tangled.
struct CatalogueStyle: Codable, Hashable, Identifiable {
    /// Internal engine id, sent back as the `engine` query param.
    let engine: String
    let name: String
    let description: String
    let sizes: [CatalogueSize]

    var id: String { engine }

    var sizeOptions: [Int] { sizes.map(\.size) }

    func entry(forSize size: Int) -> CatalogueSize? {
        sizes.first { $0.size == size }
    }
}

struct PuzzleCatalogue: Codable, Hashable {
    let styles: [CatalogueStyle]

    var isEmpty: Bool { styles.isEmpty }

    func style(withEngine engine: String) -> CatalogueStyle? {
        styles.first { $0.engine == engine }
    }
}

// MARK: - Store

/// Builds the catalogue from the puzzle library shipped in the app bundle.
///
/// Was a `/catalogue` fetch with a UserDefaults cache and an Original-only
/// fallback. Now the library is local and complete, so there is nothing to
/// fetch, nothing to cache and no degraded state: what ships is what plays.
@Observable
final class PuzzleCatalogueStore {
    private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "com.app.queens",
        category: "PuzzleCatalogue"
    )

    /// Display names and blurbs for the shipped engines. These lived in the API
    /// registry while the catalogue came over the wire; with puzzles bundled,
    /// adding a style means a release anyway, so they live here.
    private static let styleInfo: [(engine: String, name: String, description: String)] = [
        ("voronoi-v2",      "Original", "Balanced regions that grow evenly from the centre out."),
        ("snake-v1",        "Winding",  "Long, twisting regions with narrow corridors."),
        ("snake-harden-v1", "Tangled",  "Winding regions, tuned to need the trickiest deductions."),
    ]

    private(set) var catalogue: PuzzleCatalogue

    /// Kept so the setup view's loading state compiles unchanged; building the
    /// catalogue from the bundle is synchronous, so it is never true.
    let isLoading = false
    /// Kept for the same reason. There is no degraded catalogue any more.
    let isFallback = false

    init() {
        catalogue = Self.build()
        Self.logger.info("📦 Catalogue from bundle: \(self.catalogue.styles.count) styles")
    }

    /// No-op: the catalogue cannot change without a new build. Retained so the
    /// views' `.task { await refresh() }` call sites need no edit.
    @MainActor
    func refresh() async {}

    private static func build() -> PuzzleCatalogue {
        let combos = BundledPuzzles.shared.catalogue()

        // Registry order, and only styles the bundle actually holds puzzles for,
        // so the picker can never offer a style with nothing behind it.
        let styles: [CatalogueStyle] = styleInfo.compactMap { info in
            let sizes = combos
                .filter { $0.engine == info.engine }
                .map { CatalogueSize(size: $0.size, stars: $0.stars, count: $0.count, difficulties: $0.difficulties) }
            guard !sizes.isEmpty else { return nil }
            return CatalogueStyle(
                engine: info.engine,
                name: info.name,
                description: info.description,
                sizes: sizes.sorted { $0.size < $1.size }
            )
        }
        return PuzzleCatalogue(styles: styles)
    }
}
