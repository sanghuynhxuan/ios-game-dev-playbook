# Spatial Audio 3D Panning

![3D spatial audio rolloff, panning, and directional cone](media/spatial-audio.png)

## What it is

A pure-Swift (`Foundation` + `simd`, zero `AVFoundation`) 3D spatial audio math engine that turns world-space sound emitters and a moving 3D listener into stereo left/right gains, clamped Doppler pitch ratios, and a voice-culled active mix list. It implements listener-local orthonormal basis projection, three standard distance rolloff models (inverse-clamped, linear, and exponential), constant-power stereo panning (`L^2 + R^2 == 1`) with optional near-field mono spread, directional sound cones, Mach-1-safe Doppler pitch shifting clamped to `[0.5, 2.0]`, and a priority + loudness voice culler for mobile CPU voice budgets.

## When to use / when not

Use this engine when you run a custom DSP mixer, want deterministic headless unit tests for 3D audio culling and panning rules, or need predictable cross-platform math before feeding gain/pitch parameters into `AVAudioPlayerNode` or Metal/audio game loops. Voice culling upstream also saves significant mobile CPU by never allocating audio nodes for distant or quiet voices.

Do not use simple stereo constant-power panning alone if your game requires full headphone binaural HRTF vertical elevation cues (above vs below the player's head); for true binaural spatialization on AirPods and headphones, pair this voice culler with `AVAudioEnvironmentNode` set to `.HRTFHQ` or Apple PHASE.

## How it works

1. **Listener-local coordinates:** Build a right-handed orthonormal basis from normalized `forward` and `up`: `right = normalize(cross(forward, up))`, `trueUp = cross(right, forward)`. Project `delta = source.pos - listener.pos` onto `(right, trueUp, forward)` so `+X` is always the listener's right ear and `+Z` is directly ahead regardless of camera rotation.
2. **Distance attenuation:** Clamp `d` to `[refDistance, maxDistance]`:
   - *Inverse-clamped:* `ref / (ref + rolloff * (d - ref))`. Clamps to `1.0` inside `refDistance`, halves to `0.5` at `2 * refDistance`.
   - *Linear:* `1 - rolloff * (d - ref) / (max - ref)`. Reaches exact `0.0` at `maxDistance`.
   - *Exponential:* `(d / ref)^(-rolloff)`. Smooth power-law decay.
3. **Constant-power panning + near-field mono spread:** Horizontal pan `p = localX / hypot(localX, localZ)` in `[-1, 1]`. When `dist < monoSpreadRadius`, scale `p *= dist / monoSpreadRadius` so sounds passing right through the camera never snap violently between ears. Map `theta = (p + 1) * pi / 4` to `L = cos(theta)`, `R = sin(theta)`, guaranteeing `L^2 + R^2 == 1.0`.
4. **Directional cone:** Measure angle `alpha` between emitter aim vector and `normalize(listener.pos - source.pos)`. Return `1.0` inside `innerAngle / 2`, `outerGain` outside `outerAngle / 2`, and linearly interpolate in between.
5. **Clamped Doppler pitch:** Project velocities onto `dir = normalize(source.pos - listener.pos)`. With speed of sound `c = 343 m/s`, `ratio = (c + vL) / (c + vS)`. Guard `denom <= 1e-4` before division and clamp to `[0.5, 2.0]` so supersonic approach (`vS <= -c`) never produces `Inf` or `NaN`.
6. **Voice culling:** Drop voices with `effectiveGain < audibleThreshold`, sort by `(priority DESC, effectiveGain DESC, id ASC)`, and keep top `maxVoices`.

| Parameter or Metric | Value | Kind | Notes |
|---|---|---|---|
| `refDistance` / `maxDistance` | `2.0 m` / `30.0 m` | GUESS | Starting human-scale combat audio range |
| `monoSpreadRadius` | `1.0 m` | GUESS | Softens hard ear snaps inside 1 m of camera |
| `speedOfSound` / Doppler clamp | `343 m/s`, `[0.5x, 2.0x]` | GUESS | Standard air speed; 1-octave clamp avoids harsh pitch artifacts |
| Mobile active voice cap (`maxVoices`) | `16` (`threshold 0.005`) | GUESS | Typical mobile SFX voice budget before DSP overload |
| Ahead / Right / Left constant-power pan | `(0.707, 0.707)` / `(0, 1)` / `(1, 0)` | MEASURED | `L^2 + R^2 == 1.0` across full `-180..+180 deg` sweep |
| Inverse rolloff at `2 m` / `4 m` / `16 m` | `1.000` / `0.500` / `0.125` | MEASURED | Halves cleanly at `2 * refDistance` |
| Linear rolloff at `2 m` / `16 m` / `30 m` | `1.000` / `0.500` / `0.000` | MEASURED | Exact `0.0` cutoff at `maxDistance` |
| Doppler at `+/-34.3 m/s` (0.1 Mach) | `1.1111x` / `0.9091x` | MEASURED | Mach 1 and Mach 1.46 clamp cleanly to `2.0x` (0 NaN/Inf) |
| Cull 64 3D voices -> top 16 (1000 frames) | `0.012 ms/frame` (`11.65 ms` total) | MEASURED | Apple Silicon laptop class, `-O` build with cones + Doppler |

## Code walk-through

Constant-power panning and Mach-1-safe Doppler pitch live in `SpatialAudio3D.swift`:

```swift
public func constantPowerPan(_ pan: Float) -> (left: Float, right: Float) {
    let p = min(max(pan, -1.0), 1.0)
    let theta = (p + 1.0) * (Float.pi * 0.25)
    return (cos(theta), sin(theta))
}

public func dopplerPitch(
    listenerPosition: SIMD3<Float>, listenerVelocity: SIMD3<Float>,
    sourcePosition: SIMD3<Float>, sourceVelocity: SIMD3<Float>
) -> Float {
    let delta = sourcePosition - listenerPosition
    let dist = simd_length(delta)
    if dist <= 1e-6 || dopplerFactor <= 0.0 { return 1.0 }

    let dir = delta / dist
    let vL = simd_dot(listenerVelocity, dir) * dopplerFactor
    let vS = simd_dot(sourceVelocity, dir) * dopplerFactor
    let numer = speedOfSound + vL
    let denom = speedOfSound + vS

    if numer <= 0.0 { return minDopplerPitch }
    if denom <= 1e-4 { return maxDopplerPitch }

    let raw = numer / denom
    if !raw.isFinite { return maxDopplerPitch }
    return min(max(raw, minDopplerPitch), maxDopplerPitch)
}
```

Checking `denom <= 1e-4` before dividing prevents division by zero when a fast projectile approaches at Mach 1 (`vS = -343 m/s`), and checking `numer <= 0` handles extreme listener recession cleanly.

## Pitfalls

1. **Forgetting to clamp Doppler pitch at Mach 1.** A teleporting camera or fast missile can produce huge frame-to-frame velocity (`dx / dt`), making `c + vS <= 0` and injecting `NaN`, `Inf`, or negative playback rates into the audio engine. Always guard the denominator and clamp pitch to `[0.5, 2.0]` (and cap input velocities on camera teleports).
2. **Hard-panning sounds right next to the listener.** Without near-field mono spread, a pickup or melee swing `5 cm` to the left of the camera jumps instantly from `100% L` to `100% R` when the player turns slightly, which feels jarring on headphones. Set `monoSpreadRadius` to `0.5` to `1.5 m` for close emitters.
3. **Using inverse rolloff without voice culling.** Inverse distance attenuation asymptotically approaches zero (`0.06` at `32 m`) but never reaches exact `0.0`. Without a culler or `audibleThreshold`, 200 distant torches stay active and burn mobile DSP budget.
4. **Crossing `up` and `forward` in the wrong order.** Swapping `cross(forward, up)` to `cross(up, forward)` inverts left and right ears for every sound in the world. Always unit-test a known right-hand source (`+X` when facing `-Z`) and a rotated listener (`+Z` when facing `+X`).
5. **Passing unnormalized or parallel `forward`/`up` vectors.** Looking straight up (`forward == up`) makes `cross(forward, up) == (0, 0, 0)`, producing `NaN` on normalization. Guard `length <= 1e-6` with a deterministic fallback axis.

## How we test it

Compile and run all 13 checks plus the 64-voice culling micro-benchmark:

```bash
swiftc -O -swift-version 5 SpatialAudio3D.swift main.swift -o /tmp/t_spatial && /tmp/t_spatial && rm -f /tmp/t_spatial
```

Regenerate the rolloff, azimuth panning, and polar cone figure from live Swift `--dump` output:

```bash
python3 -B render.py
```

The test suite verifies equal `0.7071` L/R gains ahead, right-ear and mirrored left-ear constant-power panning (`L^2 + R^2 == 1`), rotated listener basis projection, near-field mono spread narrowing, inverse-clamped halving at `2 * refDistance`, linear cutoff at `maxDistance`, exponential power-law scaling, directional cone inner/mid/outer gains, approaching vs receding Doppler shift, Mach-1 and supersonic clamp safety without NaN/Inf, priority + loudness voice culling, and strict determinism across 50 randomized 3D sources.

## Try this

1. **Add stereo width attenuation behind the head (back-of-head low-pass proxy):** Use `local.z < 0` in `evaluate(source:listener:)` to compute a subtle `rearDamping` factor (for example, `0.85` at `180 deg` behind the listener) and verify that ahead vs behind sounds become distinguishable in both tests and the polar plot.
2. **Test camera teleport Doppler protection:** Compute listener velocity from `(newPos - oldPos) / dt` during a 50-meter teleport over `dt = 1/60 s` (`3000 m/s`), confirm `dopplerPitch` clamps cleanly without `NaN`, and add a velocity cap (`maxSpeed = 100 m/s`) to eliminate artificial teleport pitch chirps.
3. **Add voice stealing hysteresis:** Extend `cullVoices` to accept `currentlyPlayingIDs: Set<String>` and give active voices a small `+0.05` effective-gain bonus so two distant enemies at nearly equal distance do not rapidly cut each other off every frame.
