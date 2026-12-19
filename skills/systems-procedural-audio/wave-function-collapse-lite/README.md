# wave-function-collapse-lite

## What it is

A small constraint solver in the spirit of wave function collapse: every cell of a grid starts with all tiles possible, you repeatedly pick the cell with the fewest options, fix a tile, and propagate the consequences to neighbours. Contradictions trigger backtracking. This "lite" version uses hand written adjacency rules (no learning from sample images).

![tilings](media/wfc-tilings.png)

## When to use / when not

Use for terrain from rules ("water touches sand, never grass"), tile based levels with hard adjacency constraints, decorative fill, puzzle boards, and pinned content (fixed start room, water border).

Not for global structure (one river, one path from A to B): WFC only enforces local rules. Combine with a path or room generator first, then use WFC to dress it. If rules are so loose that nothing is constrained, plain noise is simpler.

## How it works

State: one bitmask per cell, bit t set means tile t is still possible.

1. **Observe.** Choose the undecided cell with the smallest domain (ties random). Order its tiles by weighted random draw (weights are starting guesses: water 3, sand 2, grass 4, forest 3, rock 1).
2. **Fix** the first tile and **propagate**: for each changed cell, a neighbour keeps only tiles allowed next to at least one remaining tile of the changed cell. Repeat until nothing changes. An empty domain is a contradiction.
3. **Backtrack.** On contradiction, restore the copy of the grid from before the choice and try the next tile. Copies are cheap for small grids (value types in Swift). A step limit stops pathological cases.

Rules here: tiles 0 to 4 (water, sand, grass, forest, rock); two tiles may touch if their numbers differ by at most 1. Measured: 100 seeds on a 32 x 20 grid all solve with 0 backtracks, because this rule family is easy. A harder rule (3 colouring, neighbours must differ, with random pins) solved 31 of 40 and used backtracking.

| Knob | Start | Effect |
|---|---|---|
| Tile weights | 3,2,4,3,1 | Frequency of each tile. Raise grass for meadows |
| Adjacency matrix | step of 1 | Stricter means more search and more structure |
| Step limit | 20000 | Protects against slow cases, then return failure and reseed |
| Pinned cells | border water | Fix before solving, propagation spreads the effect |

## Code walk-through

```swift
mutating func propagate(from start: [Int]) -> Bool {
    var queue = start
    while let i = queue.popLast() {
        let allow = allowedNext(to: domains[i])         // union of tiles allowed next to any option of i
        for n in neighbours(i) {
            let nd = domains[n] & allow
            if nd == 0 { return false }                  // contradiction
            if nd != domains[n] { domains[n] = nd; queue.append(n) }
        }
    }
    return true
}
// recursion: try tile, copy state, undo by discarding the copy
for t in order { var trial = s; if trial.fix(best, t) && rec(&trial, &rng) { s = trial; return true } }
```

## Pitfalls

1. **Local rules, global noise.** The sample output is valid but speckled: adjacency alone does not say "make big lakes". Add weights by neighbourhood, or run a smoothing pass that cannot break rules.
2. **No backtracking.** Plain collapse hits contradictions on hard rules and silently outputs broken maps. Always validate.
3. **Bitmask width.** `UInt32` limits you to 32 tiles. Use `UInt64` or a bit set type for more.
4. **Unseeded tie breaks.** Any randomness, including ties, must use your seeded RNG or maps are not reproducible.
5. **Contradictory pins.** Fixing cells can make the problem unsolvable. `fix` returns false, check it and report to the designer.
6. **Quadratic scan.** Scanning all cells for the minimum each step is fine for 1000 cells, use a heap beyond about 10000.

## How we test it

10 checks: solved map obeys every pair rule, same seed same map, different seed differs, 100 seeds solve and validate, pinned border respected, a contradiction is detected, propagation prunes a neighbour to exactly forest or rock, all five tiles appear, and the harder 3 colouring problem solves with search.

```
swiftc -O Wfc.swift main.swift -o /tmp/wfc && /tmp/wfc
/tmp/wfc dump /tmp/wfcdata && python3 render.py /tmp/wfcdata media/wfc-tilings.png
```

## Try this

1. Add a rule that rock may only touch forest. Count backtracks over 100 seeds.
2. Add a cost: after solving, count single tile "speckles" (a tile with all four neighbours different). Reroll up to 5 times and keep the least speckled map.
3. Pin a river column of water from top to bottom and watch the shoreline form on both sides.
