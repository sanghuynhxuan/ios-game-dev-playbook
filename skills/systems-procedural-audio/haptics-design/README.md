# haptics-design

## What it is

A design table that maps game events to haptic patterns, a user intensity setting, and a **rate limiter** so the phone never buzzes constantly. Patterns are plain Swift data shaped like CoreHaptics events (transient or continuous, with intensity and sharpness), and the scheduler is pure logic with time passed in, so every rule is unit tested without a device.

## When to use / when not

Use for any iPhone game: hits, pickups, UI taps, level ups. Good haptics make touch games feel solid, bad ones drain the battery and annoy players into turning them off.

Not a replacement for testing on a real device: the simulator has no haptics. Not for Apple Watch or controllers without adapting the adapter layer. Keep to the system settings: if the user disabled haptics in iOS, do nothing.

## How it works

Each `GameEvent` has a row: pattern (a list of events), category, priority (1 to 4) and a minimum interval for that event.

| Event | Pattern (intensity, sharpness) | Priority | Min interval |
|---|---|---|---|
| uiTap | one transient (0.4, 0.8), crisp and light | 1 | 0.05 s |
| coin | two quick transients 60 ms apart (0.5 then 0.35, sharp) | 1 | 0.15 s |
| hit | one transient (0.7, 0.5) | 3 | 0.08 s |
| heavyHit | strong transient (1.0, 0.3) plus 180 ms soft rumble | 3 | 0.25 s |
| explosion | transient, 500 ms continuous, tail transient | 4 | 0.4 s |
| levelUp | three rising transients 120 ms apart | 3 | 1.0 s |
| error | two equal transients (a "no, no" double knock) | 2 | 0.3 s |

Design rules of thumb: sharp (0.8 to 1.0) feels like a click, soft (0.1 to 0.3) like a thump; rising intensity feels like reward, equal repeated taps feel like refusal; match the haptic to a sound, within about 30 ms.

Rate limiting is four layers, evaluated in order:

1. **User setting** scales intensity: off 0, low 0.5, medium 0.75, high 1.0 (starting guesses). Off returns nothing.
2. **Per event interval** (table above).
3. **Global cap**: 10 patterns per rolling second, halved in Low Power Mode. Nothing bypasses it.
4. **Per category cap** (ui 6, feedback 4, combat 8, ambient 1 per second). Priority 3 and 4 events skip this layer, so a hit is felt even while UI taps are saturated.

Measured in the tests: 300 coin requests in 5 seconds play 20 times; a worst case spam of every event every frame for 3 seconds plays 30 and drops 1410; the worst 1 second window has exactly 10.

## Code walk-through

```swift
mutating func request(_ e: GameEvent, at now: Double) -> HapticPattern? {
    guard let rule = rules[e], setting != .off else { return nil }
    history.removeAll { now - $0.time >= 1.0 }                       // rolling 1 s window
    let factor = lowPowerMode ? 0.5 : 1.0
    let globalCap = max(1, Int(Double(globalPerSecond) * factor))
    let catCap = max(1, Int(Double(categoryPerSecond[rule.category] ?? 1) * factor))
    if let last = lastPlayed[e], now - last < rule.minInterval { return nil }
    if history.count >= globalCap { return nil }
    if rule.priority < 3 && history.filter({ $0.category == rule.category }).count >= catCap { return nil }
    lastPlayed[e] = now; history.append((now, rule.category))
    return scaled(rule.pattern, by: setting.rawValue)
}
```

The adapter on a device (not included, needs CoreHaptics) maps each `HapticEvent` to `CHHapticEvent(eventType: .hapticTransient or .hapticContinuous, parameters: [.hapticIntensity, .hapticSharpness], relativeTime:, duration:)`, builds a `CHHapticPattern`, and plays it with a `CHHapticEngine` player. Check `CHHapticEngine.capabilitiesForHardware().supportsHaptics` first and fall back to `UIImpactFeedbackGenerator` or nothing.

## Pitfalls

1. **Continuous buzzing.** Haptics on every tick of a particle or a held button wears the battery and the player. The caps exist for this.
2. **Ignoring the user.** Provide a setting in your options and respect Low Power Mode.
3. **Sharp and strong at once for long.** A long, sharp, full intensity pattern feels harsh. Keep sharp ones short.
4. **Late haptics.** Trigger on the frame the hit lands, not after the animation. A 100 ms delay feels broken, so prepare the engine in advance (`engine.start()` at scene load).
5. **Engine stops.** CoreHaptics engines stop on app backgrounding and audio session interruption; set `stoppedHandler` and `resetHandler` to restart.
6. **Same pattern for everything.** If every event feels alike, none carries meaning. Keep 5 to 8 distinct patterns.
7. **Testing only on the best phone.** Older devices and some iPads have no Taptic Engine. Test the fallback.

## How we test it

15 checks: every event has a rule, values in range, patterns at most 1 s, longer for bigger events, priority order, scaling keeps timing and sharpness, never exceeds 1.0, setting low and off, coin spam capped, worst case spam capped at 10 per rolling second, a priority 3 hit passes a saturated UI category, Low Power halves the budget, and determinism.

```
swiftc -O Haptics.swift main.swift -o /tmp/haptics && /tmp/haptics
```

## Try this

1. Add a `streak` event whose intensity rises with a combo count (0.3 up to 1.0 over 10 hits) and test that the scheduler still obeys the global cap.
2. Add a "quiet hours" setting that halves everything between two clock times (pass the time in).
3. Make the rate limiter adaptive: if the player has turned haptics off twice, lower all caps by half next session. Where would you store it? (hint: see `save-system`)
