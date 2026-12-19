# Sliding & Sokoban Puzzle Core

![Generated Sokoban board with static dead squares and optimal A* push trajectory](media/sokoban.png)

## What it is

A complete, deterministic Sokoban engine in Swift containing grid push rules, an exact undo stack, a reverse-reachability static dead-square detector (catching non-goal corners and goal-free wall segments automatically), optimal BFS and A* minimum-move solvers, and a reverse-pull level generator verified solvable by the forward solver.

## When to use / when not

Use this pattern for grid-pushing and block-sliding puzzle games where every generated or designer-authored room must be verified solvable, minimum-move par counts are needed for star ratings, or you want live dead-square hints for players.

Do not use it when:
- puzzles feature 10+ boxes on large 15x15+ boards: basic A* with Manhattan sum hits exponential state growth and needs Hungarian bipartite matching, macro-pushes (tunneling), and freeze-deadlock detection;
- continuous physics sliding (friction, angular rotation, velocity impulses) governs blocks: use a physics solver instead of discrete grid states;
- you only need single-sliding-tile puzzles (like 15-puzzle) without a separate player avatar: omit the player coordinate from the state key to cut state space dramatically.

## How it works

1. **Canonical state & legal push rules**: A state is `(player, sortedBoxes)`. Stepping in direction `dir` moves the player onto floor `next`; if a box occupies `next`, the cell `beyond = next + dir` must be empty floor (no wall, no second box). Every successful step records a `MoveRecord` onto an undo stack so `undo()` restores the exact prior board, move counter, and push counter.
2. **Exact static dead-square table (`computeStaticDeadSquares`)**: Instead of hand-coding separate corner and wall-edge heuristics, run a reverse-push flood fill starting from all goal cells. A box at `dest` could only be pushed there from `src = dest - dir` if both `src` and the player's push stance `src - dir` are floor cells. Any floor cell never reached by this flood can never deliver a box to any goal: this automatically detects every non-goal corner, every goal-free wall corridor, and every dead alcove.
3. **Optimal BFS and A* solvers**: Both search the state graph while immediately discarding pushes onto static dead squares. `solveAStar` uses the admissible heuristic `h(boxes) = sum over b in boxes of min_{g in goals} manhattan(b, g)` (every move shifts at most one box by 1 Manhattan unit, so `h` never overestimates total moves) with deterministic tie-breaking `(f, -g, seq)`.
4. **Reverse-pull level generator**: Starts from a valid solved state (all boxes sitting on goals) inside a walled room with seeded interior pillars, then applies valid reverse pulls (player at `P` with box at `P + dir` steps back to `P - dir` while pulling the box onto `P`) and reverse walks. Every candidate is verified unsolved and checked by `solveAStar` to guarantee solvability and minimum move difficulty.

Tuning parameters and measured behavior (Apple Silicon laptop class, release build `-O`, 20 seeded 8x7 2-box levels):

| Parameter / Metric | Value | Kind | Notes |
|---|---|---|---|
| Board size / interior pillars | `8x7`, `2..4` pillars | GUESS | Compact room size that yields tactical routing |
| Reverse-pull walk length | `40` steps (`75%` pull bias) | GUESS | Pull bias moves boxes away from goals quickly |
| Minimum optimal move filter | `10` moves (`12` for 3-box demo) | GUESS | Rejects trivial 2-push layouts |
| Static dead squares per board | `12.8` avg cells | MEASURED | Pruned out of search before state allocation |
| Optimal solution length | `13.30` moves / `5.35` pushes avg | MEASURED | Identical optimum found by both BFS and A* |
| States expanded: A* vs BFS | `163.6` vs `335.7` (`2.05x` fewer) | MEASURED | Same minimum move count across all 20 levels |
| 20-level generate + A* + BFS batch | `31.81 ms` total (`1.59 ms` / level) | MEASURED | Apple Silicon laptop class, Swift `-O` |

## Code walk-through

