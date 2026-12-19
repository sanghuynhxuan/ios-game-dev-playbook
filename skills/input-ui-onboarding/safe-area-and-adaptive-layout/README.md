# Safe area and adaptive layout

![Safe area insets and anchored HUD frames across iPhone 19.5:9 portrait, 19.5:9 landscape, and iPad 4:3](media/safe-area.png)

## What it is

A pure-Swift layout and camera-adaptation module (`AdaptiveLayout.swift`) for iOS and iPadOS game HUDs spanning 4:3 iPads, 9:16 iPhone SE, and 19.5:9 Dynamic Island iPhones in both portrait and landscape. It computes clamped safe rectangles from screen bounds and `EdgeInsets`, positions 9-anchor HUD elements with padding, calculates aspect-fit (letterbox/pillarbox) vs aspect-fill (crop) world viewports, adapts 3D camera vertical/horizontal FOV across aspect ratios, validates 44 pt minimum tap targets, and detects overlapping HUD frames.

## When to use / when not

Use it in custom Metal or SpriteKit game HUDs where you compute UI quads and camera projections directly in points or normalized screen coordinates and must survive Dynamic Island cutouts, home indicators, and iPad 4:3 aspect ratios without manual per-device hacks. Do not use it to replace Auto Layout or SwiftUI stacks for scrolling text-heavy forms, store sheets, or Dynamic Type accessibility settings screens.

## How it works

1. **Safe rectangle calculation:** Given logical screen size `(W, H)` and `EdgeInsets(top, left, bottom, right)`, the safe rect starts at `(min(left, W), min(top, H))` with width `max(0, W - left - right)` and height `max(0, H - top - bottom)`. On a 19.5:9 portrait iPhone (`393x852 pt`, insets `59 / 0 / 34 / 0`), the measured safe rect shrinks to `393x759 pt` starting at `y = 59`. Flipping a landscape iPhone 180 deg via `insets.flippedHorizontally()` swaps left (`59 pt`) and right (`20 pt`) insets symmetrically so side-anchored controls stay clear of the Dynamic Island.
2. **9-anchor HUD placement:** Every `HUDElementSpec` anchors to one of 9 points on `safeRect` (`topLeft` through `bottomRight`) plus `(padding.width, padding.height)`, then clamps inside `safeRect` so oversized panels never bleed into the notch or home bar. Center-anchored elements align to `safe.midX` (`445.5 pt` on asymmetric `852x393` landscape) instead of raw screen center (`426.0 pt`).
3. **Aspect-fit vs aspect-fill viewports:**
   - **Aspect-fit (16:9 design):** Preserves exact `16:9` ratio by emitting pillarbox bars (`76.7 pt` each side on `852x393` 19.5:9 landscape) or letterbox bars (`96.0 pt` top and bottom on `1024x768` 4:3 iPad). Viewport plus bars always sum to exact screen area.
   - **Aspect-fill (16:9 design):** Covers 100% of screen bounds without gaps by scaling up and reporting `croppedMargins` (`43.1 pt` cropped top and bottom on `852x393`).
4. **Hybrid camera FOV adaptation:** Using `tan(hFOV / 2) = tan(vFOV / 2) * aspect`, `.hybridMinHorizontal` keeps vertical FOV fixed (`60.0 deg`) on screens wider than `16:9` so 19.5:9 phones gain peripheral vision (`102.8 deg` horizontal) instead of cropping vertically, and locks horizontal FOV (`91.5 deg`) on narrower screens like 4:3 iPads (`75.2 deg` vertical) so side-to-side gameplay width never narrows.
5. **Automated HUD QA checks:** `validateHitTargets(_:minimumPt:)` flags any interactive control under `44x44 pt` while ignoring static labels, and `detectOverlaps(_:)` checks all element pairs for non-zero intersection rects (catching a `63.0 pt` top-bar collision on narrow portrait screens).

Tuning table and measured numbers (benchmark on Apple Silicon laptop class):

| Parameter / Metric | Value | Status | Notes |
|---|---|---|---|
| Minimum interactive hit target | `44.0 pt x 44.0 pt` | GUESS | Matches Apple Human Interface Guidelines |
| Reference design aspect / vertical FOV | `16:9` / `60.0 deg` | GUESS | Baseline before hybrid adaptation |
| HUD edge padding | `8` to `16 pt` | GUESS | Breathing room inside safe-area border |
| iPhone 19.5:9 portrait safe rect | `393 x 759 pt` (`y = 59`) | MEASURED | From `393 x 852 pt` with `T:59 B:34` insets |
| Aspect-fit 16:9 bars (19.5:9 / 4:3) | `76.7 pt` pillar / `96.0 pt` letter | MEASURED | Exact `16:9` viewport, zero distortion |
| Aspect-fill 16:9 crop on `852x393` | `43.1 pt` top and bottom | MEASURED | Full-bleed coverage with zero gaps |
| Hybrid FOV (`16:9` / `4:3` / `19.5:9`) | `60.0V/91.5H`, `75.2V/91.5H`, `60.0V/102.8H` | MEASURED | Protects horizontal gameplay on 4:3 and vertical on 19.5:9 |
| 6-element HUD layout throughput | `8.26M layouts/s` (`12.10 ms` / 100k) | MEASURED | Apple Silicon laptop class, `-O` build |

