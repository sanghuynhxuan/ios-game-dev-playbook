# Roguelike run loop

## What it is

A seeded, deterministic roguelike run state machine combining a branching directed floor map (`start -> combat / elite / shop / rest / treasure -> boss`), player stat progression (`hp`, `maxHp`, `attack`, `armor`, `gold`), a composable relic event-hook pipeline (`onTurnStart`, `onAttack`, `onKill`, `onRoomClear`) with genuine multiplicative synergies, deterministic turn-based combat resolution, terminal victory/defeat states with clean run resets, and a 100-seed Monte Carlo playtest bot comparing synergy builds against bare runs.

## When to use / when not

Use this architecture for deckbuilders, auto-battler roguelikes, dungeon crawlers, or headless balance simulators where you need to verify relic synergies, gold economies, and win-rate curves across hundreds of seeds without rendering a single frame.

Do not use this turn-based room resolver directly for real-time action roguelikes (bullet-hell or twin-stick shooters) where hit timing, positioning, and frame-rate physics drive combat outcomes. Even in action roguelikes, however, the same floor-map DAG and relic event-hook registry work unchanged for meta-run progression.

## How it works

1. **Branching floor DAG (`FloorMap`).** Floors `0` through `6` connect forward from a single `.start` node through 2 to 3 rooms per intermediate floor to a single `.boss` node. Every node gets at least one outgoing edge and every next-floor node gets at least one incoming edge, guaranteeing zero orphan nodes and a valid path from start to boss on every seed.
2. **Composable relic hook pipeline (`RelicHookEngine`).** Relics are stored in acquisition order (`player.relics: [RelicKind]`) and invoked at four explicit lifecycle points:
   - `onTurnStart`: applies turn shields (`ironPlate` +3) and pre-attack status (`cinderAura` +1 burn), then resolves burn DoT (`2 * burnStacks`, decaying 1 stack per turn).
   - `onAttack`: transforms `baseDamage` sequentially (`emberBlade` adds +1 damage and +2 burn stacks; `kindlingLens` doubles damage and adds `2 * burnStacks` if the target is burning).
   - `onKill`: heals `+8 HP` via `bloodVial`.
   - `onRoomClear`: awards permanent scaling (`ironPlate` +2 maxHP, `merchantCoin` +15 gold).
3. **Genuine synergy vs additive stacking.** Against a `220 HP` target dummy, `emberBlade` alone raises DPS from `10.0` to `21.8` (`+11.8`), while `kindlingLens` alone adds `0.0` DPS (`10.0`) because it has no burn trigger. Equipped together, `emberBlade` ignites the target and `kindlingLens` converts every subsequent strike into a 2x crit plus burn detonation, lifting DPS to `37.7` (73% above the `21.8` additive expectation).
4. **Run state machine and economy.** `.shop` rooms validate affordability before deducting gold and lock purchased offers against double-buying. `.rest` rooms heal `max(22, 35% of maxHp)`, clamped strictly to `maxHp`. Player death transitions `status` to `.defeat` and locks room entry until `resetRun()`; killing the floor-6 `.boss` transitions to `.victory`.

### Parameters and measured 100-seed results

| Parameter / Metric | Value | Kind | Notes |
|---|---|---|---|
| Base player stats (`hp` / `attack` / `armor` / `gold`) | `70` / `10` / `2` / `55` | GUESS | Starting kit before floor 1 |
| Boss stats (`hp` / `attack`) | `116 to 128` / `15 to 17` | GUESS | Requires build scaling to clear |
| Shop relic / attack / tonic cost | `50` / `38` / `32` gold | GUESS | Forces tradeoffs between relics and sustain |
| Target dummy DPS: base / `emberBlade` / `kindlingLens` | `10.0` / `21.8` / `10.0` | MEASURED | Single-relic baselines against 220 HP dummy |
| Target dummy DPS: `emberBlade` + `kindlingLens` | `37.7` | MEASURED | 1.73x additive sum (super-additive synergy) |
| 100-seed bot win rate: synergy builder | `65%` (`65 / 100` wins) | MEASURED | Avg `3.81` relics per run, Apple Silicon laptop class |
| 100-seed bot win rate: bare runner (no relics/shop) | `0%` (`0 / 100` wins) | MEASURED | Proves relic synergies drive boss clears |

## Code walk-through

