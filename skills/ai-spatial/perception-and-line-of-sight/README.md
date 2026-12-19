# Perception and line of sight

## What it is
Perception answers "can this enemy see (or remember) the player right now?". It combines a vision cone (angle plus range), a grid raycast that checks walls in between (DDA, the Amanatides and Woo traversal), and a memory of the last seen position, so the AI acts on what it knew, not on the player's true position.

![visibility map and memory](media/visibility.png)

The red guard looks right with a 90 degree cone. Lit cells are visible. The target walks (green = seen), slips behind the wall, and the guard keeps searching at the boxed last seen spot (orange) until the 5 s memory expires (blue).

## When to use / when not
Use it for stealth games, enemies that should not see through walls, fog of war reveals, turret and camera sight.

Do not use it for open worlds with no walls (a cone and distance test is enough) or for 3D levels with complex geometry (use physics raycasts; keep the same cone and memory logic).

## How it works
1. Cone test: distance <= range and the angle between facing and target within `fov / 2` (angle difference wrapped to -pi..pi).
2. Raycast: walk the grid cells along the segment from eye to target. At each step take the smaller of `tMaxX` and `tMaxY` and advance that axis. Stop at the first wall cell. Cost is O(cells crossed), about |dx| + |dy| cells.
3. `canSee = cone && lineOfSight`.
4. Memory: when seen, store position and reset a timer. When unseen, state is `searching` (target = remembered position, not the real one) until `memorySeconds`, then `unaware`.

Corner rule: when a ray goes exactly through a grid corner, it steps in x first, then y. It never "squeezes" diagonally without touching one of the two side cells. The start cell never blocks (an agent standing in a doorway can look out). Outside the grid counts as wall.

Tuning (starting guesses):

| Parameter | Start | Notes |
|---|---|---|
| fov | 90 to 110 degrees | humans have about 200 but games use narrow cones for readability |
| range | 8 to 20 cells | make it visible to the player as a ring or cone |
| memory | 5 s | longer feels persistent, shorter feels dumb |
| check rate | 5 to 10 Hz | stagger across agents with [time slicing](../time-slicing-and-budgeting/) |
| eye height | use the top of the unit, not feet, in 3D | |

Cost note: one raycast is tens of cell reads; 100 guards at 10 Hz is about 1,000 raycasts per second, which is negligible.

## Code walk-through
Files: `Perception.swift` (raycast, cone, memory, visible cell map), `main.swift` (tests, `--dump`).

The DDA core:
```swift
if tMaxX <= tMaxY { x += stepX; tMaxX += tDeltaX } else { y += stepY; tMaxY += tDeltaY }
cells.append((x, y))
if g.isWall(x, y) { return (true, cells) }
```
`tMaxX` is the ray parameter at which it crosses the next vertical grid line, `tDeltaX` the parameter step between crossings. Using `<=` is the x first tie rule.

The cone test wraps the angle difference so facing `pi` works:
```swift
while diff > .pi { diff -= 2 * .pi }
while diff < -.pi { diff += 2 * .pi }
```
`Perception.update(dt:sees:targetPos:)` keeps `lastSeen`, `sinceSeen` and the `state`. Feed `lastSeen` to your behavior tree as the search target.

## Pitfalls
- Aiming at the cell centre of the target only: a target peeking around a corner is invisible. Cast to a few points (centre plus two shoulders) for fairness.
- Forgetting the wrap of angles: guards facing west see nothing.
- Letting the AI read the player's true position while "searching" (a classic cheat). Use `lastSeen`.
- Treating the start cell as blocking: units standing in doorways go blind.
- Casting every frame for every unit: use 5 to 10 Hz and stagger.
- Ray leaves the array bounds: crash. We treat outside as wall.
- Floating point: very long rays accumulate error; keep coordinates near the origin or cap range.
- Different rules for the player's "am I visible" HUD and the AI's check make stealth feel unfair. Share one function.

## How we test it
10 groups, prints `all checks PASS`:
- the cells visited by horizontal and exact diagonal rays match a hand-written list (including the x then y corner rule);
- blocked rays end at the wall cell; same-cell and start-in-wall cases;
- 500 random segments: every cell touched by dense sampling (2000 points per segment) is in the DDA list;
- cone inside, outside angle, outside range, wrap-around at pi;
- walls block sight, off-line targets stay visible;
- memory: seeing, searching at the OLD position after 4 s, forgets after 5 s, sees again;
- visibility map: cells behind a wall hidden, beyond it visible, narrow cone sees fewer cells;
- outside the grid is wall; 1000 seeded rays are repeatable.

Run:
```
swiftc -O Perception.swift main.swift -o /tmp/perc && /tmp/perc
python3 render.py      # writes media/visibility.png
```

## Try this
1. Add two shoulder sample points to `canSee` and see how often the target is spotted peeking around the wall.
2. Make `memorySeconds` 1, 5 and 15 and watch how the guard's behaviour feels with the [behavior tree](../behavior-tree/) example.
3. Add a hearing radius (noise events) that sets `lastSeen` without needing line of sight.
