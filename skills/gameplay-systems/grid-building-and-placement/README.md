# grid-building-and-placement

![Multi-cell grid placement and power BFS](media/grid-building.png)

## What it is

A multi-cell grid building placement and utility-network engine in pure Swift for city builders, base builders, and strategy games. It supports arbitrary rectangular and L-shaped footprints rotated 0/90/180/270 degrees, bounds and collision validation, atomic self-overlapping moves, demolition with partial resource refunds, orthogonal adjacency synergy scoring, and live multi-source BFS utility propagation (power plants -> conduits -> consumers).

## When to use / when not

Use it as the core placement, adjacency, and utility-grid model for tile-based city builders, factory games, colony sims, and tower-defense base layers. Keeping occupancy, synergy, and BFS power propagation in a flat value-type grid makes ghost-preview validation, undo snapshots, and automated layout tests straightforward.

Do not use it for freeform non-grid placement (use continuous 2D spatial hashing or BVH overlap tests instead) or fluid/pressure networks with fractional capacity limits (replace the boolean BFS with a flow or resistance solver).

## How it works

1. **Arbitrary footprint rotation (`rotatedCells`)**: rotates every local cell `(x, y)` clockwise by `0 / 90 / 180 / 270` degrees (`(x, y) -> (-y, x) -> (-x, -y) -> (y, -x)`), then shifts by `(-minX, -minY)` so the rotated bounding box always anchors cleanly at `(0, 0)`. This works identically for rectangles (`2x3 <-> 3x2`) and concave polygons such as interlocking L-shapes.
2. **Flat occupancy validation and atomic self-overlapping moves**: `occupancy` maps `y * width + x` to `0` (empty) or `instanceID`. `validatePlacement(..., ignoringInstanceID:)` lets `move(instanceID:to:rotation:)` shift or rotate a building onto cells it currently occupies without falsely colliding with itself, while rolling back cleanly if another building or river blocks the target.
3. **Demolition and refunds**: `demolish(instanceID:)` frees every occupied cell, refunds `floor(cost * refundRate)` to `treasury`, and recomputes the utility network immediately.
4. **Adjacency synergy scoring**: inspects all 4-connected orthogonal neighbor tiles outside the building's own footprint, deduplicating neighbor building IDs (so a multi-cell granary counts once even if two cells touch) while counting each adjacent matching terrain tile (such as river tiles along a farm's edge).
5. **Multi-source BFS power propagation**: seeds a queue with every cell of every `generatesPower` building, walks orthogonal neighbors through `conductsPower` tiles (conduits/roads), and marks any orthogonally touching `requiresPower` building as powered without letting consumers re-broadcast power. Demolishing a choke-point conduit immediately recomputes the graph and cuts power to only the disconnected subgraph.

| Parameter / Metric | Value | Status | Notes |
|---|---|---|---|
| Demolish refund rate | `0.75` (`75%` of build cost) | GUESS | Forgiving enough to encourage base redesigns |
| Farm river / granary synergy | `+10 / river tile`, `+15 / granary` | GUESS | Rewards riverside L-farm + granary clustering |
| 2x3 Granary demolish refund (`120` cost) | `90 gold` (`500 -> 380 -> 470`) | MEASURED | All 6 occupancy cells cleared atomically |
| L-Farm synergy before / with / after Granary | `30 -> 45 -> 30` | MEASURED | 3 river tiles (`+30`) + 1 granary (`+15`) |
| 12x9 demo city power before vs after `(6,3)` cut | `7/7` powered -> `4/7` west, `3/7` east cut | MEASURED | Exact disconnected subgraph unpowered |
| 2000 power BFS passes on 32x32 city (`245` buildings, Apple Silicon laptop class) | `40.87 us/pass` (`81.74 ms` total) | MEASURED | Recomputing full grid on edit is instant |

## Code walk-through

