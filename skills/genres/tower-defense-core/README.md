# Tower defense core

![Tower defense core: dynamic BFS mazing around placed towers, range circles, and 8-wave HP vs tower DPS](media/tower-defense.png)

## What it is

A headless, grid-based tower defense simulation implementing 4-directional BFS pathfinding with anti-blocking placement validation, dynamic live rerouting of active enemies, four classic targeting policies (`.first`, `.last`, `.strongest`, `.closest`), homing projectile ticks, a super-linear upgrade efficiency curve, escalating wave progression with kill and clear bounties, and a greedy-placement bot that defends an 8-wave scenario automatically.

## When to use / when not

Use this core for open-field mazing tower defenses, lane-based defenders, or automated wave-balance harnesses where towers alter enemy paths and targeting policy choices decide whether fast runners or high-HP bosses leak.

Do not use plain 4-connected BFS when you need smooth multi-agent crowd avoidance with hundreds of colliding units (use a single exit-rooted Dijkstra flow field instead so all units share one O(cells) distance grid) or when your game uses fixed authored spline tracks where towers cannot block movement.

## How it works

1. **Anti-blocking BFS placement validation.** Before accepting a tower at cell `pos`, `canPlaceTower(at:)` checks bounds, spawn/exit exclusion, occupancy by walls/towers/active enemies, and runs `findPath(from: spawn, to: exit, extraBlocked: pos)`. It also checks that every active enemy on the field still has a valid route to `exit`. If any route seals shut, placement is rejected and gold is untouched. When accepted, `currentPath` and every active enemy's remaining path update immediately.
2. **Four targeting policies (`selectTarget(for:)`).** Every tower filters active enemies inside Euclidean `range` and picks:
   - `.first`: smallest `remainingPathDistance` to exit (stops leaks).
   - `.last`: largest `remainingPathDistance` (useful for debuff/slow towers).
   - `.strongest`: highest current `hp` (focuses bosses and brutes).
   - `.closest`: smallest Euclidean distance to the tower.
3. **Upgrade curve (DPS per invested gold).** Upgrading an existing tower beats spamming level-1 towers once prime high-coverage choke points are filled:
   - Level 1 (`50 g` total): `18 dmg x 1.20/s = 21.6 DPS`, range `2.6` (`0.432 DPS/gold`).
   - Level 2 (`95 g` total): `34 dmg x 1.45/s = 49.3 DPS`, range `3.0` (`0.519 DPS/gold`).
   - Level 3 (`165 g` total): `58 dmg x 1.70/s = 98.6 DPS`, range `3.4` (`0.598 DPS/gold`).
4. **Greedy placement and upgrade bot.** Before each wave, `GreedyDefenseBot` scores every legal cell by `(baseDPS / cost) * pathTilesInRange + mazeLengthGain * 1.6` against every available upgrade's `(deltaDPS / upgradeCost) * pathTilesInRange`, naturally building an initial maze wall and then upgrading high-coverage choke towers to Level 3.

### Parameters and measured 8-wave showcase results

| Parameter / Metric | Value | Kind | Notes |
|---|---|---|---|
| Grid / starting gold / lives | `14 x 9` / `120 g` / `20` lives | GUESS | Staggered 2-baffle showcase arena |
| Tower L1 / L2 / L3 DPS | `21.6` / `49.3` / `98.6` DPS | GUESS | Rising DPS-per-gold (`0.432 -> 0.598`) |
| Wave 1 to Wave 8 total HP | `336` to `7,942` HP | GUESS | `enemyHp = 42 * 1.36^(w-1)`, `n = 6 + 2w` |
| Greedy bot BFS path mazing | `14 -> 20` cells (+43% length) | MEASURED | Towers bend route around center baffles |
| Greedy bot 8-wave outcome | `18 / 20` lives, `12` towers, `1183.2` DPS | MEASURED | Apple Silicon laptop class, deterministic `1/30 s` tick |
| Zero-tower baseline (6 waves) | `0 / 20` lives remaining | MEASURED | Confirms waves require active defense |

## Code walk-through

