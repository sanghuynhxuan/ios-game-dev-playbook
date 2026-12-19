# Melee combo system

![A three move chain with cancel windows and buffered presses](media/combo-timeline.png)

## What it is

A data-driven attack chain: each move has startup, active and recovery time and a cancel window in which the next attack may begin. Attack presses are buffered, so mashing and early presses feel responsive, but exactly one move starts per window. A dodge can cancel recovery. The controller is a small state machine that returns events (`started`, `ended`, `dodgeCancelled`) for your animation and hitbox code.

## When to use / when not

Use it for hack and slash, brawlers, action RPGs and any game with light-light-heavy style chains. Do not use it for single-attack games (a cooldown is enough), or for games with complex input motions (fighting-game command inputs need an input history on top of this).

## How it works

- Every move has `startup + active + recovery` seconds (defaults: 0.10 + 0.10 + 0.25 = 0.45 s for slashes, 0.15 + 0.12 + 0.40 for the finisher) and a cancel window `[cancelFrom, cancelTo]` (0.20 to 0.38 s in the slashes).
- A press sets a buffer of 0.15 s. Each frame, if the buffer is alive and we are inside the window, the next move starts and the buffer is cleared. A press at 0.10 s therefore waits and fires at exactly 0.20 s (see the picture); a press at 0.02 s expires before the window opens and is lost.
- A press after the window closes (but still inside the buffer) is not lost: when the move ends it starts a fresh combo at move 0.
- The finisher has no next move (`cancelFrom == cancelTo`), so presses only queue a new combo.
- `requiresHit` makes a cancel conditional on `registerHit()` having been called during this move ("gatling" combos that reward connecting).
- A dodge is accepted only after startup and active are over, i.e. during recovery, and it also clears the buffer so you do not attack right after dodging.
- One transition per `update` call: the early return after starting a move guarantees mashing cannot skip a move on a slow frame.

Starting guesses (ours, tune by feel):

| Parameter | Typical range | Notes |
|---|---|---|
| startup | 0.05 to 0.2 s | below 0.05 s feels instant but cannot be read by the player |
| active | 0.05 to 0.15 s | the time the hitbox exists (see `hitboxes-hurtboxes`) |
| recovery | 0.15 to 0.5 s | the cost of whiffing |
| cancel window | starts at 40 to 60% of the move, 0.1 to 0.2 s long | longer is more forgiving |
| input buffer | 0.1 to 0.2 s | too long causes unwanted extra attacks |
| chain length | 2 to 4 | the last move is the big payoff |

## Code walk-through

`Combo.swift` (about 70 lines). The core of `update`:

```swift
buffer = attack ? cfg.bufferTime : max(0, buffer - dt)

if let i = index {
    time += dt
    let m = cfg.moves[i]
    if dodge, time >= m.startup + m.active {              // recovery only
        events.append(.dodgeCancelled(i)); index = nil; buffer = 0
        return events
    }
    let canCancel = time >= m.cancelFrom && time <= m.cancelTo && (!m.requiresHit || hitConnected)
    if buffer > 0, canCancel, i + 1 < cfg.moves.count {
        start(i + 1); events.append(.started(i + 1))
        return events                                     // one move per frame
    }
    if time >= m.total { events.append(.ended(i)); index = nil }
}
if index == nil, buffer > 0 { start(0); events.append(.started(0)) }
```

- `index` is `nil` when idle, so there is no separate idle state to keep in sync.
- Events are plain values: the animator plays clip `i` on `.started(i)`, the hitbox system turns the box on between `startup` and `startup + active`.
- Moves are plain structs, so designers can tweak them in a table or a JSON file.
- If the combo gets branches (heavy versus light), replace the `i + 1` rule with a lookup `next[(i, input)]`; see `state-machines` for a clean way to model that.

## Pitfalls

1. **Using frame counts.** "Cancel on frame 12" changes meaning at 120 Hz. Store seconds, or run gameplay on a fixed step.
2. **Unlimited buffering.** If the buffer is never cleared, one press queues forever. Clear it when consumed.
3. **Two moves in one frame.** On a hitch the loop may skip a move if you chain `while` loops. Allow one transition per update.
4. **Locking the player in movement.** If the whole combo roots the character, it feels heavy; allow steering during recovery or small step-forward velocity on each move.
5. **Cancels that bypass startup.** Dodge cancelling startup makes feints too strong. Limit cancels to recovery (or give them a cost).
6. **Hitbox not tied to the move.** Spawning the hitbox from the animation callback means that if the animation is skipped the hit never happens. Drive it from this state's `time`.
7. **No visible window.** Players cannot see cancel windows. Add a subtle flash or sound at `cancelFrom` during playtests.

## How we test it

`main.swift` has 11 checks: a clean chain at 0, 0.25 and 0.50 s gives moves 0, 1, 2; an early press is buffered and fires exactly when the window opens; a too-early press expires; a late press starts a fresh combo when the move ends; mashing every frame never skips or doubles a move; presses during the finisher do not chain; a hit-only cancel is refused on a whiff and allowed after `registerHit`; a dodge cancels recovery but not startup or active; a dodge also drops a buffered attack; 60 Hz and 144 Hz give the same move sequence; `ended` arrives at 0.45 s.

```
swiftc -O Combo.swift main.swift -o combo && ./combo
python3 render.py      # rewrites media/combo-timeline.png (Pillow only)
```

## Try this

1. Add a heavy attack input: light, light, heavy gives a launcher; heavy first gives a slow smash. How does your `next` lookup change?
2. Give each move a small forward step (velocity during startup) and check it against `dash-and-dodge` distances so combos do not travel across the room.
3. Shrink the buffer to 0.05 s, then grow it to 0.3 s, and note when the game starts to feel unresponsive versus uncontrollable.
