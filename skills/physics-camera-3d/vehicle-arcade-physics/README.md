# Arcade Vehicle Physics (Grip, Drift and Boost)

![Arcade Vehicle Physics: Grip vs Drift Turn and Timed Boost](media/vehicle.png)

## What it is

A dependency-free Swift (`simd`) arcade kart and car controller operating on a 2D/XZ ground plane. Rather than simulating Pacejka tire curves and suspension struts, it decomposes world velocity into local forward and lateral axes each step and pairs a torque-falloff acceleration curve, speed-sensitive steering, exponential lateral grip damping, a locked-direction drift state machine with slip-angle boost charging, and gentle counter-steer traction assist.

## When to use / when not

**Use it when:**
- Building arcade kart racers, top-down combat cars, hover-buggies, or open-world vehicles where responsive cornering, deliberate drifting, and snappy boost bursts matter more than real-world tire thermodynamics.
- You want a handful of intuitive, decoupled tuning knobs (`baseTopSpeed`, `gripLateralDamping`, `driftLateralDamping`, `slipThresholdRad`, `boostTopSpeed`) that designers can adjust without breaking stability.
- You need deterministic, frame-rate-stable physics running in ~100 nanoseconds per vehicle per frame.

**Do not use it when:**
- Building a motorsport simulator that requires per-wheel weight transfer, camber/caster alignment, ABS lockup, or multi-surface Pacejka tire models.
- Your vehicles must drive over steep 3D banked ramps, loops, or suspension jumps (extend this by projecting `forward`/`right` onto the ground contact normal and integrating a 3D vertical spring-damper).

## How it works

### 1. Local velocity decomposition and acceleration curve

Each step projects world velocity onto the car's heading frame `(forward, right)` to extract `vFwd` and `vLat`:
- **Acceleration:** Applies `accelForce * throttle * (1 - (vFwd / activeTopSpeed)^1.6)` so launch off the line feels punchy while smoothly asymptoting to `baseTopSpeed` (`28.0 m/s`, reaching `27.92 m/s` monotonically in `6 s` with zero overshoot).
- **Braking vs reverse:** Pressing brake while moving forward decelerates at `brakeDecel` (`26.0 m/s^2`) down to `0.0000 m/s` and will not accidentally snap into reverse unless `allowReverse` is enabled at standstill.
- **Speed-sensitive steering:** Scales `maxSteerRate` linearly from `1.0` at low speed down to `highSpeedSteerFactor` (`0.42`) at top speed, with a low-speed fade-in (`min(1, |vFwd| / 2.5)`) so parked cars never spin in place. Measuring steady-state turn radius yields `4.71 m` at `8 m/s` vs `27.55 m` at `26 m/s`.

### 2. Grip vs drift lateral damping and slip angle

When the heading rotates by `dHeading = yawRate * dt`, the existing world velocity rotates into the new car frame:
`newVFwd = vFwd * cos(dHeading) + vLat * sin(dHeading)`
`newVLat = -vFwd * sin(dHeading) + vLat * cos(dHeading)`

- **Normal grip mode:** Multiplies `newVLat` by `exp(-gripLateralDamping * dt)` (`11.5 1/s`). Even under full-lock steering at `24 m/s`, peak slip angle stays tightly planted at `3.45 deg`.
- **Drift mode:** Holding drift above `driftEntryMinSpeed` (`10 m/s`) while steering locks `driftDirection`, adds inward `driftYawBias` (`0.38 rad/s`), and drops lateral damping to `driftLateralDamping` (`2.65 1/s`). The car holds a sustained sideways slide (peaking at `44.30 deg`, staying `> 15 deg` for `108/120` frames) while preserving cornering speed.

### 3. Boost meter charging, release burst, and traction assist

- **Slip-gated charging:** `driftMeter` (`0..1`) only charges while `isDrifting` AND `|slipAngleRad| >= slipThresholdRad` (`0.18 rad` = `10.3 deg`). Holding drift on a straightaway produces `0.00` charge.
- **Timed boost release:** Releasing drift when `driftMeter >= boostMinCharge` (`0.30`) activates `boostTimer = boostDuration * driftMeter`, raises the speed cap to `boostTopSpeed` (`36.0 m/s`), and fires `boostImpulseAccel` (`24 m/s^2`), pushing speed cleanly above `baseTopSpeed` before bleeding smoothly back down after the boost expires.
- **Traction assist:** When not drifting and involuntary slip exceeds `0.05 rad`, a gentle counter-yaw + extra lateral damping settles an injected oversteer impulse in `0.100 s` vs `0.167 s` with assist disabled.

| Parameter / Metric | Value | Kind | Notes |
| --- | --- | --- | --- |
| `baseTopSpeed` / `boostTopSpeed` | `28.0` / `36.0 m/s` | GUESS | Arcade kart cruise vs post-drift burst cap |
| `gripLateralDamping` / `driftLateralDamping` | `11.5` / `2.65 1/s` | GUESS | Exponential lateral velocity decay rate |
| `highSpeedSteerFactor` / `driftYawBias` | `0.42` / `0.38 rad/s` | GUESS | High-speed turn widening and inward drift nose bias |
| `slipThresholdRad` / `boostMinCharge` | `0.18 rad` (`10.3 deg`) / `0.30` | GUESS | Minimum slide angle to charge boost and release threshold |
| Turn radius (`8 m/s` vs `26 m/s`) | `4.71 m` vs `27.55 m` | MEASURED | Confirms speed-sensitive widening (`5.8x` wider) |
| Peak slip angle (grip vs drift) | `3.45 deg` vs `44.30 deg` | MEASURED | Full-lock turn at `24 m/s` over `2.0 s` |
| Oversteer recovery (assist on vs off) | `0.100 s` vs `0.167 s` | MEASURED | Time to settle `(20, 10) m/s` lateral kick to `< 2.3 deg` |
| Frame-rate drift (`60 Hz` vs `120 Hz`, `3 s`) | `posDiff = 0.887 m`, `spdDiff = 0.000 m/s` | MEASURED | Full drift + boost sequence with exponential damping |
| Throughput (200k simulation steps) | `99.6 ns/step` | MEASURED | Single-threaded Swift `-O`, Apple Silicon laptop class |

