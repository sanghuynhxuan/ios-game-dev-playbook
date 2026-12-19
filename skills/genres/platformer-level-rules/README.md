# Platformer level rules

![Platformer level rules: solid tiles, one-way ledges, spikes, checkpoints, coins, goal flag, and bot trajectory](media/platformer.png)

## What it is

A headless, deterministic 2D tile-based platformer simulation implementing the core level mechanics players expect: axis-separated solid AABB collision, one-way platforms (jump up through from below, land from above, drop through on demand), forgiving inner-box spike hazards, monotonic checkpoints that snapshot respawn coordinates and collected coins, single-pickup coins, a goal trigger, coyote time, jump buffering, and a lookahead playtest bot that verifies courses automatically.

## When to use / when not

Use this pattern for side-scrolling platformers, action-platformers, metroidvanias, or automated level-solvability checks in CI and level editors. The grid-indexed AABB solver is O(touched tiles) per step, deterministic across frames, and completely decoupled from rendering.

Do not use it when your game requires arbitrary rotated slopes, dynamic rigid-body stacking, or destructible free-form polygons. For continuous slopes or multi-body stacks, pair a swept shape-cast or a full 2D physics solver with the same checkpoint and trigger state machine.

## How it works

The world is an integer tile grid where tile `(tx, ty)` spans `[tx, tx + 1] x [ty, ty + 1]` with `y` pointing up. The player is represented by a bottom-center point `(x, y)` and a bounding box of width `0.68` and height `0.90` tiles.

Each fixed-timestep `step(input:dt:)` runs six stages in strict order:

1. **Horizontal movement and solid resolution.** Velocity accelerates toward `moveX * moveSpeed` (higher acceleration on ground than in air), updates `x`, and pushes out of any overlapping `.solid` tile along X only.
2. **Forgiveness timers.** `coyoteTimer` resets to `0.10 s` while grounded and counts down in the air; `jumpBufferTimer` resets to `0.10 s` on jump press.
3. **Drop-through or jump takeoff.** Pressing drop-through on a `.oneWay` ledge nudges `y` down by `0.05` tiles and starts a `0.14 s` ignore window. Otherwise, when both `jumpBufferTimer > 0` and `coyoteTimer > 0`, `vy` is set to `jumpSpeed` (`13.8` tiles/s) and both timers are spent.
4. **Gravity and vertical movement.** `vy = max(vy - gravity * dt, -maxFallSpeed)` with `prevY` cached before updating `y += vy * dt`.
5. **Vertical solid and one-way resolution.** Solid tiles block ceilings (`vy > 0`) and floors (`vy <= 0`). If not grounded on a solid and `vy <= 0` with `dropThroughTimer == 0`, one-way tiles catch the player only when `prevY >= Double(ty + 1) - 0.06` and `y <= Double(ty + 1)`.
6. **Triggers.** Coins insert their tile index into `collectedCoins`. Checkpoints advance only if `cid > currentCheckpointId` (preventing backward regression) and snapshot `savedCoins = collectedCoins`. Spikes use a recessed inner hitbox (`x` inset `0.18`, height `0.62`) so grazing a pixel edge feels fair; hitting a spike or falling below `y = -1.0` calls `respawnAtCheckpoint()`, restoring `collectedCoins = savedCoins`.

With `gravity = 38.0` and `jumpSpeed = 13.8` tiles/s, theoretical jump reach is:

```
apexHeight = v0^2 / (2 * g) = 13.8^2 / 76.0 = 2.51 tiles
flatFlight = 2 * v0 / g     = 27.6 / 38.0   = 0.726 s
flatRange  = moveSpeed * flatFlight = 6.5 * 0.726 = 4.72 tiles
```

### Parameters and measured showcase results

| Parameter / Metric | Value | Kind | Notes |
|---|---|---|---|
| `gravity` | `38.0` tiles/s^2 | GUESS | Snappy arc with 2.51-tile apex |
| `jumpSpeed` | `13.8` tiles/s | GUESS | Clears 2-tile vertical steps cleanly |
| `moveSpeed` | `6.5` tiles/s | GUESS | Covers 3-tile gaps with margin |
| `coyoteTime` / `jumpBufferTime` | `0.10 s` / `0.10 s` | GUESS | 6 frames at 60 Hz |
| `playerWidth` / `playerHeight` | `0.68` / `0.90` tiles | GUESS | Fits 1-tile gaps without snagging |
| Showcase course completion time | `5.17 s` (310 steps at 60 Hz) | MEASURED | 36x10 multi-section course, Apple Silicon laptop class |
| Bot jumps / deaths | `5` jumps / `0` deaths | MEASURED | Clears spikes, pits, and one-way climbs |
| Coins collected / checkpoints reached | `3 / 3` coins, `2 / 2` checkpoints | MEASURED | Bot hits both checkpoints and all coins |

