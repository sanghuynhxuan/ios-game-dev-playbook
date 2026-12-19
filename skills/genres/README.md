# Genre logic cores

Eleven small, playable, headless Swift logic cores covering platformers, endless runners, roguelikes, tower defense, idle games, rhythm games, turn-based tactics, Sokoban puzzles, bullet-hell shooters, racing AI and merge boards. Every folder has a README guide, original deterministic Swift code (`Foundation` and `simd` only), a `main.swift` test and bot suite printing `all checks PASS` (exiting 1 on failure), and `render.py` with committed visuals in `media/` where helpful.

Run any sample from its folder:
```sh
swiftc -O -swift-version 5 *.swift -o /tmp/skill && /tmp/skill
```

| Skill | One line | Run |
|---|---|---|
| [platformer-level-rules](platformer-level-rules/) | Tilemap, one-way ledges, spikes, checkpoints, coins, goal flag and autonomous clear bot | `swiftc -O -swift-version 5 *.swift -o /tmp/s && /tmp/s` |
| [endless-runner-spawner](endless-runner-spawner/) | 3-lane chunk pool, speed ramp, reachability invariant validator and lookahead bot | same, plus `render.py` |
| [roguelike-run-loop](roguelike-run-loop/) | Branching floor map, composable relic hooks, synergy DPS checks and 100-seed bot runs | same |
| [tower-defense-core](tower-defense-core/) | BFS anti-blocking placement, 4 targeting policies, upgrade math and greedy defense bot | same, plus `render.py` |
| [idle-game-offline-progress](idle-game-offline-progress/) | `BigNum` (>1e308), O(1) closed-form buyMax, diminishing offline cap and clock-tamper guard | same |
| [rhythm-timing-judgement](rhythm-timing-judgement/) | Tap/hold timing windows, trimmed-mean latency calibration, combo accuracy and grade | same, plus `render.py` |
| [turn-based-tactics-grid](turn-based-tactics-grid/) | Terrain BFS movement, grid LOS, directional cover, flanking and tactical AI tile scoring | same, plus `render.py` |
| [puzzle-sliding-and-sokoban](puzzle-sliding-and-sokoban/) | Sokoban rules, static corner dead-squares, optimal A* solver and reverse-pull generator | same, plus `render.py` |
| [shooter-projectile-patterns](shooter-projectile-patterns/) | Zero-alloc bullet pool, 5 bullet-hell emitters and player dodge-corridor density check | same, plus `render.py` |
| [racing-ai-rubber-band](racing-ai-rubber-band/) | Bounded pace rails, neutral deadband and final-lap fairness taper across multi-lap sims | same, plus `render.py` |
| [merge-game-core](merge-game-core/) | Grid tier merging, chain combos, energy spawner, customer orders, deadlock check and bot | same |

All bot simulations are seeded and deterministic; tuning parameters marked GUESS should be rebalanced against your own level geometry and economy.
