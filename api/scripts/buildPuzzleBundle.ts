/**
 * Builds the puzzle bundle shipped inside the iOS app.
 *
 * The app reads this file instead of calling the API: every puzzle is local, so
 * play starts instantly and works offline. Codes are carried over from the
 * database unchanged, so a `queens://puzzle/<code>` link shared from any install
 * resolves on every other install.
 *
 * Output format — one puzzle per line, gzipped:
 *
 *     code,engine,size,stars,difficulty,regions,solution
 *
 * `regions` is the N×N grid flattened to one base-36 digit per cell (region id,
 * always < 36 since the largest board is 10×10 with 10 regions). `solution` is
 * one base-36 digit per star, grouped row by row — `stars` per row, so the app
 * splits it into rows of that width. Both avoid the bracket-and-comma overhead
 * of nested JSON, which is ~3× larger for the same information and slower to
 * parse on device.
 *
 * Usage:
 *   npx tsx scripts/buildPuzzleBundle.ts [--out <path>] [--per-combo <n>] [--dry-run]
 */

import { execSync } from 'child_process'
import { gzipSync } from 'zlib'
import { writeFileSync, mkdirSync } from 'fs'
import { dirname, resolve } from 'path'

// How many puzzles to take per (engine, size, stars) combo. Chosen to keep the
// bundle a few hundred KB: at ~55 bytes gzipped per puzzle, 6k puzzles is
// ~350KB, which is noise next to the app's image assets. A single user cannot
// exhaust 1,000 boards of one combo, so a larger bundle buys nothing.
const DEFAULT_PER_COMBO: Record<string, number> = {
  'snake-v1:8:1': 800,
  'snake-v1:9:1': 1000,
  'snake-v1:10:1': 1000,
  'voronoi-v2:8:1': 1000,
  'voronoi-v2:10:2': 1000,
  'snake-harden-v1:9:1': 500,
  'snake-harden-v1:10:1': 500,
  // Saturated combos: fewer exist than any cap, so ship the lot.
  'voronoi-v2:5:1': Infinity,
  'voronoi-v2:6:1': Infinity,
  'snake-harden-v1:8:1': Infinity,
}

interface PuzzleRow {
  code: number | null
  engine: string
  grid_size: number
  stars: number
  difficulty: string | null
  regions: string
  solution: string
}

const args = process.argv.slice(2)
const flag = (name: string): string | undefined => {
  const i = args.indexOf(name)
  return i >= 0 ? args[i + 1] : undefined
}
const dryRun = args.includes('--dry-run')
const outPath = resolve(flag('--out') ?? '../app/queens/Resources/puzzles.csv.gz')
const perComboOverride = flag('--per-combo') ? Number(flag('--per-combo')) : undefined

function query<T>(sql: string): T[] {
  // --json keeps numbers as numbers; the CLI is the only way to reach remote D1
  // without minting an API token for this script.
  const out = execSync(
    `npx wrangler d1 execute queens --remote --json --command ${JSON.stringify(sql)}`,
    { cwd: process.cwd(), maxBuffer: 512 * 1024 * 1024, stdio: ['pipe', 'pipe', 'inherit'] }
  ).toString()
  // Wrangler prefixes the JSON with config warnings, so start at the array.
  const start = out.indexOf('[')
  if (start < 0) throw new Error(`unexpected wrangler output: ${out.slice(0, 200)}`)
  return JSON.parse(out.slice(start))?.[0]?.results ?? []
}

/** Flattened grid of region ids, one base-36 digit per cell. */
function encodeRegions(json: string, size: number): string {
  const grid = JSON.parse(json) as number[][]
  if (grid.length !== size) throw new Error(`expected ${size} rows, got ${grid.length}`)
  let out = ''
  for (const row of grid) {
    if (row.length !== size) throw new Error(`expected ${size} cols, got ${row.length}`)
    for (const cell of row) {
      if (cell < 0 || cell > 35) throw new Error(`region id ${cell} out of base-36 range`)
      out += cell.toString(36)
    }
  }
  return out
}

