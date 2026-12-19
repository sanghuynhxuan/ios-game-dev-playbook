# AI and spatial skills (Swift)

Thirteen small, dependency free Swift samples for game AI and spatial queries. Each folder has a README guide, the code, a `main.swift` with assertion checks (prints `all checks PASS`, exits 1 on failure), and where it helps a render script (Python 3, numpy and Pillow) with its committed picture in `media/`. All randomness is seeded or injected, so runs are repeatable. Benchmarks in the READMEs were measured on an Apple Silicon laptop class machine with `swiftc -O`.

Run any sample:
```
cd <skill>
swiftc -O *.swift -o /tmp/skill && /tmp/skill
```
(For `perception-and-line-of-sight` and friends the same command works: every folder is self contained.) Render scripts compile the sample themselves: `python3 render.py`.

| Skill | One line | Run |
|---|---|---|
| [spatial-hash-grid](spatial-hash-grid/) | Uniform grid broad phase rebuilt each frame by counting sort; benchmark vs naive O(n^2) | `swiftc -O spatial-hash-grid/*.swift -o /tmp/s && /tmp/s --bench` |
| [quadtree](quadtree/) | Point quadtree with insert, remove (merging), rect and circle queries | `swiftc -O quadtree/*.swift -o /tmp/s && /tmp/s` |
| [pathfinding-astar](pathfinding-astar/) | Grid A* with heuristics, tie breaking, diagonal rules, weighted terrain | `swiftc -O pathfinding-astar/*.swift -o /tmp/s && /tmp/s --stats` |
| [flow-field](flow-field/) | One Dijkstra from the goal gives every unit a direction in O(1) | `swiftc -O flow-field/*.swift -o /tmp/s && /tmp/s --bench` |
| [steering-behaviours](steering-behaviours/) | Seek, flee, arrive, wander, flocking and obstacle avoidance with a flock GIF | `swiftc -O steering-behaviours/*.swift -o /tmp/s && /tmp/s` |
| [behavior-tree](behavior-tree/) | Sequence, selector, decorators, running state and abort; a guard example | `swiftc -O behavior-tree/*.swift -o /tmp/s && /tmp/s --demo` |
| [utility-ai](utility-ai/) | Scored actions, response curves, hysteresis against flip-flopping | `swiftc -O utility-ai/*.swift -o /tmp/s && /tmp/s` |
| [perception-and-line-of-sight](perception-and-line-of-sight/) | Vision cone, grid DDA raycast, memory of the last seen position | `swiftc -O perception-and-line-of-sight/*.swift -o /tmp/s && /tmp/s` |
| [object-pooling](object-pooling/) | Free list pool with generation handles; honest benchmark | `swiftc -O object-pooling/*.swift -o /tmp/s && /tmp/s --bench` |
| [time-slicing-and-budgeting](time-slicing-and-budgeting/) | Spread work across frames under a time budget, fake clock tests | `swiftc -O time-slicing-and-budgeting/*.swift -o /tmp/s && /tmp/s` |
| [chunk-streaming](chunk-streaming/) | Load and unload world chunks with hysteresis and a priority queue | `swiftc -O chunk-streaming/*.swift -o /tmp/s && /tmp/s` |
| [wave-director](wave-director/) | Budget point wave generator with a pacing curve | `swiftc -O wave-director/*.swift -o /tmp/s && /tmp/s` |
| [formation-and-group-movement](formation-and-group-movement/) | Formation slots, optimal assignment, a leader that waits for stragglers | `swiftc -O formation-and-group-movement/*.swift -o /tmp/s && /tmp/s` |

Suggested reading order for a crowd game: spatial-hash-grid, flow-field, steering-behaviours, formation-and-group-movement, then time-slicing-and-budgeting to keep it all inside the frame.
