# cellular-automata-caves

## What it is

Organic cave maps from a cellular automaton: fill the grid with random rock, repeatedly replace each cell by the majority of its 3 x 3 neighbourhood, then keep only the largest connected floor region so the level is always walkable.

![stages](media/cave-stages.png)

## When to use / when not

Use for caves, mines, swamps, asteroid fields, forest clearings, any level where a hand-drawn blobby look is wanted and where "one big connected space" is enough.

Not for rooms and corridors with intentional structure (use `dungeon-generation-bsp`), not for levels that need a designed critical path, keys, or pacing. Combine: carve a cave, then place start, exit and keys by path distance.

## How it works

1. **Noise.** Each interior cell is rock with probability `initialWall` (47 percent here). The outer border is always rock.
2. **Smooth.** For every cell count the rock cells in its 3 x 3 block (the cell itself included). If the count is at least 5 the new cell is rock, else floor. Read from the old grid and write to a new one, never in place, or the result depends on scan order.
3. **Repeat** 4 to 6 times. Each pass removes noise: wall edge count falls 2440, 1178, 820, 678, 618, 588 over five passes (seed 4).
4. **Keep the largest region.** Label 4-connected floor regions with a flood fill, keep the biggest, turn the rest into rock. 44 of 50 raw caves had islands, so this step is not optional.
5. **Reject** caves whose largest region is under 25 percent of the map and retry with another seed (10 of 200 seeds needed it here).

Tuning table (starting guesses for a 64 x 40 map):

| Parameter | Start | Effect |
|---|---|---|
| `initialWall` | 0.47 | Higher gives smaller, more separate caves, lower gives open halls (try 0.40 and 0.52) |
| `passes` | 5 | 2 to 3 is jagged, 6 plus is smooth and round |
| `birth` threshold | 5 | 4 makes open space, 6 makes tight tunnels |
| `minFloorShare` | 0.25 | Reject threshold for the retry loop |

## Code walk-through

```swift
func smooth(_ g: Grid, birth: Int) -> Grid {
    var out = g
    for y in 0..<g.h { for x in 0..<g.w { out[x, y] = rockCount(g, x, y) >= birth } }
    return out
}
func keepLargest(_ g: Grid) -> Grid {
    let r = regions(g)                                   // flood fill labeling
    guard let best = r.sizes.enumerated().max(by: { $0.element < $1.element })?.offset else { return g }
    var out = Grid(w: g.w, h: g.h, fill: true)
    for i in 0..<g.wall.count where r.ids[i] == best { out.wall[i] = false }
    return out
}
```

Reads outside the grid return rock (`subscript` getter), so edge cells need no special case and the border stays solid.

## Pitfalls

1. **Updating in place.** Writing results back into the grid you are reading makes the cave lean toward the scan direction. Double buffer.
2. **Skipping the largest-region step.** The player can spawn in an island you cannot leave.
3. **Reject loop without a bound on parameters.** A very high `initialWall` never reaches the minimum and loops forever. Cap retries (we derive the next seed by adding 1000) or validate your parameters.
4. **Diagonal connectivity.** We fill 4-connected. If your movement allows diagonals through corners, caves can look connected that are not walkable with your collision. Match the fill to the movement rule.
5. **Saving the grid instead of the seed.** The generator is deterministic, so save `(params, usedSeed)`, not 2560 booleans. Remember the seed actually used after retries.
6. **Looks too round.** Majority rules smooth everything. Add a pass of random thin tunnels or large rooms stamped before smoothing for variety.

## How we test it

10 checks: edge roughness drops with smoothing and never rises between passes, after `keepLargest` there is exactly one region, the kept region is the biggest one, raw caves do have islands (44 of 50), outer border is rock, floor share between 25 and 70 percent, same seed same cave, 200 seeds always give one region of enough size, and a lower initial density also passes.

```
swiftc -O Cave.swift main.swift -o /tmp/cave && /tmp/cave
/tmp/cave dump /tmp/cavedata && python3 render.py /tmp/cavedata media/cave-stages.png
```

## Try this

1. Change `birth` to 4 and 6. Predict the floor share first, then measure with the test harness.
2. Run 200 seeds and print the histogram of floor share. What `minFloorShare` rejects the worst 5 percent?
3. After carving, widen every 1 cell tunnel: find floor cells with rock on both opposite sides and open one neighbour. Assert connectivity is unchanged.
