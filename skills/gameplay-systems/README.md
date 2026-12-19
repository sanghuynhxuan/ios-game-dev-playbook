# Core gameplay systems

Six small, dependency-free Swift samples (`Foundation` only) covering foundational RPG, action, strategy and sim systems: status effects and buff stacking, stackable inventory with atomic two-handed equipment swaps, hyperbolic armor and EHP combat math, crafting recipes with tech-tree DAG checks, RLE input-replay recording with keyframe seeking, and multi-cell rotated grid building with BFS utility networks. Every folder has a README guide, original deterministic Swift code, a `main.swift` test suite printing `all checks PASS` (exiting 1 on failure), and `render.py` with committed visuals in `media/` where helpful.

Run any sample from its folder:
```sh
swiftc -O -swift-version 5 *.swift -o /tmp/skill && /tmp/skill
```

| Skill | One line | Run |
|---|---|---|
| [status-effects-and-buff-stacking](status-effects-and-buff-stacking/) | Buff/debuff stacking modes, ordered stat modifiers, dt-safe DoT ticks, immunity and cleanse | `swiftc -O -swift-version 5 *.swift -o /tmp/s && /tmp/s` |
| [inventory-and-equipment-slots](inventory-and-equipment-slots/) | Stackable grid, weight caps, atomic 2H equip rollback, stat-delta preview and split/merge | same |
| [damage-formula-and-mitigation](damage-formula-and-mitigation/) | Hyperbolic armor vs linear DR, flat/percent pen, elemental scaling, crit EV and shield overflow | same, plus `render.py` |
| [crafting-and-recipe-graph](crafting-and-recipe-graph/) | Multi-ingredient recipes, max-craftable solver, raw breakdown, tech-tree DAG and cycle check | same |
| [replay-and-command-recording](replay-and-command-recording/) | RLE input stream compression, periodic keyframe seeking and FNV-1a desync detection | same |
| [grid-building-and-placement](grid-building-and-placement/) | Rotated rectangular/L footprints, occupancy grid, adjacency bonuses and power-network BFS | same, plus `render.py` |

Benchmarks in the READMEs were measured with `swiftc -O` on an Apple Silicon laptop class machine. Tuning formulas marked GUESS should be validated with your own balance bots.