## Code walk-through

Safe rect, hybrid camera FOV, and 9-anchor HUD placement in `AdaptiveLayout.swift`:

```swift
public static func safeRect(screen: Size2D, insets: EdgeInsets) -> Rect2D {
    let clampedLeft = min(insets.left, max(0, screen.width))
    let clampedTop = min(insets.top, max(0, screen.height))
    let w = max(0, screen.width - insets.left - insets.right)
    let h = max(0, screen.height - insets.top - insets.bottom)
    return Rect2D(x: clampedLeft, y: clampedTop, width: w, height: h)
}

public static func adaptedFOV(
    referenceVerticalFOVDeg: Double,
    referenceAspect: Double,
    actualAspect: Double,
    mode: FOVAdaptMode = .hybridMinHorizontal
) -> CameraFOV {
    let refVRad = referenceVerticalFOVDeg * Double.pi / 180.0
    let refTanHalfV = tan(refVRad * 0.5)
    let refTanHalfH = refTanHalfV * referenceAspect
    let safeAspect = max(1e-4, actualAspect)

    let tanHalfV: Double
    let tanHalfH: Double
    switch mode {
    case .fixedVertical:
        tanHalfV = refTanHalfV; tanHalfH = refTanHalfV * safeAspect
    case .fixedHorizontal:
        tanHalfH = refTanHalfH; tanHalfV = refTanHalfH / safeAspect
    case .hybridMinHorizontal:
        if safeAspect >= referenceAspect {
            tanHalfV = refTanHalfV; tanHalfH = refTanHalfV * safeAspect
        } else {
            tanHalfH = refTanHalfH; tanHalfV = refTanHalfH / safeAspect
        }
    }
    return CameraFOV(
        verticalDeg: 2.0 * atan(tanHalfV) * 180.0 / Double.pi,
        horizontalDeg: 2.0 * atan(tanHalfH) * 180.0 / Double.pi
    )
}
```

- All math operates in logical points (independent of 2x/3x Retina pixel scale) so HUD dimensions remain physically consistent across iPhone SE, Pro Max, and iPad.
- `adaptedFOV` uses tangent half-angle ratios (`tan(FOV/2)`) rather than naive linear angle scaling (`vFOV * aspect`), which diverges badly above 60 deg.
- Separating `HUDElementSpec` from `PlacedHUDElement` lets unit tests run headless layout audits across every device profile in CI without launching a simulator.

## Pitfalls

1. **Using fixed-horizontal FOV on 19.5:9 phones.** Locking horizontal FOV to `91.5 deg` shrinks vertical FOV from `60.0 deg` to `50.9 deg` on modern iPhones, cropping overhead enemies and jump ceilings. Use `.hybridMinHorizontal` instead.
2. **Scaling FOV angles linearly instead of tangents.** Writing `hFOV = vFOV * aspect` gives `106.7 deg` instead of the true `91.5 deg` at `60 deg` vertical `16:9`, breaking world-to-screen HUD markers.
3. **Hardcoding a single landscape notch side.** Players flip phones between left-hand and right-hand landscape; always read live safe-area insets on rotation instead of assuming `left = 59 pt`.
4. **Skipping 44 pt hit-target checks on scaled HUD art.** A pause icon that looks fine on a 1024 pt iPad shrinks below `36 pt` if scaled proportionally onto an iPhone SE, causing frustrating missed taps. Keep interactive hit boxes at `>= 44 pt` even if the drawn glyph is smaller.
5. **Rendering the 3D world only inside the safe rect.** The background gameplay canvas should fill the full screen (behind the island and home bar), while ONLY interactive controls and critical HUD text sit inside `safeRect`.

## How we test it

Compile and run the 12 deterministic checks in `main.swift`, then optionally regenerate the 3-device diagram:

```bash
swiftc -O -swift-version 5 AdaptiveLayout.swift main.swift -o /tmp/t_layout && /tmp/t_layout && rm -f /tmp/t_layout
python3 -B render.py
```

The checks verify safe-rect inset shrinking, all 9 HUD anchors staying inside safe bounds with zero overlaps across 4 device classes (iPhone SE, 19.5:9 portrait, 19.5:9 landscape, 4:3 iPad), symmetric landscape notch flipping, exact 16:9 aspect-fit bar areas, gapless 16:9 aspect-fill coverage, hybrid vs fixed-vertical FOV math, 44 pt interactive hit-target validation, overlap collision detection, oversized inset clamping to zero, asymmetric safe-center alignment, and deterministic layout replay.

## Try this

1. Add a Split-View iPad multitasking profile (`507 x 768 pt`, `insets 24 / 0 / 20 / 0`) and run `detectOverlaps` against the landscape HUD specs to see which bars collide first when width halves.
2. Switch `adaptedFOV` from `.hybridMinHorizontal` to `.fixedVertical` on `4:3` iPad (`aspect = 1.333`) and measure how many horizontal degrees of battlefield visibility disappear (`91.5 deg` down to `75.2 deg`).
3. Extend `HUDElementSpec` with a `minSpacing` margin and update `detectOverlaps` to catch controls placed closer than `8 pt` apart so fat-finger adjacent taps are caught automatically in tests.