```swift
public mutating func recomputePowerNetwork() {
    poweredCells.removeAll(keepingCapacity: true)
    poweredBuildingIDs.removeAll(keepingCapacity: true)

    var queue: [GridPoint] = []
    var head = 0

    for id in buildings.keys.sorted() {
        guard let b = buildings[id], let def = catalog[b.defID], def.generatesPower else { continue }
        poweredBuildingIDs.insert(id)
        for p in b.cells {
            if poweredCells.insert(p).inserted {
                queue.append(p)
            }
        }
    }

    let dirs = [GridPoint(1, 0), GridPoint(-1, 0), GridPoint(0, 1), GridPoint(0, -1)]
    while head < queue.count {
        let cur = queue[head]
        head += 1
        for d in dirs {
            let np = GridPoint(cur.x + d.x, cur.y + d.y)
            guard inBounds(np) else { continue }
            let occ = occupancy[index(np)]
            guard occ != 0, let nb = buildings[occ], let nbDef = catalog[nb.defID] else { continue }
            if nbDef.requiresPower || nbDef.conductsPower || nbDef.generatesPower {
                poweredBuildingIDs.insert(occ)
            }
            if nbDef.conductsPower || nbDef.generatesPower {
                for cell in nb.cells where poweredCells.insert(cell).inserted {
                    queue.append(cell)
                }
            }
        }
    }
}
```

Recomputing BFS from scratch on every placement, move, or demolition takes ~41 us even on a 32x32 city with 245 buildings and avoids all subtle stale-graph bugs caused by incremental edge-removal algorithms.

## Pitfalls

1. **Blocking a building from moving onto its own old cells.** A naive `move` that validates against the current occupancy grid rejects shifting a `2x3` building 1 tile right because it overlaps itself. Pass `ignoringInstanceID` into `validatePlacement`.
2. **Storing only bounding boxes instead of per-cell footprints.** Bounding-box collision prevents placing a second L-shaped building inside the empty notch of the first L-shape. Always store and test explicit `localCells`.
3. **Letting consumers daisy-chain power unintentionally.** If houses also push their cells into the BFS queue, demolishing a choke-point conduit fails to cut power whenever two houses touch. Restrict BFS expansion strictly to `generatesPower` and `conductsPower` tiles.
4. **Double-counting multi-cell neighbors in synergy scoring.** Scanning every cell of a `3x2` building and adding `+15` per adjacent granary cell awards `+30` or `+45` for a single touching granary. Collect unique neighbor `instanceID`s in a `Set` first.
5. **Trying to maintain power connectivity incrementally on demolish.** Removing one conduit tile can either split the grid into two islands or leave it connected via a back-loop. Full multi-source BFS is O(V + E), takes microseconds, and is impossible to desync.

## How we test it

Compile and run the 11 checks with:

```sh
swiftc -O -swift-version 5 GridBuilding.swift main.swift -o /tmp/t_grid && /tmp/t_grid && rm -f /tmp/t_grid
```

Regenerate `media/grid-building.png` directly from Swift `--dump` data with:

```sh
/opt/homebrew/bin/python3 -B render.py
```

The 11 checks in `main.swift` verify: exact 0/90/180/270 degree rotation of a 2x3 footprint, out-of-bounds rejection with zero mutation, overlap collision reporting exact blocking ID, valid interlocking placement of two L-shaped buildings, demolish cell clearing and 75% refund, atomic self-overlapping move with rotation, rollback of invalid moves onto other buildings, orthogonal river and granary synergy updates on place and demolish, full conduit BFS propagation to all 7 consumers, exact subgraph power cut when demolishing choke conduit `(6,3)`, and state-hash determinism.

## Try this

1. Add a second utility network (such as `waterPipe` / `waterPump`) by generalizing `recomputePowerNetwork` to take a `UtilityKind` parameter and verifying that a building requiring both power and water reports full efficiency only when connected to both BFS graphs.
2. Add a capacity budget to each `power_plant` (for example, 40 MW generated, 10 MW per consumer) and compute total grid supply vs demand per connected component so overloaded subgrids enter brownout.
3. Add a `T-shaped` 4-cell building to `makeCityCatalog()` and write a test verifying all 4 distinct rotations (`0/90/180/270`) produce 4 distinct normalized cell sets.
