# Pathfinding with A* on a grid

## What it is
A* finds the cheapest route between two grid cells by always expanding the cell with the lowest `f = g + h`, where `g` is the cost so far and `h` is a guess of the cost left. With an admissible guess it is optimal, and it expands far fewer cells than Dijkstra. This sample supports 4 or 8 directions, four diagonal rules, weighted terrain, five heuristics, tie breaking and a weighted (faster, not optimal) mode.

![A* vs Dijkstra](media/astar.png)

Left: A* (octile) expanded 397 cells. Right: Dijkstra (zero heuristic) expanded 1211 cells for the same path cost (47.8). Blue is closed, green is the open set (frontier), the yellow line is the path.

## When to use / when not
Use it for one unit (or a few) asking for a route now and then: RTS commands, roguelike enemies, click to move.

Do not use it when:
- hundreds of units go to the same goal: one [flow field](../flow-field/) is cheaper than hundreds of searches;
- the map is open and huge: add hierarchical pathfinding (clusters) or jump point search;
- you need smooth any-angle paths on a navmesh: use a navmesh and funnel algorithm; A* paths on grids look jagged and need smoothing.

## How it works
1. Keep a priority queue (open set) ordered by `f`. Start with the start cell, `g = 0`.
2. Pop the lowest `f`. If it is the goal, walk the parent links back and stop.
3. For each walkable neighbour, `ng = g + stepCost`; if better than the known `g`, record parent and push.
4. Mark the popped cell closed so it is never expanded again.

Step cost here is `cost[destination] * (1 or sqrt 2)`. A cell with cost 4 is "mud": four times as slow as cost 1 ground. Cost 0 or less is a wall. The heuristic must never overestimate, so with a minimum cost of 1 per step it stays admissible.

Heuristics (8 directions, diagonal cost sqrt 2):

| Heuristic | Formula (dx, dy absolute) | Admissible with 8 dirs? | Note |
|---|---|---|---|
| zero | 0 | yes | Dijkstra, slowest |
| manhattan | dx + dy | NO for 8 dirs (overestimates diagonals), yes for 4 dirs | use only with 4 directions |
| chebyshev | max(dx, dy) | yes | too optimistic (ignores sqrt 2), expands more |
| euclidean | sqrt(dx^2 + dy^2) | yes | straight line, slightly too optimistic |
| octile | (dx + dy) + (sqrt2 - 2) * min(dx, dy) | yes, exact on open ground | best for 8 dirs |

Measured on 100 random 64x64 maps (20% walls, 10% mud, corner to corner, release build; 53 were solvable; counts are average cells expanded):

| Setting | Avg expanded | Avg path cost |
|---|---|---|
| zero (Dijkstra) | 3260 | 107.9 |
| chebyshev | 2103 | 107.9 |
| euclidean | 1801 | 107.9 |
| octile | 1428 | 107.9 |
| octile, weight 2 | 135 | 115.9 |
| octile, weight 4 | 113 | 127.2 |

Tie breaking, open 60x60 grid, 4 directions, manhattan: expanded 2646 with FIFO ties versus 102 when ties prefer the larger `g` (the cell closer to the goal). Same path cost (101). On open ground thousands of cells tie on `f`; the tie rule decides whether you search a diamond or a line.

Diagonal rules (`DiagonalRule`):
- `never`: 4 directions, robust, blocky paths.
- `noCornerCutting` (default, recommended): a diagonal step needs both side cells walkable. Units never clip wall corners.
- `ifEitherFree`: allowed if at least one side is open. Looks tighter, but a unit with a radius may clip.
- `throughGaps`: always allowed. Units slip between two walls touching at a corner. Almost always a bug.

Complexity: O(E log V) with a binary heap, worst case. Memory: arrays of `width * height` for g, parent and closed. Weighted A* (`weight` greater than 1, a starting guess of 1.5 to 2 for games) multiplies `h`: paths are at most `weight` times costlier than optimal but the search can be 10x faster.

Starting-guess numbers: heap tie tolerance 1e-4, weight 1.0 (optimal) by default, mud cost 4, wall cost 0.

## Code walk-through
Files: `AStar.swift` (grid, heap, search), `main.swift` (tests, `--stats`, `--dump`).

The heap comparator carries the whole tie-break story:
```swift
if abs(x.f - y.f) > 1e-4 { return x.f < y.f }
if deeperFirst && abs(x.g - y.g) > 1e-4 { return x.g > y.g }
return x.seq < y.seq
```
Equal `f`: prefer the entry with larger `g` (deeper), else the older insertion for a stable, deterministic order.

Lazy deletion avoids a decrease-key operation. When a cell is reached cheaper, a new entry is pushed and the old one is skipped when popped:
```swift
if closed[cur] || e.g > gScore[cur] + 1e-5 { continue }   // stale duplicate
```
Diagonal safety sits in the neighbour loop:
```swift
case .noCornerCutting: if !(a && b) { continue }
```
where `a` and `b` are the two orthogonal cells beside the diagonal move. The result carries `closed` and `open` so you can draw what the search did (`render.py` does).

## Pitfalls
- Manhattan with diagonals overestimates, so paths can be non optimal. Match the heuristic to the movement set.
- No tie break on open maps: thousands of equal-f cells all get expanded (2646 vs 102 above).
- Floating point equality on `f`: compare with a tolerance, or the tie break never triggers.
- Corner cutting: units with a radius clip walls. Use `noCornerCutting`, or inflate walls by the unit radius before searching.
- Goal inside a wall or an enclosed pocket: search the whole reachable area before failing. Check reachability cheaply (flood fill ids per region) first.
- Re-running A* every frame for every unit. Cache paths, repath on a timer or when the goal moves more than N cells, and spread work with [time slicing](../time-slicing-and-budgeting/).
- Terrain cost 0 meaning both "free" and "wall" in your data. Here 0 or less is blocked; use 1 for free ground.
- Heuristic scale mismatch: with a minimum terrain cost of 0.5, the heuristic must be multiplied by 0.5 or it is no longer admissible.

## How we test it
`main.swift` has 13 groups, prints `all checks PASS`:
- straight line cost, diagonal cost 9 * sqrt 2;
- octile and euclidean are optimal against Dijkstra on 60 random weighted maps; manhattan on 4 directions is optimal;
- enclosed goal, blocked goal, start equals goal;
- no returned path ever squeezes past a corner (random walled maps);
- the three diagonal rules behave as documented on a two-cell corner map;
- weighted terrain: the path walks a cheap road instead of mud;
- tie breaking cuts expansions at least 3x on open ground;
- octile expands no more than euclidean, and less than Dijkstra, over 30 maps;
- weight 3 stays within 3x of optimal and expands no more;
- deterministic.

Run:
```
swiftc -O AStar.swift main.swift -o /tmp/astar && /tmp/astar
/tmp/astar --stats
python3 render.py   # writes media/astar.png
```

## Try this
1. Switch the demo to `.manhattan` with `.noCornerCutting` and compare path cost to octile: how often is it worse?
2. Raise `weight` from 1 to 5 and plot (expanded cells, extra path cost). Pick the knee for your game.
3. Add a "danger" cost around enemies (cost 3 in radius 2) and watch units route around guards without any special code.