Files: `Sokoban.swift` (board, ASCII parser, undo stack, dead-square flood, BFS & A* solvers, reverse-pull generator), `main.swift` (12 checks, `--stats`, `--dump`), `render.py` (generates `media/sokoban.png`).

The static dead-square table is computed in 25 lines using reverse-push reachability from goals:

```swift
public func computeStaticDeadSquares() -> Set<Cell> {
    var alive: Set<Cell> = goals
    var queue: [Cell] = Array(goals).sorted()
    var head = 0

    while head < queue.count {
        let dest = queue[head]
        head += 1
        for dir in Direction.allCases {
            let src = dest.moved(dir.opposite)
            let playerStand = src.moved(dir.opposite)
            guard isFloor(src), isFloor(playerStand) else { continue }
            if !alive.contains(src) {
                alive.insert(src)
                queue.append(src)
            }
        }
    }

    var dead: Set<Cell> = []
    for y in 0..<height {
        for x in 0..<width {
            let c = Cell(x, y)
            if isFloor(c) && !alive.contains(c) {
                dead.insert(c)
            }
        }
    }
    return dead
}
```

Because `playerStand = src.moved(dir.opposite)` checks whether a player could actually stand behind the box to push it out of `src`, any corner (where two perpendicular sides are walls) and any continuous wall segment with no goals fails the check and drops straight into `dead`.

## Pitfalls

- **Unsorted box arrays in `SolverState` hashing**: If two boxes swap positions `[A, B]` vs `[B, A]`, treating them as distinct states multiplies the search space by `N!` (6x slower for 3 boxes, 24x for 4 boxes). Always keep `boxes` canonically sorted before hashing.
- **Forgetting to separate walk moves from push moves in reverse generation**: A reverse generator that only pulls boxes and never lets the player step freely around boxes produces corridors that look unnatural and often gets stuck against walls. Mixing ~75% pulls with ~25% walks yields natural repositioning puzzles.
- **Checking only 90-degree corners for deadlocks**: A box pushed flush against a solid north wall with no goals along that row is just as permanently stuck as a corner box, yet naive corner-only checks waste thousands of solver expansions exploring that dead wall.
- **Confusing push-optimal with move-optimal**: Minimizing pushes is a different search metric (0-1 BFS or weighted push costs) from minimizing total player steps. Match the heuristic and state cost to the metric your par counter displays.
- **Mutating the board without verifying replay**: A generator bug (such as pulling a box onto a wall or off-grid) can silently produce invalid levels. Always run the forward solver and replay its move list on the generated board in tests.

## How we test it

Compile and run the 12 verification checks:

```sh
swiftc -O -swift-version 5 Sokoban.swift main.swift -o /tmp/t_sokoban && /tmp/t_sokoban && rm -f /tmp/t_sokoban
```

Optional stats and visualization generation:

```sh
swiftc -O -swift-version 5 Sokoban.swift main.swift -o /tmp/t_sokoban && /tmp/t_sokoban --stats && rm -f /tmp/t_sokoban
python3 -B render.py
```

The 12 assertions verify: single valid box push onto a goal, rejection of double-box pushes, rejection of wall pushes and wall walks, exact undo restoration down to an empty stack, corner dead-square detection (flagging non-goal corners and sparing goal corners), wall-segment dead-square detection, optimality parity between BFS and A* (with A* expanding fewer states), `nil` detection on an unsolvable corner-trapped board, generation of 5 distinct unsolved solvable boards, 100% legal replay of solver moves, seed determinism, and fast 3-box generate-and-solve latency.

## Try this

1. Remove the `!deadSquares.contains(beyond)` guard in `solveBFS` and re-run `--stats`: measure how much `avgBFSExp` explodes when dead squares are explored.
2. Add a 2x2 freeze-deadlock check (four adjacent cells forming a 2x2 square composed exclusively of walls and boxes where at least one box is off a goal) inside `solveAStar` and test on 4-box rooms.
3. Switch `solveAStar` edge weights to `(push ? 1000 : 1)` so it finds the minimum-push solution first and breaks ties by fewest player walks, then compare the resulting `pushes` and `moves` counts.
