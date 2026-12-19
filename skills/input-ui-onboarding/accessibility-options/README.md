# accessibility-options

![Color-vision deficiency palette comparison](media/colorblind-palettes.png)

## What it is

A dependency-free Swift accessibility profile and color-science toolkit for iOS and Metal games. It combines a reduce-motion scaler (zeroing shake, flash strobes, parallax, and spring overshoot while preserving gameplay durations), Dynamic Type scaling clamped to iOS AX3 (`1.0x` to `2.0x`) with a stacked-layout breakpoint, high-contrast border/alpha and automated foreground contrast boosting, exact IEC 61966-2-1 sRGB-to-linear conversions, WCAG 2.1 relative luminance and contrast ratios, Machado (2009) 3x3 linear-RGB color-vision deficiency (CVD) simulation matrices, and CIE 1976 L*a*b* Delta-E pair-distinguishability checks.

## When to use / when not

Use this during HUD design, CI palette checks, and runtime settings handling so motion-sensitive, low-vision, and color-blind players (~8% of male players have red-green CVD) can read every combat cue without losing fairness.

Do not rely on full-screen post-process colorblind "daltonization" shaders as a substitute for a good palette and redundant shape icons. Post-process recoloring shifts art direction and still fails when two game roles share identical luminance; validate the source palette and pair every color with a distinct silhouette or marker instead.

## How it works

1. **Reduce Motion (`resolveMotion`)**: When `reduceMotion == true`, `shakeAmplitude`, `flashIntensity`, `parallaxFactor`, and `springOvershoot` clamp to `0.0` and `useCrossFade` becomes `true`. Crucially, `duration` passes through unchanged so hitstop, invulnerability windows, and UI animation locks stay identical across players.
2. **Dynamic Type (`textMetrics`)**: Clamps `requestedTextScale` into `[1.0, 2.0]`. Above `1.35x`, `useStackedLayout` flips to `true` so horizontal HUD rows switch to vertical stacking instead of clipping labels, and minimum tap targets grow smoothly from `44 pt` up to `66 pt`.
3. **sRGB <-> Linear and WCAG 2.1**: Every color calculation decodes gamma first (`c <= 0.04045 ? c/12.92 : ((c+0.055)/1.055)^2.4`). Relative luminance is `L = 0.2126*R + 0.7152*G + 0.0722*B`, and contrast ratio is `(L_light + 0.05) / (L_dark + 0.05)` (targets: `>= 4.5:1` AA normal text, `>= 3.0:1` AA large text and UI icons, `>= 7.0:1` AAA).
4. **Linear-RGB CVD Simulation + CIE76 Delta-E**: Colors convert to linear RGB, multiply by a row-normalized 3x3 dichromacy matrix (Protanopia, Deuteranopia, or Tritanopia, so neutral grays stay exact neutral), re-encode to sRGB, and map through XYZ (D65) to CIE L*a*b* to compute perceptual distance `Delta-E = sqrt(dL^2 + da^2 + db^2)`.
5. **High-Contrast Solver (`resolveForeground`)**: When `highContrast == true` and a foreground/background pair fails the target ratio, 24 steps of binary search blend the foreground toward pure white or pure black (whichever yields greater contrast) until the WCAG target passes.

| Parameter / Metric | Value | Tag | Notes |
|---|---|---|---|
| `maxTextScale` | `2.0x` | GUESS | Matches iOS AX3 safe upper clamp |
| `stackedLayoutBreakpoint` | `1.35x` | GUESS | Switches inline HUD rows to stacked cards |
| `minDeltaE` distinguishability threshold | `20.0` | GUESS | Clear separation in fast combat HUDs |
| WCAG AA normal / UI contrast targets | `4.5:1` / `3.0:1` | GUESS | Standard WCAG 2.1 thresholds |
| Red `#D6362C` vs Green `#3CA34A` (Normal -> Deuteranopia) | `dE 110.2 -> 16.3` | MEASURED | Fails `< 20.0` under deuteranopia |
| Bad 4-color palette min `Delta-E` (Normal / Prot / Deut / Trit) | `35.2 / 5.3 / 1.8 / 32.9` | MEASURED | Collapses to muddy olive under protanopia & deuteranopia |
| Safe Okabe-Ito palette min `Delta-E` (Normal / Prot / Deut / Trit) | `53.6 / 22.7 / 33.6 / 36.4` | MEASURED | Passes `>= 20.0` across all 4 vision modes |
| Bad Enemy `#D6362C` contrast vs `#12161F` under Protanopia | `2.73:1` | MEASURED | Fails WCAG 3.0:1 UI contrast due to L-cone darkening |
| sRGB <-> Linear max round-trip error (256 steps) | `< 1e-6` | MEASURED | Exact IEC 61966-2-1 transfer functions |
| Throughput (50,000 CVD + WCAG evaluations) | `12.59 ms` (`0.25 us/eval`) | MEASURED | Apple Silicon laptop class (`swiftc -O`) |