The placement guard and dynamic enemy rerouter in `TowerDefenseCore.swift` guarantee a player can never seal the maze or trap live enemies mid-wave:

```swift
public func canPlaceTower(at pos: GridPos) -> Bool {
    guard isInside(pos), pos != spawn, pos != exit else { return false }
    guard !isBlocked(pos) else { return false }
    for e in enemies where e.alive {
        if Int(floor(e.x)) == pos.x && Int(floor(e.y)) == pos.y {
            return false
        }
    }
    guard findPath(from: spawn, to: exit, extraBlocked: pos) != nil else {
        return false
    }
    for e in enemies where e.alive {
        let eCell = GridPos(
            max(0, min(width - 1, Int(floor(e.x)))),
            max(0, min(height - 1, Int(floor(e.y))))
        )
        if findPath(from: eCell, to: exit, extraBlocked: pos) == nil {
            return false
        }
    }
    return true
}
```

- Checking both `spawn -> exit` and `enemyCell -> exit` closes the classic "juggling exploit" where a player builds a wall behind an enemy and traps it in a closed pocket while keeping spawn open.
- Rejecting placement on cells currently occupied by an active enemy prevents units from getting embedded inside tower geometry.
- `placeTower` runs BFS once on commit and updates `currentPath` plus each enemy's waypoint array immediately.

## Pitfalls

1. **Validating `spawn -> exit` without checking live enemies.** Even if spawn still reaches exit, placing a tower can seal a side pocket containing an already-spawned enemy, stranding it forever and preventing the wave from ever completing. Validate every active enemy's route too.
2. **Defining `.first` by Euclidean distance to exit instead of path distance.** On a winding maze, an enemy near the exit wall with 12 path tiles left to walk around a baffle can be closer in straight-line distance than an enemy 3 tiles away along the corridor. Always compare `remainingPathDistance`.
3. **Flat or decreasing DPS-per-gold upgrade curves.** If Level 2 costs twice as much for less than twice the DPS (without a range or utility bonus), players discover it is always optimal to spam Level 1 towers and ignore the upgrade button. Ensure upgrade efficiency rises with level.
4. **Orphaned projectiles dealing phantom kills or gold.** If two towers fire at the same low-HP enemy, both projectiles can arrive while `enemy.hp <= 0`. Guard kill bounties with `if enemies[eIdx].hp <= 0.0 && enemies[eIdx].alive` so each enemy awards gold exactly once.
5. **Non-deterministic tie-breaking in targeting.** When two enemies have equal HP under `.strongest` or equal distance under `.closest`, break ties explicitly by `remainingPathDistance` or `enemy.id` so replays never diverge.

## How we test it

Compile and run the 12 verification checks:

```
swiftc -O -swift-version 5 TowerDefenseCore.swift main.swift -o /tmp/t_td && /tmp/t_td && rm -f /tmp/t_td
python3 -B render.py
```

`main.swift` verifies: placing a tower on the path dynamically lengthens and reroutes BFS; placing a tower that seals the only corridor is rejected without spending gold; all four targeting policies (`.first`, `.last`, `.strongest`, `.closest`) select the exact expected enemy; upgrading Level `1 -> 2 -> 3` deducts exact gold, raises DPS and DPS-per-gold efficiency, and rejects Level 4; leaked enemies subtract lives; clean wave completion awards exact kill + clear bounties; the greedy bot clears both 6-wave and 8-wave scenarios (`18/20` lives left) while a zero-tower baseline leaks all lives; and identical 8-wave runs are bit-for-bit deterministic.

## Try this

1. Switch all bot towers in `GreedyDefenseBot` from `.first`/`.strongest` to `.last` and re-run `main.swift` to measure how many extra lives leak by wave 8 when towers stop focusing runners near the exit.
2. Add a splash-damage tower archetype with slower fire rate (`0.7 / s`) and `1.2`-tile blast radius, and add a check verifying splash hits multiple clustered enemies in one impact.
3. Replace the per-enemy BFS reroute in `placeTower` with a single exit-rooted BFS distance map (`distToExit[y * width + x]`) and verify that every cell's downhill neighbor matches the shortest path length.