The relic attack hook pipeline in `RoguelikeRunLoop.swift` evaluates relics in deterministic acquisition order so interacting effects compose cleanly:

```swift
public static func runAttack(ctx: inout CombatContext, baseDamage: Int) -> Int {
    var dmg = baseDamage
    for relic in ctx.player.relics {
        switch relic {
        case .emberBlade:
            dmg += 1
            ctx.enemy.burnStacks += 2
            ctx.hookLog.append("attack:emberBlade")
        case .kindlingLens:
            if ctx.enemy.burnStacks > 0 {
                dmg = dmg * 2 + ctx.enemy.burnStacks * 2
                ctx.hookLog.append("attack:kindlingLensCrit")
            } else {
                ctx.hookLog.append("attack:kindlingLensIdle")
            }
        default:
            break
        }
    }
    return dmg
}
```

- Because relics live in an ordered array rather than a `Set`, hook execution order is identical across runs and platforms, eliminating order-dependent RNG or damage drift.
- `emberBlade` mutates `ctx.enemy.burnStacks` before `kindlingLens` reads it on the same swing, creating an immediate turn-1 combo if acquired in order (and turn-2 combo if acquired reversed, unless `cinderAura` primed burn at `onTurnStart`).
- Appending structured strings to `ctx.hookLog` lets unit tests assert exact trigger ordering without fragile print parsing.

## Pitfalls

1. **Storing relics in a `Set` or unordered dictionary.** Hash-randomized iteration makes order-sensitive hooks (like add-then-multiply vs multiply-then-add) produce different damage numbers between launches, breaking seeded replays. Always store relics in an ordered array or sort by an explicit priority key.
2. **Writing "synergies" that are merely flat stat sticks.** Adding `+4 attack` on one relic and `+4 attack` on another is purely additive and rarely feels exciting. Pair enabler relics (apply burn, gain shield, generate gold) with payoff relics (crit on burn, deal damage equal to shield) and assert super-additivity in tests.
3. **Orphan nodes or dead-end branches in floor maps.** Wiring outgoing edges greedily without checking incoming counts on the next floor can leave nodes unreachable or strand a player with zero valid moves. Always enforce both outgoing and incoming invariants and verify reachability with BFS.
4. **Forgetting to lock terminal run states.** Allowing `buyShopOffer`, `applyRestHeal`, or `enterNode` to mutate state after `.defeat` or `.victory` causes phantom resurrection bugs in UI callbacks. Guard every mutating entry point with `guard status == .inProgress`.
5. **Healing above `maxHp` or allowing negative gold.** Unclamped rest heals turn rest sites into permanent max-HP exploits, and missing affordability guards allow free shop items. Centralize healing through `player.heal(_:)` and validate `player.gold >= offer.cost` before mutating.

## How we test it

Compile and run the 12 verification checks:

```
swiftc -O -swift-version 5 RoguelikeRunLoop.swift main.swift -o /tmp/t_rogue && /tmp/t_rogue && rm -f /tmp/t_rogue
```

`main.swift` verifies: all 30 seeded floor maps have valid start-to-boss paths; deterministic combat outcomes; exact hook firing order (`cinderAura -> ironPlate -> burnTick -> emberBlade -> kindlingLensCrit -> bloodVial`); two-relic synergy DPS (`37.7`) beating the additive expectation (`21.8`) by more than 40%; shop gold deduction and rejection of unaffordable or duplicate purchases; rest healing clamped to `maxHp`; death entering `.defeat`, locking actions, and resetting cleanly via `resetRun()`; boss kill entering `.victory`; 100-seed Monte Carlo comparison proving synergy builds (`65%` win rate) dominate bare runs (`0%`); full run determinism; and rejection of illegal non-adjacent node jumps.

## Try this

1. Reverse the relic order in `main.swift` check 4 (`[.kindlingLens, .emberBlade]` instead of `[.emberBlade, .kindlingLens]`) and observe how turn-1 damage drops because `kindlingLens` evaluates before `emberBlade` applies burn.
2. Add a `thornsArmor` relic that triggers inside `resolveCombat` when the enemy attacks, reflecting `armor + turnShield` damage back, and verify how it synergizes with `ironPlate`.
3. Add a `.curse` event room that trades `-10 maxHp` for `+80 gold`, then update `scoreNodeForSynergy` and re-run the 100-seed Monte Carlo simulation to measure whether the extra shop buying power raises the `65%` win rate.