/** Star columns row by row, one base-36 digit each, `stars` per row. */
function encodeSolution(json: string, size: number, stars: number): string {
  const rows = JSON.parse(json) as number[][]
  if (rows.length !== size) throw new Error(`expected ${size} solution rows, got ${rows.length}`)
  let out = ''
  for (const cols of rows) {
    if (cols.length !== stars) throw new Error(`expected ${stars} stars, got ${cols.length}`)
    for (const col of cols) {
      if (col < 0 || col >= size) throw new Error(`star column ${col} outside grid`)
      out += col.toString(36)
    }
  }
  return out
}

const DIFFICULTY_CODE: Record<string, string> = { easy: 'e', medium: 'm', hard: 'h' }

function main() {
  console.log('Reading combos from prod…')
  const combos = query<{ engine: string; grid_size: number; stars: number; n: number }>(
    'SELECT engine, grid_size, stars, COUNT(*) AS n FROM puzzles WHERE code IS NOT NULL GROUP BY engine, grid_size, stars ORDER BY engine, grid_size, stars'
  )

  const lines: string[] = []
  const summary: string[] = []
  let skipped = 0

  for (const combo of combos) {
    const key = `${combo.engine}:${combo.grid_size}:${combo.stars}`
    const cap = perComboOverride ?? DEFAULT_PER_COMBO[key] ?? 0
    if (cap === 0) {
      summary.push(`  ${key.padEnd(24)} skipped (not in bundle)`)
      continue
    }

    // Spread the sample across difficulties rather than taking the first N by
    // code: ordering by code alone would bias towards whichever combos were
    // seeded earliest, and ORDER BY RANDOM() would make the bundle differ on
    // every build. `rand` is a stored per-row value, so the sample is both
    // varied and reproducible across builds.
    const limit = cap === Infinity ? combo.n : Math.min(cap, combo.n)
    // Kept on one line: wrangler's --command does not survive embedded newlines.
    const rows = query<PuzzleRow>(
      `SELECT code, engine, grid_size, stars, difficulty, regions, solution FROM puzzles WHERE code IS NOT NULL AND engine = '${combo.engine}' AND grid_size = ${combo.grid_size} AND stars = ${combo.stars} ORDER BY rand LIMIT ${limit}`
    )

    let taken = 0
    for (const row of rows) {
      try {
        const regions = encodeRegions(row.regions, row.grid_size)
        const solution = encodeSolution(row.solution, row.grid_size, row.stars)
        // Rows predating the 0019 backfill can still have a NULL difficulty.
        // They stay playable; the app treats '?' as "no difficulty filter".
        const diff = row.difficulty ? (DIFFICULTY_CODE[row.difficulty] ?? '?') : '?'
        lines.push(`${row.code},${row.engine},${row.grid_size},${row.stars},${diff},${regions},${solution}`)
        taken++
      } catch (err) {
        // A malformed row must not abort the build; it is dropped and counted.
        skipped++
        console.warn(`  ! code ${row.code}: ${(err as Error).message}`)
      }
    }
    summary.push(`  ${key.padEnd(24)} ${String(taken).padStart(5)} of ${combo.n}`)
  }

  const body = lines.join('\n')
  const gz = gzipSync(Buffer.from(body, 'utf8'), { level: 9 })

  console.log('\nBundle contents:')
  summary.forEach(l => console.log(l))
  console.log(`\n  puzzles:  ${lines.length}`)
  if (skipped) console.log(`  dropped:  ${skipped} malformed`)
  console.log(`  raw:      ${(body.length / 1024).toFixed(0)} KB`)
  console.log(`  gzipped:  ${(gz.length / 1024).toFixed(0)} KB`)

  // Codes are the sharing identifier, so a collision would make one puzzle
  // unreachable by link. The DB has a UNIQUE index, but the bundle is what
  // ships, so assert it here too.
  const codes = new Set(lines.map(l => l.slice(0, l.indexOf(','))))
  if (codes.size !== lines.length) throw new Error(`duplicate codes in bundle (${lines.length - codes.size})`)

  if (dryRun) {
    console.log('\n--dry-run: nothing written')
    return
  }
  mkdirSync(dirname(outPath), { recursive: true })
  writeFileSync(outPath, gz)
  console.log(`\nWrote ${outPath}`)
}

main()
