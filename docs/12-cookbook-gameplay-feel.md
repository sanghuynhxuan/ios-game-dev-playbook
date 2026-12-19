# 12. Cookbook: gameplay feel you can test

All the code is in [`samples/gameplay-feel/GameFeel.swift`](../samples/gameplay-feel/GameFeel.swift). It has no dependencies, takes `dt` as an argument, and is checked by `main.swift` (12 assertions, run it yourself). The point of "feel" code is that it is **numbers**, so it can be unit tested instead of argued about.

```bash
cd samples/gameplay-feel && swiftc -O GameFeel.swift main.swift -o gf && ./gf
```

## 12.1 Fixed timestep

Simulate at a fixed rate (for example 60 Hz) and render at whatever the display gives (60, 120, 144). `FixedStepper.advance(frameDt)` returns how many sim steps to run and an `alpha` to interpolate drawing between the last two states.

- **Clamp the frame time.** After a debugger pause or app resume, `frameDt` can be seconds. Without a clamp the sim runs hundreds of steps ("spiral of death"). The test feeds 0.25 s and asserts at most 5 steps.
- Fixed steps give replays, bots and physics the same result on every device. This is the foundation of the [bot-based balance](09-balance-and-performance.md).

## 12.2 Forgiveness: coyote time and input buffering

Two tiny timers that make controls feel fair:

- **Coyote time (about 100 ms):** you can still jump just after running off a ledge. Test: jump 80 ms after leaving the ground works, 200 ms does not, and it can be used **once** (no accidental double jump).
- **Input buffer (about 120 ms):** a press just *before* the action is legal fires when it becomes legal. Test: 100 ms early fires, 200 ms early is dropped.

Players never notice these when they work and always notice when they are missing ("I pressed it!"). Tune the windows per game, but keep them under about 150 ms or the game starts to feel like it plays itself.

## 12.3 Hit stop

On a hit, freeze **only the two actors involved** for a few frames (about 0.08 s light, 0.15 s heavy), while particles, sound, camera and everyone else keep running. The contrast is what sells weight. In `HitStop.scaled(realDt)` the actor simulates with `0` while frozen but real time keeps counting down, so a freeze can never lock the game. Apply the knockback when the freeze ends. Do not pause global time: it kills the effects that make the hit readable.

## 12.4 Screen shake that scales with the hit

`TraumaShake` stores a 0..1 "trauma" value, adds to it on events, decays it over time, and shakes by `maxPixels * trauma^2 * noise`. Squaring is the trick: a small hit (0.3) moves 9% as far as a max hit, so small events are subtle and big ones violent without two code paths. The test asserts trauma 1.0 is more than 8 times trauma 0.3. Use smooth noise, not random per frame, and respect a "reduce motion" setting.

## 12.5 Frame-rate independent smoothing

`current += (target - current) * 0.1` per frame moves faster at 144 fps than at 30 fps. `smooth(current:target:halfLife:dt:)` uses `pow(0.5, dt / halfLife)` instead, so a camera follow or a UI tween ends in the same place at any frame rate. The test runs one second at 30 fps and at 240 fps and asserts the same result to 1e-9.

## 12.6 Easing with a purpose

`easeOutBack` overshoots and settles: use it for things that **appear** (reward icons, pop-ups). Use plain ease-out for things that **arrive** and ease-in for things that **leave**. Linear motion is for loops only (spinners, conveyors). It also lands exactly on 1 at t = 1, which the test checks.

## 12.7 A feel checklist

- Every input has a response within one frame: visual first, then audio, then haptic.
- Every hit has at least: a freeze, a flash, a shake scaled to size, a sound, a particle burst.
- Controls forgive (coyote, buffer); rules do not (the player must always be able to see why they lost).
- Numbers live in one table, not scattered through code, so you can tune them in a play session.
- Re-test on a real device: feel on a 120 Hz screen and on a 60 Hz screen are different.

Back: [11. Cookbook: materials and light](11-cookbook-materials-and-light.md). Back to the [README](../README.md).
