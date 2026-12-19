# difficulty-director

## What it is

A dynamic difficulty system that watches how the player did in the last few encounters and nudges a single **level** scalar (1.0 is the designed baseline) so stress stays near a target. It has rubber banding limits (hard rails, small steps, a dead zone) and a firm rule: **difficulty may only change things the player can see and understand** (how many enemies, how long the breather is, how often heals drop). Damage, hit chance and aim are constants in the type system.

![level and stress](media/director.png)

Left: level per encounter for a novice, an average and an expert simulated player. Right: their smoothed stress. The novice and average players settle where stress is about 0.5; the expert hits the 1.3 cap and still finds the game easy (0.37), which is the honest outcome: offer a harder mode instead of cheating.

## When to use / when not

Use for action, shooter, platformer and roguelike games with waves or rooms where run to run skill differences are large, and for onboarding where early frustration loses players.

Do not use where fairness or ranking matters (leaderboards, daily challenges: everyone must face the same game), or in puzzle games (adjust hints instead). Always offer a visible difficulty setting as well; the director works inside the chosen mode.

## How it works

After each finished encounter:

1. **Stress** of the encounter = HP fraction lost, or at least 0.9 if the player died.
2. **Smoothed stress** = mean over the last 5 encounters.
3. `error = target (0.5) - smoothed`. Positive means too easy.
4. If `|error| < 0.08` (dead zone) do nothing. Otherwise `step = 0.5 * error`.
5. **Rubber band**: after 3 deaths in a row, force at least `-0.05`.
6. Clamp the step to `+0.03` (hardening is slow) and `-0.05` (easing is quicker), clamp the level to 0.7 to 1.3.
7. Apply only to the **next** encounter, never mid fight.

| Parameter | Start | Why |
|---|---|---|
| Target stress | 0.5 | Half the health bar lost is exciting, not punishing |
| Window | 5 encounters | Smooth, still reacts within a minute or two |
| Dead zone | 0.08 | Prevents constant tiny changes |
| Step up / down | 0.03 / 0.05 | Players forgive a game that eases faster than it hardens |
| Rails | 0.7 to 1.3 | Design stays recognizable, balance holds |
| Heal drop chance | `0.2 / level`, max 0.5 | Visible, explainable |

All values are starting guesses. The simulated player in the tests (`stress = 0.35 + 0.9 (level - 1) + 0.6 (0.5 - skill) + noise`) is a toy, so do not tune numbers on it: log real stress per encounter in playtests and fit your own.

Measured in the sim (150 encounters, seed 7): novice settles at 0.92 (equilibrium 0.93), average at 1.17 (equilibrium 1.17), expert pinned at 1.30; maximum step up 0.03, down 0.05.

## Code walk-through

```swift
mutating func encounterFinished(_ r: EncounterResult) -> Double {
    window.append(r); if window.count > windowSize { window.removeFirst() }
    deathStreak = r.died ? deathStreak + 1 : 0
    let error = targetStress - smoothedStress
    var step = abs(error) < deadZone ? 0 : gain * error
    if deathStreak >= 3 { step = min(step, -0.05) }
    step = min(maxStepUp, max(-maxStepDown, step))
    level = min(maxLevel, max(minLevel, level + step))
    return level
}
struct Knobs {                                       // the only levers
    let spawnMultiplier: Double, breatherSeconds: Double, healthDropChance: Double
    let enemyDamageMultiplier = 1.0
    let playerHitChance = 1.0
}
```

`Knobs` is derived from `level` and the two constants cannot change, so a code review sees immediately if someone tries to add hidden aim assist.

## Pitfalls

1. **Hidden cheating.** Secretly reducing enemy damage or boosting hit chance is found by players (and by streamers) and ends trust. Change counts and pacing, not rules.
2. **Changing mid encounter.** The player sees enemies suddenly weaker. Apply between encounters.
3. **Oscillation.** Gain too high, no dead zone, window of 1: the level flips every fight. Keep the smoothing and dead zone.
4. **Punishing success.** If a good player is held back by a ceiling that is too low, or a bad one is carried forever, they notice. Expose the rails and let experts pick a harder preset.
5. **Death spiral protection that never recovers.** After easing, the game must climb back (tested: 30 easy wins raise the level again).
6. **Training the director.** Some players learn to die on purpose to get easy mode. Do not ease on deaths alone, use stress over a window plus the streak rule, and cap the benefit.
7. **No telemetry.** Without logging level and stress per encounter you cannot tell if the director helps. Log them.

## How we test it

15 checks: each simulated player type settles within 0.08 of its analytic equilibrium, better players end up harder, rails never exceeded, the expert stays capped (no runaway), average stress near target, step size limits, five deaths in a row ease at least 0.15, recovery upward after easy wins, no change when stress is on target, knob constants, hard and easy level knob values, determinism.

```
swiftc -O Director.swift main.swift -o /tmp/director && /tmp/director
/tmp/director dump /tmp/ddata && python3 render.py /tmp/ddata media/director.png
```

## Try this

1. Set the window to 1 and the dead zone to 0, rerun, and measure how often the level changes direction. Compare with the defaults.
2. Add a "boss encounter" that ignores the director (fixed level 1.0) and test that its result still feeds the window.
3. Add a visible setting "Adaptive difficulty: on/off". With it off, assert the level stays 1.0 for 100 encounters of any results.
