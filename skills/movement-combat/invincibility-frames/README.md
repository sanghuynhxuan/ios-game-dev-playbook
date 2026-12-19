# Invincibility frames, flicker, hit-stun and combo scaling

![Player i-frames with flicker, and enemy combo scaling](media/iframes-and-combo.png)

## What it is

The small state around "I just got hit": a window where more hits are ignored (invincibility frames, i-frames), a visual flicker that tells the player about it, a hit-stun during which the victim cannot act, and combo scaling that makes long chains of hits on one victim deal less damage and stun for less time. The player usually gets i-frames and no combo; enemies usually get combo scaling and no i-frames.

## When to use / when not

Use it for any game where damage can arrive faster than the player can react: action platformers, shooters with overlapping bullets, brawlers, roguelikes with contact damage. Do not use it for one-hit-kill games, for games where being hit repeatedly is the intended punishment, or for turn-based games where hits are already sequenced.

## How it works

State per victim: `hp`, `iframes` (seconds left), `hitstun` (seconds left) and `chain` (hits taken in the current stun).

```
receive(hit):
    if dead or iframes > 0: ignore
    dealt   = hit.damage * comboScaling[min(chain, last)]
    stun    = hit.hitstun * max(0.4, 1 - 0.12 * chain)
    hitstun = max(hitstun, stun);  chain += 1
    iframes = max(iframes, iframeDuration)
update(dt):
    iframes -= dt, hitstun -= dt (both floor at 0);  if hitstun == 0: chain = 0
```

- **Why a window and not "one hit per source"**: a shield of bullets hits on the same frame many times. One timer makes the damage per second bounded by `damage / iframeDuration` no matter how many hitboxes overlap.
- **Flicker**: `visible = iframes <= 0 or floor(iframes * hz * 2) % 2 == 0`. It is derived from the remaining time, so it is deterministic and always ends on "visible".
- **Stacking**: i-frames from different sources (a hit, a dash, a pickup) use `max`, a short grant never cuts a long one.
- **Combo scaling**: with the default table `1, 1, 0.85, 0.7, 0.55, 0.4, 0.3`, ten base damage chains as 10, 10, 8.5, 7, 5.5, 4, 3 (then 3 forever). The stun shrinks by 12% per hit down to 40%, so deep in a chain the victim recovers sooner than the attacker can keep the chain: that is what lets a combo end and prevents infinite loops.

Starting guesses (ours, tune by feel):

| Parameter | Typical range | Notes |
|---|---|---|
| player i-frames after a hit | 0.6 to 1.5 s | shorter for fast games, longer if damage is big |
| flicker rate | 8 to 15 Hz | slower than 6 Hz looks like lag, faster than 20 Hz is unreadable and a flash risk |
| hit-stun (player) | 0.1 to 0.25 s | enough to read the hit, short enough to keep control |
| hit-stun (enemy, light attack) | 0.2 to 0.5 s | decides how long your combos can be |
| first-hit scaling | 1.0, 1.0 | the first two hits are free, scaling starts at the third |
| scaling floor | 0.2 to 0.4 | never 0, long combos should still do something |

## Code walk-through

`Hurtable.swift` (about 60 lines). The two functions that matter:

```swift
mutating func update(dt: Double) {
    iframes = max(0, iframes - dt)
    hitstun = max(0, hitstun - dt)
    if hitstun == 0 { chain = 0 }          // chain ends when the victim recovers
}

mutating func receive(_ hit: Hit, cfg: HurtConfig) -> Double? {
    if isDead || invulnerable { return nil }
    let scale = cfg.comboScaling[min(chain, cfg.comboScaling.count - 1)]
    let dealt = min(hp, hit.damage * scale)
    hp -= dealt
    let stunScale = max(cfg.minStunScale, 1 - cfg.stunDecay * Double(chain))
    hitstun = max(hitstun, hit.hitstun * stunScale)
    chain += 1
    grantInvulnerability(cfg.iframeDuration)
    return dealt
}

func isVisible(cfg: HurtConfig) -> Bool {
    if iframes <= 0 { return true }
    return Int(iframes * cfg.flickerHz * 2) % 2 == 0
}
```

- `receive` returns the damage dealt (or `nil` if ignored), so the caller can spawn the hit spark, the number popup and the sound only when something actually happened.
- The same struct is an enemy with `iframeDuration = 0` and a player with `1.0`. The difference is data, not code.
- `isVisible` is a pure function of the timer, so replays and screenshots are deterministic. Do not use a separate flicker timer, they drift apart.
- Hit-stun uses `max`, so a weak hit during a strong stun does not shorten it.

## Pitfalls

1. **Frame counters instead of seconds.** "60 frames of i-frames" is 1 s at 60 Hz and 0.5 s at 120 Hz on ProMotion iPhones. Store seconds and subtract `dt`.
2. **A separate flicker timer.** It desyncs from the i-frame timer and the sprite can end hidden, or flicker after the protection ended. Derive it.
3. **Letting pickups and dashes reset the timer** to a shorter value. Always `max`.
4. **Damage that ignores i-frames** (lava, poison). Decide per damage type whether it respects i-frames. A poison tick every 0.5 s during 1 s of i-frames is usually a bug.
5. **No scaling floor or no stun decay.** A chain of 12 weak hits can lock an enemy forever. Without a stun decay a combo never ends.
6. **Not clearing i-frames on death or respawn.** Respawn with a fresh timer, not with the one left over from the killing blow.
7. **Hiding the hurtbox visually but not logically.** If the sprite is invisible half the time, players think they are vulnerable. Flicker is a promise: keep it in sync with the actual protection.

## How we test it

`main.swift` has 15 checks and prints `all checks PASS`. They prove: the first hit lands and starts i-frames; a hit inside the window is ignored and one after it lands; 100 hits in one frame deal damage once; a shorter invulnerability grant never shortens a longer one; flicker toggles about 20 times per second at 10 Hz and ends visible; hit-stun blocks acting and then releases; chain damage is 10, 10, 8.5 and so on, never increases and floors at 30%; the chain resets after recovery; deep in a chain the stun is capped at 40% so the combo can end; i-frame expiry agrees between 30 and 144 Hz; hp clamps at zero and the dead take no more hits.

```
swiftc -O Hurtable.swift main.swift -o iframes && ./iframes
python3 render.py      # rewrites media/iframes-and-combo.png (Pillow only)
```

## Try this

1. Set the player's `iframeDuration` to 0.3, then to 2.0, and run a bullet-hell test. At what length does the game stop feeling dangerous?
2. Give your dash an i-frame window by calling `grantInvulnerability(0.15)` when it starts. Verify that a hit just before the dash is still counted.
3. Replace the table with a formula: `scale = max(0.3, 0.9^chain)`. Compare the DPS of a 10-hit chain between the two.
