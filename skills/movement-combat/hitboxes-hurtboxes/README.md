# Hitboxes, hurtboxes and frame data

![Frame data strip and per-frame hitboxes](media/frame-data-strip.png)

## What it is

The standard way to make melee attacks precise and readable: every move is a list of **frames** (startup, active, recovery), a **hitbox** is the area that hurts during the active frames, a **hurtbox** is the area that can be hurt, and a hit is "hitbox overlaps hurtbox, once per swing per target". Keeping the data in frames gives you numbers to balance with (who is plus or minus after a hit).

## When to use / when not

Use it for sword swings, punches, projectiles with a lifetime, boss attacks, anything where a player should be able to learn "this is dangerous from frame 5 to 7". Do not use it for continuous damage fields (lava, auras) where overlap per tick is the point, or when a physics engine's contact callbacks already model your attack (then you still want the one-hit-per-swing rule).

## How it works

A move is data:

```
slash: startup 5, active 3, recovery 10   (18 frames at 60 Hz = 0.3 s)
       hitboxes: one rectangle per active frame, relative to the attacker, facing right
       damage 10, hit-stun 14 frames
```

- **Phases** by frame index `f` (0-based): `f < 5` startup, `5 <= f < 8` active, `8 <= f < 18` recovery, then done. The hitbox exists only in the active phase.
- **Overlap** is a strict AABB test: `a.x < b.maxX && a.maxX > b.x && ...`. Boxes that only touch do not hit, so flush-placed neighbours do not trigger each other.
- **One hit per swing**: each swing keeps a `Set` of victim ids. A target that stays inside the box for 3 active frames is still hit once.
- **Facing**: boxes are authored facing right and mirrored around the attacker: `x' = origin - x - w`.
- **Moving hitbox**: giving each active frame its own rectangle models the blade sweeping out, and lets you make the "sweet spot" a single frame.
- **Frame advantage** tells you how risky a move is. If the victim is stunned for `hitstun` frames and the attacker still has `r` frames to recover, advantage is `hitstun - r`. Here: hit on the last active frame (7), `14 - 10 = +4`; on the first active frame (5), `14 - (2 + 10) = +2`. Negative means the victim can hit back first.

Why frames and not seconds? Frame data is discrete and designers talk in frames. Run the logic at a fixed 60 Hz with `FixedStepper` (an accumulator) and render at whatever refresh the screen has.

Starting guesses (ours, from a 60 Hz mindset; tune by playtest):

| Move type | Startup | Active | Recovery | Notes |
|---|---|---|---|---|
| light jab | 3 to 6 | 2 to 3 | 6 to 10 | fast, slightly plus on hit |
| normal sword slash | 6 to 10 | 3 to 5 | 12 to 20 | the default attack |
| heavy / charged | 14 to 30 | 3 to 6 | 20 to 40 | must be readable: 0.25 s or more of tell |
| boss telegraphed slam | 30 to 60 | 4 to 8 | 40 to 80 | give players time to dodge |
| enemy melee (basic) | 20 to 40 | 3 to 5 | 20 to 40 | long startup is the fairness |

## Code walk-through

`FrameData.swift` (about 100 lines). The heart is `AttackInstance`:

```swift
var phase: Phase {
    if frame < data.startup { return .startup }
    if frame < data.startup + data.active { return .active }
    if frame < data.totalFrames { return .recovery }
    return .done
}

mutating func collect(origin: (x: Double, y: Double), facing: Int,
                      targets: [(id: Int, box: Rect)]) -> [Int] {
    guard let hb = worldHitbox(origin: origin, facing: facing) else { return [] }
    var fresh: [Int] = []
    for t in targets where hb.overlaps(t.box) && !alreadyHit.contains(t.id) {
        alreadyHit.insert(t.id)
        fresh.append(t.id)
    }
    return fresh
}
```

- `AttackInstance` is created per swing, so a new swing automatically gets a clean `alreadyHit` set. Do not put that set on the character.
- `collect` returns only new victims, so the caller can apply damage, knockback, hit-stop and sound without any de-duplication of its own.
- Hitbox rectangles are authored relative to the attacker's origin (feet or centre, pick one and stay with it) and placed per frame, so they follow a moving attacker.
- Order inside a frame matters: move characters, then tick attacks, then collect. Otherwise hits lag a frame.

## Pitfalls

1. **Using the sprite rectangle as the hurtbox.** Hurtboxes should be smaller than the art (and shaped for the pose), players blame the game for hits that "missed". A common rule: hurtbox about 70 to 80% of the visible body, hitbox slightly more generous than the art.
2. **No one-hit-per-swing rule.** A 3-frame active window then hits 3 times for triple damage, or restarts hit-stop each frame.
3. **Hitbox active during startup.** Hitboxes that start with the animation instead of the designed frame make the move unreadable. Frame data is the source of truth, animation follows it.
4. **Counting frames at the display rate.** On a 120 Hz iPhone a "5 frame startup" becomes 42 ms. Use a fixed stepper.
5. **Forgetting to mirror.** Left attacks that use the right-facing box hit empty air or the attacker's own back. Test facing both ways.
6. **Authoring boxes in screen pixels.** Resolution changes break the tuning. Use world units.
7. **Checking overlap with `<=`.** Touching boxes then count as hits, and stacked tiles or adjacent fighters trigger damage at rest.

## How we test it

`main.swift` has 14 checks and prints `all checks PASS`. They prove: total frames are 18; phase boundaries fall on frames 5, 8 and 18; a hitbox exists only on frames 5, 6 and 7; overlapping and contained boxes hit while touching or distant boxes do not; a dummy standing in the box for two frames is hit once, on the right frame; the growing box misses at frame 5 and hits at frame 6; two targets are each hit once; mirroring is exact and a left-facing swing hits a target on its left; a fresh swing gets a fresh hit list; advantage is +4 on the last active frame, +2 on the first, and negative for a long-recovery move; one second of 144 Hz frames produces 60 game frames.

```
swiftc -O FrameData.swift main.swift -o frame && ./frame
python3 render.py      # rewrites media/frame-data-strip.png (Pillow only)
```

## Try this

1. Change the slash to startup 3, recovery 18 and compute its advantage on hit. At what recovery does a hit become minus?
2. Add a `hitIndex` limit: a multi-hit move (a drill) lets the same victim be hit every 4 active frames. Hint: store the frame of the last hit per id instead of a plain set.
3. Draw the boxes over your game with a debug overlay (red hitbox, green hurtbox) and playtest with it on. Fix every hit that looks wrong.