## Code walk-through

The heading rotation, exponential lateral grip/drift damping, and slip-gated boost meter in `ArcadeVehicle.swift`:

```swift
let yawBlend = 1.0 - exp(-14.0 * dt)
s.yawRate += (targetYawRate - s.yawRate) * yawBlend
let dHeading = s.yawRate * dt
s.heading += dHeading

// Rotate world velocity into the new heading frame so turning naturally creates slip
let cosD = cos(dHeading)
let sinD = sin(dHeading)
let newVFwd = vFwd * cosD + vLat * sinD
var newVLat = -vFwd * sinD + vLat * cosD

// Exponential lateral damping keeps grip and drift feel consistent across frame rates
var latDamp = s.isDrifting ? config.driftLateralDamping : config.gripLateralDamping
if !s.isDrifting && config.tractionAssistStrength > 0 {
    latDamp += config.tractionAssistStrength * 0.65
}
newVLat *= exp(-latDamp * dt)

var finalVFwd = newVFwd
if s.isDrifting {
    finalVFwd = max(finalVFwd, speed * 0.72) * exp(-0.08 * dt)
}

s.velocity = s.forwardVector * finalVFwd + s.rightVector * newVLat
s.position += s.velocity * dt

let finalSpeed = simd_length(s.velocity)
s.slipAngleRad = finalSpeed > 1.0 ? atan2(newVLat, max(abs(finalVFwd), 0.1)) : 0.0

if s.isDrifting && abs(s.slipAngleRad) >= config.slipThresholdRad {
    let excessSlip = min(1.0, (abs(s.slipAngleRad) - config.slipThresholdRad) / 0.35 + 0.35)
    s.driftMeter = min(1.0, s.driftMeter + config.boostChargeRate * excessSlip * dt)
} else if !s.isDrifting {
    s.driftMeter = 0
}
```

Using `exp(-k * dt)` instead of linear `(1 - k * dt)` guarantees lateral grip never overshoots or flips sign on a lag spike and keeps `60 Hz` and `120 Hz` speed curves tightly matched.

## Pitfalls

- **Linear damping instability (`vLat *= (1 - k * dt)`):** At `k = 11.5`, a single `100 ms` frame hitch makes `1 - 1.15 = -0.15`, violently inverting sideways velocity and making the car fish-tail. Always use `exp(-k * dt)`.
- **Unintentional drift dropout mid-corner:** During a steep drift, projecting velocity onto the rotated nose reduces `vFwd` even while total `speed` is high. Checking `vFwd >= driftEntryMinSpeed` every frame drops the player out of drift early and wastes the boost charge. Use hysteresis (enter on `vFwd >= entrySpeed`, stay drifting while total `speed >= 0.6 * entrySpeed`).
- **Hard-clamping speed back to `baseTopSpeed` when boost ends:** Snapping immediately from `36 m/s` to `28 m/s` on the frame `boostTimer` hits zero feels like hitting an invisible wall. Bleed excess speed smoothly with `baseTopSpeed + excess * exp(-1.8 * dt)`.
- **Allowing steering rotation at zero speed:** Without `lowSpeedFade`, holding steer while parked spins the kart like a turret. Fade yaw authority smoothly from `0` to `2.5 m/s`.
- **Charging boost without checking slip angle:** Rewarding `driftHeld == true` on a straightaway lets players farm infinite boost without turning. Gate charging strictly on `abs(slipAngleRad) >= slipThresholdRad`.

## How we test it

Compile and run the standalone Swift test suite:

```bash
swiftc -O -swift-version 5 ArcadeVehicle.swift main.swift -o /tmp/t_vehicle && /tmp/t_vehicle && rm -f /tmp/t_vehicle
```

To regenerate the hairpin trajectories and telemetry chart from the compiled Swift `--dump` output:

```bash
python3 -B render.py
```

The test harness runs 12 distinct `check(...)` assertions verifying: smooth monotonic acceleration to `baseTopSpeed`, clean braking without accidental reverse, speed-sensitive turn radius widening, tight slip angles under normal grip, sustained drift slip angle, zero boost charge when drifting straight, full boost meter charging above threshold, post-drift speed boost exceeding `baseTopSpeed`, faster oversteer recovery with traction assist, zero stationary spin, `60 Hz` vs `120 Hz` stability, and bit-identical replay determinism plus 200k-step throughput.

## Try this

1. **Add two-tier mini-turbo / super-turbo boost:** Split `driftMeter` into tier 1 (`0.30..0.75`, `+5 m/s` for `0.9 s`) and tier 2 (`>= 0.75`, `+8 m/s` for `1.5 s`), then re-run `python3 -B render.py` to see the longer boost plateau on the telemetry panel.
2. **Tune an icy surface preset:** Create a copy of `VehicleConfig` with `gripLateralDamping = 3.0`, `driftLateralDamping = 0.8`, and `tractionAssistStrength = 1.0`, and compare the grip turn slip angle in check #4 against asphalt (`3.45 deg`).
3. **Test mid-drift counter-steering:** In `runHairpinScenario`, set `steer = -0.5` halfway through the drift (`t = 0.95..1.50 s`) while keeping `driftHeld = true`, re-render `media/vehicle.png`, and inspect how the kart widens its drift arc while still charging the boost meter.