## Code walk-through

Color-vision simulation must run in linear RGB space (never directly on gamma-encoded sRGB), and row sums equal `1.0` so white and neutral HUD grays never tint:

```swift
public func simulateColorVision(_ color: SRGB, mode: ColorVisionMode) -> SRGB {
    if mode == .normal { return color }
    let lin = srgbToLinear(color)
    let r: Double
    let g: Double
    let b: Double
    switch mode {
    case .normal:
        return color
    case .protanopia:
        r = 0.152286 * lin.r + 1.052583 * lin.g - 0.204868 * lin.b
        g = 0.114503 * lin.r + 0.786281 * lin.g + 0.099216 * lin.b
        b = -0.003882 * lin.r - 0.048116 * lin.g + 1.051998 * lin.b
    case .deuteranopia:
        r = 0.367322 * lin.r + 0.860646 * lin.g - 0.227968 * lin.b
        g = 0.280085 * lin.r + 0.672501 * lin.g + 0.047413 * lin.b
        b = -0.011820 * lin.r + 0.042940 * lin.g + 0.968881 * lin.b
    case .tritanopia:
        r = 1.255528 * lin.r - 0.076749 * lin.g - 0.178779 * lin.b
        g = -0.078411 * lin.r + 0.930809 * lin.g + 0.147602 * lin.b
        b = 0.004733 * lin.r + 0.691367 * lin.g + 0.303900 * lin.b
    }
    return linearToSRGB(LinearRGB(
        r: clampDouble(r, 0.0, 1.0),
        g: clampDouble(g, 0.0, 1.0),
        b: clampDouble(b, 0.0, 1.0)
    ))
}
```

Converting the simulated output to CIE L*a*b* and measuring pairwise `deltaE` gives an objective pass/fail gate that can run directly in CI whenever a designer edits a HUD color table.

## Pitfalls

1. **Multiplying CVD matrices in gamma-encoded sRGB.** Applying a 3x3 matrix before `srgbToLinear` distorts mid-tones and hides luminance collapse (especially protanopia red darkening, where `#D6362C` drops from `3.81:1` to `2.73:1`).
2. **Changing animation durations when Reduce Motion is enabled.** Shortening or deleting a screen-shake or modal transition timer can accidentally alter combat hitstop, parry windows, or tutorial lockouts. Zero amplitude only; keep `duration` fixed.
3. **Scaling text without a layout breakpoint.** Multiplying font sizes to `2.0x` inside fixed horizontal HUD bars causes overlapping numbers and truncated buttons. Switch to stacked rows past `1.35x`.
4. **Relying on hue alone even with a colorblind-safe palette.** Players with achromatopsia (monochromacy) or playing under bright sunlight glare still depend on luminance contrast and distinct shapes (triangle, circle, diamond, square).
5. **Testing contrast only on the unmodified palette.** A red enemy icon that passes `3.8:1` in normal vision can fail `3.0:1` under protanopia because L-cone loss dims saturated reds. Run WCAG checks after CVD simulation as well.

## How we test it

Compile and run the 14 checks, and regenerate the palette comparison image:

```bash
swiftc -O -swift-version 5 Accessibility.swift main.swift -o /tmp/t_a11y && /tmp/t_a11y && rm -f /tmp/t_a11y
python3 -B render.py
```

The checks verify: reduce-motion zeroing of shake/flash/parallax/overshoot with unchanged duration, Dynamic Type clamping (`[1.0, 2.0]`) and stacked layout toggle, exact sRGB <-> linear round-trip accuracy (`< 1e-6`), WCAG contrast boundaries (`21.0:1` black-on-white, mid-gray failing `4.5:1` AA normal while passing `3.0:1` UI), red-green failure under deuteranopia, Okabe-Ito blue/orange passing all 4 vision modes, full 4-color safe vs bad palette separation, neutral gray preservation across all matrices, high-contrast foreground solver and border/alpha boosts, and determinism.

## Try this

1. Add a 5th HUD role (such as `"Shield"` in cyan `#56B4E9`) to `safePalette` in `main.swift`, re-run `render.py`, and inspect whether `safeMinDeltaE` stays above `20.0` under all four vision modes.
2. Change `hudBackground` from dark slate `#12161F` to a light parchment `#F4EFE6` and check how `resolveForeground` flips its binary search target from white to black.
3. Add a `severity: Double` parameter in `[0.0, 1.0]` to `simulateColorVision` that blends linearly between the identity matrix and the severe dichromacy matrix to model anomalous trichromacy (deuteranomaly).
