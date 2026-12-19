# Turn-Based Tactics Grid

![Turn-based tactics grid with movement range, directional cover, AI tile heatmap, and firing line](media/tactics.png)

## What it is

A self-contained, deterministic grid tactics engine built in Swift. It handles weighted movement reach (plain = 1 MP, forest = 2 MP, walls blocked), integer Bresenham line-of-sight, directional half and full cover (-25% and -50% hit chance), flanking detection that bypasses cover from exposed angles, a utility-based AI tile scorer, and a full 2v2 skirmish simulator.

## When to use / when not

Use this pattern for tile-based tactical games where positioning, cover geometry, and deterministic combat rolls drive every turn (XCOM-style squad skirmishes, Fire Emblem maps, tactical roguelikes, and AI unit planners).

Do not use it when:
- units move freely in continuous 2D/3D space with smooth collision radii: use navmeshes and continuous raycasts instead;
- hundreds of squads act simultaneously on huge maps: per-tile all-pairs LOS evaluation scales with reachable tiles times enemy count and needs spatial clustering or influence maps;
- elevation, destructible multi-tile walls, or partial visibility fog-of-war dominate the rules: extend the cover ray to a multi-sample visibility check rather than pure 4-neighbor adjacency.

## How it works

1. **Weighted movement reach (Dial's bucketed BFS)**: Because terrain costs are small positive integers (`plain = 1`, `forest = 2`, `halfWall/fullWall = blocked`), tiles are pushed into `0...movePoints` buckets and popped in exact ascending cost order without a heap. Enemy tiles block passage; ally tiles can be crossed but not ended on.
2. **Bresenham line-of-sight**: Integer grid stepping traces every cell between attacker and target. Intermediate `fullWall` tiles block LOS; `halfWall` and `forest` tiles stay transparent so units can shoot over low cover.
3. **Directional cover and flanking**: For each cardinal neighbor `dir = (dx, dy)` around the defender, compute `dot = (attacker.x - defender.x) * dx + (attacker.y - defender.y) * dy`. A barrier only protects the defender when `dot > 0` (on the attacker's side) and the barrier is not the attacker's own tile. If the defender stands next to cover yet `directionalCover == .none` from the attacker's angle, the shot is marked `isFlanked = true` and suffers zero cover penalty.
4. **AI tile scorer**: Every valid destination tile `t` is scored as:
   `score(t) = coverScore(t) + offenseScore(t) - threatPenalty(t) + advanceScore(t)`
   where `offenseScore` multiplies expected hit damage by `damageWeight` and adds `lethalKillBonus * hitChance` when the shot can eliminate the target, while `threatPenalty` sums enemies' expected retaliation against `t` after applying `t`'s directional cover.

Tuning parameters and measured behavior (Apple Silicon laptop class, release build `-O`, 10x8 demo courtyard, 100 seeded 2v2 skirmishes):

| Parameter / Metric | Value | Kind | Notes |
|---|---|---|---|
| `plain` / `forest` move cost | `1` / `2` MP | GUESS | Starting terrain ratio; slows flanking through woods |
| `halfWall` / `fullWall` cover penalty | `-25%` / `-50%` hit | GUESS | Applied to `baseHitChance = 0.85` (clamped `[0.05, 0.98]`) |
| `coverFullBonus` / `coverHalfBonus` | `24.0` / `12.0` | GUESS | Defensive utility weight per covered tile |
| `damageWeight` / `lethalKillBonus` | `1.25` / `65.0` | GUESS | Makes finishing a low-HP target beat a non-lethal poke |
| `threatWeight` / `flankBonus` | `0.85` / `10.0` | GUESS | Penalizes exposed firing tiles and rewards flanking angles |
| 100-skirmish win split (Blue vs Red) | `54` vs `46` wins | MEASURED | Symmetric 2v2 teams; Blue moves first |
| Average skirmish duration | `5.86` turns | MEASURED | Across 100 seeded matches (`30.74 ms` total) |
| Combat accuracy & flanking | `51.2%` hit, `323 / 1826` flanked | MEASURED | Cover cuts raw 85% accuracy down to ~51% overall |
| Single AI turn evaluation (`evaluateTiles`) | `8.90 us` / call | MEASURED | 2000 iterations on 10x8 grid, Apple Silicon laptop class |

## Code walk-through

Files: `TacticsGrid.swift` (terrain, Dial BFS, Bresenham LOS, cover/flanking, AI scorer, skirmish loop), `main.swift` (13 assertions, `--stats`, `--dump`), `render.py` (renders `media/tactics.png` from `--dump`).

Directional cover and flanking sit in two compact functions in `TacticsGrid.swift`:

```swift
public func directionalCover(attackerPos: GridPos, defenderPos: GridPos) -> CoverLevel {
    let vx = attackerPos.x - defenderPos.x
    let vy = attackerPos.y - defenderPos.y
    if vx == 0 && vy == 0 { return .none }

    var best: CoverLevel = .none
    for (dx, dy) in Self.cardinalDirs {
        let dot = vx * dx + vy * dy
        guard dot > 0 else { continue }
        let barrier = GridPos(defenderPos.x + dx, defenderPos.y + dy)
        guard inBounds(barrier), barrier != attackerPos else { continue }
        let c = tile(at: barrier).coverProvided
        if c > best { best = c }
    }
    return best
}

public func previewAttack(attacker: TacticsUnit, from fromPos: GridPos, target defender: TacticsUnit) -> AttackPreview {
    let dist = fromPos.manhattan(to: defender.pos)
    let inRange = dist > 0 && dist <= attacker.attackRange
    let los = inRange && hasLineOfSight(from: fromPos, to: defender.pos)
    guard inRange && los else {
        return AttackPreview(inRange: inRange, hasLOS: los, cover: .none, isFlanked: false, hitChance: 0.0, expectedDamage: 0.0, isLethal: false)
    }
    let cover = directionalCover(attackerPos: fromPos, defenderPos: defender.pos)
    let defenderNormallyCovered = bestAdjacentCover(at: defender.pos) != .none
    let isFlanked = defenderNormallyCovered && (cover == .none)
    let clampedHit = min(0.98, max(0.05, attacker.baseHitChance - cover.hitPenalty))
    return AttackPreview(inRange: true, hasLOS: true, cover: cover, isFlanked: isFlanked,
                         hitChance: clampedHit, expectedDamage: clampedHit * Double(attacker.attackDamage),
                         isLethal: attacker.attackDamage >= defender.hp)
}
```

The dot-product guard (`vx * dx + vy * dy > 0`) means a barrier on the west edge of a defender shields against attackers anywhere in the west half-plane (including west diagonals), while an attacker moving east of the defender flips the sign to `<= 0` and triggers a clean flank.

## Pitfalls

- **Unweighted BFS on weighted terrain**: Using a plain FIFO queue when forest costs 2 MP and plains cost 1 MP marks cells reached via forest before cheaper plain detours arrive. Use bucketed Dijkstra (Dial's algorithm) or a min-heap so shortest-cost paths always settle first.
- **Asymmetric Bresenham LOS**: Integer Bresenham tie-breaking on exact 45-degree diagonals can visit a different intermediate corner depending on whether you trace `A -> B` or `B -> A`. Either check both directions (supercover) or accept deterministic attacker-to-defender tracing and document it clearly.
- **Self-blocking cover at point-blank range**: Without `barrier != attackerPos`, standing adjacent to an enemy on a tile type that carries metadata could misclassify the attacker's own square. Always guard against treating the shooter's tile as cover.
- **AI hugging enemy cover instead of flanking**: If `coverFullBonus` plus reduced `threatPenalty` outweighs `flankBonus`, an AI unit will rationally walk up to the opposite side of the enemy's own wall for mutual full cover rather than standing in the open to flank. Tune defensive and offensive weights together on representative maps.
- **Non-deterministic tie-breaking in tile scoring**: Iterating a Swift `Dictionary` (`reachable.keys`) directly yields randomized hash order across runs. Always sort reachable tiles and enemy IDs before scoring and tie-breaking.

## How we test it

Compile and run the 13 verification checks:

```sh
swiftc -O -swift-version 5 TacticsGrid.swift main.swift -o /tmp/t_tactics && /tmp/t_tactics && rm -f /tmp/t_tactics
```

Optional stats and visualization generation:

```sh
swiftc -O -swift-version 5 TacticsGrid.swift main.swift -o /tmp/t_tactics && /tmp/t_tactics --stats && rm -f /tmp/t_tactics
python3 -B render.py
```

The 13 assertions verify: weighted BFS movement costs (plain=1, forest=2, walls blocked), Bresenham LOS blocking for full vs half walls, directional half (-25%) and full (-50%) cover penalties, flanking cover negation from exposed sides, out-of-range rejection, AI preference for covered firing tiles over exposed tiles, AI lethal-kill priority over non-lethal pokes, AI flanking choice under equal exposure, terminal 2v2 skirmish resolution, exact seed determinism, multi-seed win balance across 20 runs, and sub-2 ms AI evaluation latency.

## Try this

1. Raise `AIWeights.coverFullBonus` from `24.0` to `60.0` and re-run `--stats`: observe how average turn count increases and flanked shots drop as units play defensively.
2. Add a `+0.15` critical hit bonus when `isFlanked == true` inside `previewAttack` and `runSkirmish`, then compare Blue vs Red win rates and total shots across 100 trials.
3. Change `hasLineOfSight` to test both `bresenhamLine(from: a, to: b)` and `bresenhamLine(from: b, to: a)` (requiring either or both clear) and check how diagonal pillar peeks change in `media/tactics.png`.
