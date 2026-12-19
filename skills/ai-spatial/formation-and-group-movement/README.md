# Formation and group movement

## What it is
A formation is a set of slots (offsets from a leader, rotated by the leader's heading). Soldiers are assigned to slots with an optimal assignment (Hungarian algorithm) so nobody crosses paths, then walk to their slot with arrive steering while the leader follows a path. The leader slows down when the slowest soldier lags, so the group stays together.

![wedge marching around two corners](media/formation.png)

15 soldiers start scattered, form a wedge, march east, turn north and then west. Snapshots are 1.5 s apart (older ones darker); the grey line is the leader's path.

## When to use / when not
Use it for RTS squads, escorts, parties following the player, marching armies, any "group moves as a unit" need.

Do not use it for loose crowds (use [flow fields](../flow-field/) and [steering](../steering-behaviours/)), or for hundreds of formations of thousands of units each (replace the optimal assignment by sorting along one axis).

## How it works
1. Slots: `slotOffsets(shape, count, spacing)` gives offsets in the local frame (+x forward, +y left), centred on the leader: line, column, wedge (1, 2, 3, ... per row), circle (radius `spacing * n / 2 pi`, at least `spacing`), block with N columns.
2. World slot = `leader + rotate(offset, heading)`.
3. Assignment: the Hungarian algorithm minimises the sum of walking distances in O(n^3). Greedy "nearest free slot" is cheaper but gives longer total walks (the test finds optimal strictly better in more than half of 200 random cases) and can make paths cross.
4. Move: each soldier steers toward its slot with arrive (speed scales down within 3 units), smoothing velocity with `vel += (desired - vel) * 8 dt`.
5. Leader: turns at most `turnRate` rad/s (2, a starting guess) so the whole formation does not whip around, and moves at `leaderSpeed * slow` where `slow = max(0.1, 1 - lag / (4 * spacing))`, `lag` being the largest distance from any soldier to its slot.
6. Reassign every 30 ticks and whenever someone dies, so slots stay optimal as the shape moves and rotates.

Cost: Hungarian for n = 15 is trivial (about 3,000 operations); for n = 200 it is about 8 million, so run it on a timer or with [time slicing](../time-slicing-and-budgeting/), not every frame.

Tuning (starting guesses):

| Parameter | Start | Notes |
|---|---|---|
| spacing | 2x the unit radius plus a gap | wedge uses 0.9 spacing between rows |
| turnRate | 2 rad/s | lower for heavy units |
| soldier speed vs leader speed | 8 vs 6 | soldiers must be faster than the leader to catch up |
| lag penalty | leader slows to 10% at 4 spacings of lag | |
| reassign interval | 30 ticks | reassign more often when formations rotate quickly |

## Code walk-through
Files: `Formation.swift`, `main.swift` (tests, `--dump`).

The Hungarian algorithm is the classic potential-based version (`u`, `v` potentials, `way` back pointers), compact but fiddly: see `assignOptimal`. Costs are plain distances, which is also what guarantees no crossing paths: uncrossing two paths always shortens the total (triangle inequality).

The leader's speed depends on the group's state:
```swift
let lag = maxLag()
let slow = max(0.1, 1 - lag / (spacing * 4))
leaderPos += norm(to) * min(dist, leaderSpeed * slow * dt)
```
Heading is a turn-rate limited chase of the direction to the target:
```swift
heading += max(-turnRate * dt, min(turnRate * dt, diff))
```
A casualty calls `reassign()`, which builds slots for the remaining count so the survivors close the gap.

## Pitfalls
- Greedy assignment: soldiers cross each other and the formation looks scrambled while reforming.
- Reassigning every frame makes soldiers dither between slots. Reassign on a timer or when the cost improvement is large.
- Leader faster than the troops: the group stretches out forever. Slow the leader by the lag.
- Instant heading changes spin the whole formation and make the outer soldiers run huge arcs. Limit turn rate.
- Slots inside walls: validate slots against the map and drop or shift them, or use the formation only in open areas.
- Circle radius fixed regardless of count makes overlaps with large n. Derive it from the count.
- Perfectly rigid formations look robotic. Add a small random offset per soldier, or let soldiers use separation steering inside the slot.
- Mixing unit sizes with one spacing: use the largest radius, or per-row spacing.

## How we test it
10 groups, prints `all checks PASS`:
- every shape: correct count and minimum slot spacing for n = 1, 2, 5, 11; line centred and perpendicular; wedge tip in front;
- Hungarian equals brute force over all permutations on 60 cases (n up to 7);
- optimal never worse than greedy over 200 cases, always a valid permutation;
- no two assigned paths cross over 100 random cases;
- rotation maps slot offsets as expected;
- a wedge marches two legs: leader reaches the end, every soldier settles within 0.5 of its slot, nobody overlaps;
- heading never turns faster than `turnRate`; the leader moves less than 60% as far when soldiers lag 40 units behind;
- after a casualty the survivors hold slots 0 to 10 and close the gap; deterministic runs.

Run:
```
swiftc -O Formation.swift main.swift -o /tmp/form && /tmp/form
python3 render.py      # writes media/formation.png
```

## Try this
1. Replace `assignOptimal` with `assignGreedy` in `reassign()` and compare the picture and the number of crossings.
2. Remove the lag-based slowdown and watch how far the group stretches on the long straight.
3. Add a second formation (archers behind) that follows the first one's leader with a fixed offset.
