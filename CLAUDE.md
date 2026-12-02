# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Repository Structure

Sub-projects, each with its own dev workflow:

- `api/` — Cloudflare Worker (TypeScript, Hono, Cloudflare D1)
- `app/` — iOS app (Swift, SwiftUI) — built in Xcode only
- `web/` — Next.js web client (TypeScript, React 19, Tailwind v4)
- `packages/solver/` — shared Star Battle solver (TypeScript), used by `api/` and `web/`

The JS/TS sub-projects (`api/`, `web/`, `packages/*`) are npm workspaces under a
root `package.json`. Run `npm install` **once at the repo root** — it installs and
links every workspace; do not run `npm install` inside a sub-project. Everything
else still runs from inside the sub-project (`cd api && npm run dev`), or from the
root with `npm run <script> --workspace=<name>`.

There is **one lockfile**, `package-lock.json` at the root. `api/` and `web/` have no
lockfiles of their own and must not be given any: both declare `@queens/solver`, which
only the root lockfile resolves, so a subproject `npm ci` would look for that private
name on the public npm registry and fail (or, worse, install someone else's package).
CI installs from the root for the same reason.

`app/` is not a workspace — it is built in Xcode and shares no dependencies.

---

## API (`api/`)

```bash
npm install          # at the REPO ROOT, once (installs all workspaces)
cd api
npm run dev          # wrangler dev — listens on http://localhost:8787
npm test             # vitest run (single pass)
npm run test:watch   # vitest watch
npm run deploy       # wrangler deploy to production
```

Run a single test file:
```bash
cd api && npx vitest run src/generator/v2/__tests__/validator.test.ts
```

Local D1 database setup (first time only):
```bash
npx wrangler d1 execute queens --local --file=migrations/0001_create_puzzles.sql
```

**Wrangler bindings** (declared in `wrangler.toml`): `DB` (D1Database), `RATE_LIMITER` (rate limit, 60 req/60s per IP). These are typed in `src/bindings.ts`.

**Test runner**: Vitest. No test config file — uses Vitest defaults.

---

## Web (`web/`)

```bash
npm install          # at the REPO ROOT, once (installs all workspaces)
cd web
npm run dev      # next dev
npm run build    # next build
npm run lint     # eslint
```

API URL is configured via `NEXT_PUBLIC_API_URL` env var; defaults to `https://api.queens.knittedmice.com`.

**Note**: `web/AGENTS.md` contains a reminder that this Next.js version (16.2.6) may differ from training data. Read `node_modules/next/dist/docs/` before writing Next.js-specific code.

---

## Solver (`packages/solver/`)

Shared Star Battle constraint-propagation solver, published to the workspace as
`@queens/solver`. Imported by `api/scripts/seedPuzzlesV2.ts` (difficulty
classification at generation time) and by `web/` (interactive hints).

```bash
npm test --workspace=packages/solver
```

Exports `solve()`, `nextMove()`, `isComplete()` and `classifyDifficulty()`.

`nextMove()` returns the single next forced move with a structured `explain`
object and a human-readable `reason`. **`reason` is a lazy getter**, not a plain
string: the tier-4 look-ahead technique generates and discards enormous numbers
of candidate moves inside `cheapPropagate`, and building those strings eagerly
made the full solve ~500× slower. Add new explanations via the `explained()`
helper so the cost stays deferred.

This solver and `app/queens/StarBattleSolver.swift` are both ports of the same
`starbattle-solver.js` and **must stay behaviourally identical**. The parity test
replays all 600 cases in `app/queensTests/solver-reference.json` against both
teachable-only and full modes; run it after any change to the technique logic.

---

## iOS App (`app/`)

Build and run via Xcode — no CLI build commands. Tests run via Xcode's test navigator or `xcodebuild`.

**No configuration or network**: the app ships its puzzles and never calls the API. There is no `Config.plist`, no auth token and no registration.

**Bundled puzzle library**: `app/queens/Resources/puzzles.csv.gz` (~5,900 puzzles, 220 KB) is read by `BundledPuzzles.swift`, which serves random puzzles by style/size/difficulty and resolves a code to its board. Regenerate it with:

```bash
cd api && npx tsx scripts/buildPuzzleBundle.ts   # add --dry-run to see counts only
```

Codes come from the generator database unchanged, so a `queens://puzzle/<code>` link opens the same board on every install of the same build. A code outside the bundle shows "Puzzle not found", so **re-run the bundle script rather than hand-editing the asset**, and keep the shipped library stable within a release.

---

## Architecture

### Puzzle data model

The canonical puzzle format (v2, used by the API and web):
- `regions: number[][]` — N×N grid of region IDs (0-indexed, N regions total)
- `solution: number[][]` — `solution[row]` = sorted column indices of stars in that row

The iOS app uses a different internal model:
- `regions: [[Int]]` — same grid format
- `solution: Set<GridPosition>` — set of `{row, column}` positions

`BundledPuzzles.decode()` converts the bundled rows to the iOS format. The bundle stores `regions` as one base-36 digit per cell and `solution` as one digit per star (`stars` digits per row), which is ~3× smaller than nested JSON and avoids `JSONDecoder` on ~6,000 nested arrays at launch.

### Puzzle generation pipeline (API)

All generation logic is in `api/src/generator/v2/`. The orchestrator is `generatePuzzleV2()` in `index.ts`:

1. **`buildRegionsV2()`** (`regionBuilder.ts`) — BFS Voronoi growth from N random seeds with min Manhattan-distance spacing. Validates region sizes post-growth. Returns `null` on constraint failure.
2. **Symmetry/balance pre-filter** — rejects 180° rotationally symmetric layouts and regions where any single region exceeds 1.5× the average size.
3. **`solveStars()`** (`solver.ts`) — backtracking placement of k stars per row, enforcing row/column/region/adjacency constraints. Returns `null` if no valid placement exists.
4. **`hasUniqueSolutionV2()`** (`validator.ts`) — counts solutions up to 2 via backtracking; rejects anything other than exactly 1.

Max attempts: 500 for size ≤ 7, 2000 for size ≥ 8. Valid size/stars combos are defined in `puzzle/index.ts` as `ALLOWED_COMBOS`.

There is also an older v1 generator in `api/src/generator/` (union-find approach). It is no longer used in production — v2 is the active pipeline.

### Authentication flow

Web only — the iOS app ships its puzzles and makes no requests:
- On first use, `POST /auth/register` with a random nickname → returns `api_token`
- Token stored in localStorage as `queens_token`
- All puzzle requests send `X-API-Token: <token>` header
- A 401 response clears the stored token and triggers re-registration

### Validation (client-side)

Both clients implement local puzzle validation independently:
- Web: `web/lib/validator.ts` — checks row/col/region uniqueness and adjacency, returns `valid | incomplete | invalid` + a `Set<string>` of conflicting cell keys (`"row,col"`)
- iOS: `PuzzleValidator` in `StarBattlePuzzle.swift` — same logic but returns a typed `ValidationResult` enum with `ValidationError` cases

These are used for real-time conflict highlighting during gameplay, not for verifying correctness of generated puzzles.
