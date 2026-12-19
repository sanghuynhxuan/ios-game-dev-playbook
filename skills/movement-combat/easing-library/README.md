# Easing library

![Contact sheet of 16 easing curves](media/easing-contact-sheet.png)

## What it is

Sixteen easing functions in one `enum`: each maps normalised time `t` (0 to 1) to progress. Applying them to movement, scale, colour or UI turns robotic linear motion into motion with weight. The set covers the everyday curves (quad, cubic, sine, expo, circ) and the expressive ones (back, elastic, bounce, spring).

## When to use / when not

Use them for UI transitions, pickups, popups, camera moves, tweens and anything with a fixed duration. Do not use them for physics-driven motion (use a real spring or velocity integration, see `squash-and-stretch`) or for anything that must respond to changing targets mid-flight: a fixed-duration curve cannot be interrupted smoothly, use a damped spring or exponential smoothing for that.

## How it works

`value = from + (to - from) * ease(t)`. Naming: **In** starts slow, **Out** ends slow, **InOut** does both. The curves come in families:

| Family | Curve | Character | Overshoots? |
|---|---|---|---|
| power | quad, cubic | gentle (quad) to strong (cubic) acceleration | no |
| sine | sineInOut | the softest S-curve | no |
| expo, circ | expoOut, circOut | very fast start, long tail / sharp start, round finish | no |
| back | backIn, backOut, backInOut | anticipates (dips below 0) or overshoots (to about 1.10) | yes, by design |
| elastic | elasticOut | rings around the target | yes |
| bounce | bounceOut | falls and rebounds 3 times, never above 1 | no |
| spring | springOut | damped cosine, rings 1.5 times | yes |

Useful identities: `out(t) = 1 - in(1 - t)`, and inOut curves are point symmetric around (0.5, 0.5). The back overshoot constant `1.70158` gives a peak of about 1.10 (10%); the rest are standard formulas (we wrote them out ourselves from their definitions).

Starting guesses for durations (ours): UI fade 0.15 to 0.25 s with `quadOut`; panel slide 0.25 to 0.4 s with `cubicOut`; pop-in 0.3 to 0.5 s with `backOut`; reward icon 0.5 to 0.9 s with `elasticOut` or `bounceOut`; camera glide 0.4 to 0.8 s with `sineInOut`.

| Goal | Pick | Duration |
|---|---|---|
| appear on screen | quadOut / cubicOut | 0.2 to 0.35 s |
| leave the screen | quadIn / cubicIn | 0.15 to 0.25 s (leaving is faster) |
| move between two rest points | cubicInOut / sineInOut | 0.3 to 0.6 s |
| draw attention | backOut, elasticOut | 0.4 to 0.8 s |
| something falls and lands | bounceOut | 0.5 to 0.9 s |

## Code walk-through

`Easing.swift` (about 60 lines). The shape of it:

```swift
func ease(_ e: Ease, _ x: Double) -> Double {
    let t = min(max(x, 0), 1)
    switch e {
    case .quadOut: return 1 - (1 - t) * (1 - t)
    case .backOut: return 1 + c3 * pow(t - 1, 3) + c1 * pow(t - 1, 2)
    case .elasticOut:
        if t == 0 || t == 1 { return t }
        return pow(2, -10 * t) * sin((t * 10 - 0.75) * (2 * Double.pi / 3)) + 1
    case .springOut: return 1 - exp(-6 * t) * cos(2 * Double.pi * 1.5 * t)
    // ...
    }
}
```

- Input is clamped, so a tween that overshoots its duration by one frame cannot produce a wild value.
- `elasticOut` has explicit endpoints because `2^(-10t)` is not exactly 0 at `t = 1` and the sine term would leave a tiny error that accumulates visibly on a settled UI.
- `springOut` ends at 1.0025, not 1.0. If the end state matters, snap to the target when the tween finishes (the `tween-and-timeline` skill does this).
- `callAsFunction` lets you write `Ease.backOut(0.3)`.

## Pitfalls

1. **Easing the wrong thing.** Easing the position per frame (`x = ease(dt)`) instead of a progress clock. Keep a clock `t = elapsed / duration`, then ease it.
2. **Using bounce or elastic for everything.** Players tire of it quickly; keep it for rewards and punctuation.
3. **Overshoot into invalid values.** `backOut` on opacity goes above 1, on a slider goes past its end, on an array index crashes. Clamp or choose a non-overshooting curve.
4. **Same duration for in and out.** UI that disappears as slowly as it appears feels sluggish.
5. **Chaining eased tweens that start at velocity zero.** Two consecutive `InOut` tweens stop dead in the middle. Use an Out then an In, or one longer path.
6. **Not snapping to the end value.** Springs and elastic curves end within a hair of the target, not on it.
7. **Testing at 60 Hz only.** Use a progress clock driven by `dt`; never count frames.

## How we test it

`main.swift` has 10 checks: every curve starts at 0 and ends at 1; inputs are clamped; the ten non-overshooting curves are monotonic and stay in 0...1; out curves equal mirrored in curves; inOut curves are point symmetric; `backOut` peaks near 1.10 and `backIn` dips near -0.10; elastic and spring cross the target several times; `bounceOut` stays in 0...1, equals 0.765625 at 0.5 and has exactly 3 rebounds; a few exact midpoints.

```
swiftc -O Easing.swift main.swift -o ease && ./ease
python3 render.py      # rewrites media/easing-contact-sheet.png (Pillow only)
```

## Try this

1. Animate a button with `backOut` scale 0.6 to 1.0 over 0.35 s, then with `elasticOut`. Which one still feels good the 50th time?
2. Write a `cubicBezier(x1, y1, x2, y2)` curve (solve for t by Newton iteration) and recreate `cubicInOut` with it.
3. Add a `steps(n)` easing (stair-case) for retro UI and check it with the monotonic test.
