# Spatial hash grid

## What it is
A uniform grid that buckets units by cell so "who is near me?" touches a handful of cells instead of every unit. This version is rebuilt from scratch each frame with a counting sort, so it has no per-unit allocation and no linked lists. It is the simplest broad phase that scales to thousands of moving units.

![query on a grid](media/grid.png)

## When to use / when not
Use it when:
- many units of roughly the same size move every frame (crowds, bullets, flocks, RTS armies);
- your queries have a similar radius (separation, melee range, area damage).

Do not use it when:
- sizes vary wildly (a 2-unit rat and a 400-unit boss in one grid): use a [quadtree](../quadtree/) or two grids;
- the world is huge and mostly empty (a 1 px cell grid over a 100 km map wastes memory): hash cell coordinates into a dictionary or use a quadtree;
- fewer than about 200 units: the naive loop is just as fast and simpler.

## How it works
1. Pick a cell size close to your typical query radius.
2. Each frame: count units per cell, prefix sum the counts into `cellStart`, scatter unit ids into `cellItems` (a counting sort, O(n)).
3. A radius query visits only the cells overlapping the query's bounding box, and tests the exact distance for the items inside.
4. Pair search (`forEachPair`) runs one query per unit and keeps pairs with `j > i`.

Complexity: rebuild O(n + cells), query O(k + items in scanned cells), so for roughly uniform density the whole pair search is O(n * density) instead of O(n^2).

Memory: `cols * rows + 1` Int32 for `cellStart`, plus `n` Int32 for the items.

Tuning (all numbers are starting guesses, tune with your own density):

| Parameter | Start with | Effect |
|---|---|---|
| `cellSize` | 1.0 to 2.0 x typical query radius (guess) | Too small: many empty cells scanned. Too big: many false candidates per cell. |
| Query radius vs cell | radius <= cellSize scans at most 3x3 cells | radius = 3 cells scans 7x7 = 49 cells; use a bigger cell instead |
| World size | cover the playable area | out-of-world points are clamped into border cells, never lost |
| Rebuild frequency | every frame for moving units | static scenery can live in a separate grid built once |

Measured benchmark (release build, `swiftc -O`, Apple Silicon laptop class machine, best of 3, 2000 x 2000 world, radius 12, cell 12, uniform random points):

| Units | Naive pairs (ms) | Grid rebuild (ms) | Grid pair search (ms) | Pairs found |
|---|---|---|---|---|
| 1,000 | 0.387 | 0.035 | 0.035 | 54 |
| 2,000 | 1.542 | 0.048 | 0.096 | 230 |
| 5,000 | 10.021 | 0.092 | 0.521 | 1,456 |
| 10,000 | 35.014 | 0.177 | 1.364 | 5,717 |
| 20,000 | 147.826 | 0.266 | 4.346 | 22,713 |

The naive loop grows 4x when n doubles; the grid grows about 2x to 3x. Your numbers will differ (density, CPU), run `--bench` yourself. Density here is low; a dense blob of units costs more per query.

## Code walk-through
Files: `SpatialHashGrid.swift` (the grid), `main.swift` (tests, `--bench`, `--dump`).

The cell lookup clamps, so a unit that wanders outside the world never crashes the grid:
```swift
@inline(__always) private func cx(_ x: Float) -> Int {
    min(cols - 1, max(0, Int(((x - minX) * invCell).rounded(.down))))
}
```
`rounded(.down)` matters: plain `Int(-0.5)` truncates toward zero and puts negative coordinates in cell 0 instead of cell -1.

The rebuild is three passes over flat arrays:
```swift
for p in pts { cellStart[cy(p.y) * cols + cx(p.x) + 1] += 1 }   // count
for i in 0..<cells { cellStart[i + 1] += cellStart[i] }         // prefix sum
cellItems[Int(cursor[c])] = Int32(i); cursor[c] += 1            // scatter
```
After the prefix sum, `cellStart[c] ..< cellStart[c+1]` is the slice of `cellItems` for cell `c`. All buffers keep their capacity, so a warm rebuild allocates nothing.

The query loops over the cell rectangle and does the exact test, so the candidate set is already filtered:
```swift
if d.x * d.x + d.y * d.y <= r2 { visit(id) }
```
Callers get exactly the units inside the circle (including the unit itself, skip it in your own callback).

## Pitfalls
- Cell size much smaller than the radius: a radius of 10 on 1-unit cells scans 400+ cells per query. Keep radius within 1 to 3 cells.
- Forgetting to rebuild after moving units gives stale results with no error. Rebuild once per frame, after movement, before queries.
- Mutating positions between `rebuild` and `query`: the grid keeps its own copy of positions, so queries use the positions from the last rebuild.
- Items are indices into the array you passed. If you remove a unit with `swapAt`, ids change; map ids back to your entities every frame.
- Large units: a unit with radius 50 in a 10-unit grid is only stored in one cell. Either query with `radius + maxUnitRadius` or use a different structure for big things.
- Float precision far from the origin (above 100,000 units) makes cells jitter; keep the world near the origin or use `minX/minY`.
- Pair search reports the unit with itself only if you do not use `j > i`; callbacks from `query` do include the querying unit.

## How we test it
`main.swift` has 10 checks and prints `all checks PASS`:
- radius query equals brute force on 200 random queries (up to 3 cells wide);
- pair count equals the naive count; every pair appears once with `i < j`;
- out-of-world points are clamped and still found; far-away query centres do not crash;
- empty grid, 40 duplicates on one spot, negative origin;
- queries stay correct after units move and the grid is rebuilt;
- buffer capacity is stable across rebuilds (no per-frame growth);
- same seed gives the same result.

Run:
```
swiftc -O SpatialHashGrid.swift main.swift -o /tmp/shg && /tmp/shg
/tmp/shg --bench
python3 render.py      # writes media/grid.png
```

## Try this
1. Run `--bench` with cell size 4, 12, 48 and note where the pair search is fastest. Is it near the query radius?
2. Cluster all units into 10% of the world and benchmark again: the grid advantage shrinks because cells become crowded. Fix it with a smaller cell.
3. Add a second grid for static walls built once, and query both grids for collision.
