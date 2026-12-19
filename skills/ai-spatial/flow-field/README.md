# Flow field

## What it is
A flow field is a grid where every cell stores the direction to walk toward a goal. One Dijkstra search from the goal fills a cost-to-goal ("integration") field, then each cell points at its cheapest neighbour. Any number of units read their direction with an array lookup, so a few hundred units cost almost nothing per frame.

![flow field arrows and unit trails](media/flowfield.png)

The map has two walls, a gap at the top and bottom, and a mud patch (green tint). Brighter blue means closer to the goal (magenta ring). Yellow lines are 16 units that started on the left; they all took the cheapest route through the gaps.

## When to use / when not
Use it when:
- many units share one goal or a few goals (RTS armies, tower defense creeps, zombie hordes, evacuation);
- the goal moves rarely (rebuild when it changes or when walls change);
- you want crowds to flow around obstacles without per-unit searches.

Do not use it when:
- every unit has its own goal: [A*](../pathfinding-astar/) per unit is cheaper;
- the map is enormous and only a few units walk it (building the whole field wastes time; build only in a window or use hierarchical search);
- you need exact smooth paths in open space: add [steering](../steering-behaviours/) on top.

## How it works
1. Integration pass: Dijkstra with a binary heap, starting with all goal cells at cost 0. An edge between neighbours costs `cost[destination] * (1 or sqrt 2)`, where cost 1 is plain ground, 4 is mud (starting guess) and 0 or less is a wall. Diagonals are not allowed if either side cell is a wall (no corner cutting).
2. Direction pass: for each cell, check all allowed neighbours and pick the one with the smallest `stepCost + integration[neighbour]`. The direction is that move, normalised.
3. Units: `pos += direction * speed * dt`. Two lookups are provided:
   - `cellDirection`: the cell the unit is in (8 possible headings, a little "chessboard" looking);
   - `smoothDirection`: bilinear blend of the four nearest cell centres, renormalised (smooth curves).

Complexity: build O(V log V) for V cells; per unit per frame O(1).

Measured (release build, `swiftc -O`, Apple Silicon laptop class machine, best of 5, random map with 20% walls and 10% mud so many cells are unreachable pockets and cost nothing):

| Task | Time |
|---|---|
| Build 64x64 (4,096 cells) | 0.81 ms |
| Build 128x128 (16,384 cells) | 3.32 ms |
| Build 256x256 (65,536 cells) | 13.21 ms |
| Build 512x512 (262,144 cells) | 55.04 ms |
| Move 500 units, smooth sampling | 0.011 ms per frame |
| Move 5,000 units | 0.105 ms per frame |
| Move 50,000 units | 1.320 ms per frame |

Tuning (starting guesses):

| Parameter | Start | Notes |
|---|---|---|
| Cell size | about the unit diameter | smaller cells: finer paths but build time grows with the square |
| Mud / road cost | 4 / 1 | ratio decides when units detour; test with your tile types |
| Rebuild trigger | goal moved to another cell, or a wall/door changed | do not rebuild every frame |
| Sampling | smooth for looks, cell for debugging | smooth can point into a wall next to a corner, see Pitfalls |
| Window | whole map for small maps (<= 256x256) | for bigger maps rebuild only around the units, spread over frames |

## Code walk-through
Files: `FlowField.swift`, `main.swift` (tests, `--bench`, `--dump`).

Dijkstra runs outward from the goals. Walking from neighbour `n` into `cur` pays the entering cost of `cur`, so that is the edge weight, and the move must be legal in the forward direction (`n` to `cur`):
```swift
guard map.walkable(nx, ny), stepCost(nx, ny, -dx, -dy) != nil else { continue }
let nc = it.c + map.cost[cur] * (dx != 0 && dy != 0 ? FlowField.sqrt2 : 1)
if nc < integration[ni] { integration[ni] = nc; push(Item(c: nc, node: Int32(ni))) }
```
The direction pass picks the neighbour with the smallest total, not the smallest integration value. Those differ when a diagonal neighbour has a lower value but costs more to step onto:
```swift
let total = step + integration[map.index(x + dx, y + dy)]
if total < best - 1e-5 { best = total; bd = SIMD2(Float(dx), Float(dy)) }
```
`smoothDirection` samples the four cell centres around the point (cell centres are at `x + 0.5`) and renormalises. `stepUnits` falls back to the exact cell direction if the smooth step would land in a wall.

## Pitfalls
- Choosing the neighbour with the smallest integration value instead of smallest step plus integration gives slightly wrong diagonals on weighted terrain.
- Goal cell in a wall: nothing is reachable and every direction is zero. Snap goals to a walkable cell.
- Units pile up at the goal because all arrows point to one cell. Use an arrival radius, stop units whose cell integration is below a threshold, or give each unit its own goal slot (see [formations](../formation-and-group-movement/)).
- Smooth blending near wall corners can aim into a wall; clamp or fall back to the cell direction (done in `stepUnits`). Better still, add a collision response.
- Rebuilding the whole field every frame for a moving target. Rebuild only when the goal changes cells, or compute a field per "region" and update at 5 Hz.
- Integer direction math: directions are normalised, so `Int(d.x)` truncates 0.707 to 0. Use `rounded()` or store the move index (we do this in the test).
- Many units, one field is great, but units still overlap each other. Flow fields do not do unit-unit avoidance; add [separation](../steering-behaviours/).
- Big maps: build time is linear in cells, so budget it with [time slicing](../time-slicing-and-budgeting/) or restrict to a window.

## How we test it
10 checks, prints `all checks PASS`:
- integration equals an independent relaxation-until-stable reference on 25 random maps;
- goal cost 0 with no direction; walls and enclosed cells have infinite cost and zero direction;
- from every reachable cell on 20 random maps, following directions strictly decreases cost and reaches the goal;
- two goals: cells flow to the nearer one;
- weighted terrain bounds, closing and opening a gate then rebuilding changes reachability;
- 300 units reach the goal on the demo map and never stand in a wall cell;
- smooth sampling at a cell centre equals the cell direction, zero outside the map;
- determinism.

Run:
```
swiftc -O FlowField.swift main.swift -o /tmp/ff && /tmp/ff
/tmp/ff --bench
python3 render.py   # writes media/flowfield.png
```

## Try this
1. Add a second goal on the far side and watch the army split into two streams. Move the goal into the mud: do units route around it?
2. Close the gap in the left wall (`setCost`) and rebuild: measure how many units are rerouted and how long the rebuild takes.
3. Replace `cellDirection` with `smoothDirection` in the trail picture and compare how often trails touch wall corners.