## Code walk-through

The vertical collision and one-way landing pass in `PlatformerRules.swift` separates solid blocks from directional ledges so upward jumps pass through effortlessly while downward landings catch reliably:

```swift
// Solid collisions first
for ty in minTy...maxTy {
    for tx in minTx...maxTx {
        if map.tileAt(tx, ty) == .solid {
            if player.vy > 0.0 {
                player.y = Double(ty) - h
                player.vy = 0.0
            } else {
                player.y = Double(ty + 1)
                player.vy = 0.0
                player.grounded = true
                player.onOneWay = false
            }
        }
    }
}

// One-way platform landing (only when moving downward and crossing top surface from above)
if !player.grounded && player.vy <= 0.0 && player.dropThroughTimer <= 0.0 {
    let footTyMin = Int(floor(player.y - 0.02))
    let footTyMax = Int(floor(prevY + 0.02))
    if footTyMax >= footTyMin {
        for ty in stride(from: footTyMax, through: footTyMin, by: -1) {
            let topSurface = Double(ty + 1)
            if prevY >= topSurface - 0.06 && player.y <= topSurface + eps {
                var hitOneWay = false
                for tx in minTx...maxTx {
                    if map.tileAt(tx, ty) == .oneWay { hitOneWay = true; break }
                }
                if hitOneWay {
                    player.y = topSurface
                    player.vy = 0.0
                    player.grounded = true
                    player.onOneWay = true
                    break
                }
            }
        }
    }
}
```

- Checking `prevY >= topSurface - 0.06` guarantees a player rising or clipping into the side of a one-way tile never snaps upward onto its surface.
- Iterating `ty` from `footTyMax` down to `footTyMin` ensures that even at `maxFallSpeed = 20.0` tiles/s (`0.33` tiles/frame at 60 Hz), the player catches the highest crossed platform rather than skipping straight through.
- Trigger checks run after collision resolution so the player never dies to a spike tucked inside a wall they just bounced off.

## Pitfalls

1. **Resolving X and Y together instead of axis-by-axis.** Checking both axes simultaneously makes it ambiguous whether a corner hit is a floor landing or a wall stop, causing players to snag on flat tile seams. Always integrate and resolve X first, then Y.
2. **Allowing checkpoints to regress on backtrack.** If touching any checkpoint overwrites `respawnX`, a player who walks back to grab a missed coin can accidentally reset their spawn point to an earlier section. Enforce `cid > currentCheckpointId`.
3. **Full-tile spike hitboxes.** Making a `.spike` kill on the full `[0, 1] x [0, 1]` tile cell causes unfair deaths when jumping past a spike corner. Shrink the hazard box inward (`0.18` X inset, `0.62` height) so visuals match player intuition.
4. **Re-spawning collected coins without snapshotting.** Either forgetting to persist collected coins across checkpoint respawns (forcing tedious re-collection) or failing to key coins by tile index (allowing infinite farming on one tile) breaks progression. Track a `Set<Int>` of tile indices and snapshot it on checkpoint activation.
5. **Drop-through without an ignore timer.** Nudging `y` down by a tiny epsilon on one frame is not enough if `prevY >= topSurface - 0.06` still holds on the next tick. A short `dropThroughTimer` (`0.14 s`) guarantees clean exit from the ledge.

## How we test it

Compile and run the 15 verification checks:

```
swiftc -O -swift-version 5 PlatformerRules.swift main.swift -o /tmp/t_platformer && /tmp/t_platformer && rm -f /tmp/t_platformer
python3 -B render.py
```

`main.swift` verifies: gravity pulling an airborne player onto the floor; jumping up through a one-way ledge and landing on top; dropping through a one-way ledge back to the solid floor; coyote time firing a jump 3 frames after leaving a ledge; single coin pickup; monotonic checkpoint advancement without backward regression; spike death respawning at the latest checkpoint rather than origin with banked coins persisted and non-recollectible; goal completion halting further mutation; the autonomous bot clearing the 36x10 showcase course cleanly; an impossible 6-tile wall blocking progress; and bit-for-bit determinism across repeated runs.

## Try this

1. Lower `jumpSpeed` in `PlatformerConfig` from `13.8` to `11.5` and re-run `main.swift` to observe which section of `makeShowcaseCourse()` becomes unreachable for the playtest bot.
2. Add a moving platform or crumbling tile type that turns `.empty` 0.5 seconds after the player stands on it, and add a check proving it resets when `respawnAtCheckpoint()` runs.
3. Add a variable jump height cut (`if !input.jumpHeld && player.vy > 0 { player.vy *= 0.5 }`) and compare the showcase bot's trajectory in `media/platformer.png` after re-running `render.py`.
