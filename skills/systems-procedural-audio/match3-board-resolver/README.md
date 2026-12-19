# match3-board-resolver

## What it is

The rules engine of a match-3 game, no UI: find runs of 3 or more, clear them, apply gravity, refill, repeat for cascades, build an initial board with no matches, detect deadlocks (no legal swap) and reshuffle.

## When to use / when not

Use as the model layer under any swap-and-match game, and as a test harness (bots playing 10000 moves). Keep it separate from animation: the resolver returns what happened, the view plays it.

Not for games with special pieces or obstacles as is (you extend `findMatches`), and not for real-time falling block games.

## How it works

| Step | Rule |
|---|---|
| Find | Scan each row and column for runs of equal colour of length 3 or more. Return the union of cells (a T or L shape counts once) |
| Clear | Set matched cells empty |
| Gravity | Per column, move tiles down keeping their order |
| Refill | Fill empty top cells with random colours from the seeded RNG |
| Cascade | Repeat until no matches. Score `cells * 10 * depth` (depth 1, 2, 3...) |
| Initial board | Fill cell by cell, reject a colour that would complete a run of 3 to the left or above, so no matches ever exist |
| Legal move | A swap of two neighbours after which `findMatches` is not empty |
| Deadlock | No legal move. Shuffle the existing tiles, resolve accidental matches, repeat until a move exists |

Measured on an 8 x 8 board with 6 colours: a fresh board has about 11 legal moves, and 63 of 300 first moves chained into 2 or more cascades. Starting guesses: 6 colours (5 is easier, 7 harder), cascade multiplier +1 per step.

## Code walk-through

```swift
func resolve(_ b: inout Board, _ rng: inout PCG32) -> ResolveResult {
    var r = ResolveResult()
    while true {
        let m = findMatches(b)
        if m.isEmpty { return r }
        r.cascades += 1; r.cleared += m.count; r.score += m.count * 10 * r.cascades
        for i in m { b.cells[i] = -1 }
        applyGravity(&b); refill(&b, &rng)
    }
}
func ensurePlayable(_ b: inout Board, _ rng: inout PCG32) -> Int {
    var shuffles = 0
    while legalMoves(b).isEmpty { shuffles += 1; /* shuffle cells */ if !findMatches(b).isEmpty { _ = resolve(&b, &rng) } }
    return shuffles
}
```

Because refill uses the seeded RNG, the whole game is a function of seed plus swap list, which gives replays and bot testing for free.

## Pitfalls

1. **Matching only the first run per scan.** Overlapping horizontal and vertical runs must be unioned before clearing, or L and T shapes leave orphans.
2. **Refill that creates a match on the new board before the player moves.** Cascades are fine, but the first board must be clean (we construct it that way).
3. **Gravity written as a swap loop.** Easy to leave gaps. Compact each column with a write pointer, as above.
4. **Reshuffle that loops forever.** A board with few distinct colours can have no solution. Bound the attempts and fall back to a fresh fill (the code does after 100 tries).
5. **Reshuffle ignoring accidental matches.** Shuffling can create matches, resolve them before handing control back.
6. **Letting the view own the rules.** Then bots and replays are impossible. Keep this layer pure.
7. **Hint and deadlock check cost.** `legalMoves` tries every swap (112 on 8 x 8), fine per move, do not call per frame.

## How we test it

13 checks: horizontal and vertical run detection (including a vertical run of 5), no false positives, 500 random initial boards with zero matches, gravity ordering, 300 resolved moves leave a full board with no matches, cascades occur, scoring, a hand built true deadlock detected, reshuffle produces a playable board, and a 30 move game reproduces from its seed.

```
swiftc -O Match3.swift main.swift -o /tmp/m3 && /tmp/m3
```

## Try this

1. Add 4-in-a-row creating a striped piece that clears a row. Write the test first: a board where swapping makes four in a line.
2. Write a greedy bot that picks the move with the highest immediate score and compare 100 games against the random bot.
3. Add a move limit and a target score, then find, by simulation, the score that a random bot reaches 50 percent of the time. Use it as level 1's target.
