# Utility AI

## What it is
Utility AI scores every possible action from 0 to 1 using the current situation and picks the best one. Each action is built from "considerations" (health, distance, ammo) passed through response curves, so behaviour changes smoothly with the world instead of flipping at hard thresholds. A small hysteresis layer stops the agent from flip-flopping when two scores are close.

![curves and flip-flop timeline](media/utility.png)

Top: five response curves. Bottom: the same noisy input hovering at the crossover of two actions. Without hysteresis the chosen action (colour strip) changes 162 times in 30 s; with momentum and a minimum commit time it changes 0 times.

## When to use / when not
Use it when the choice is a trade-off: survival sims, RTS workers, companions, shopkeepers, anything where "how much" matters more than a strict priority order.

Do not use it when a strict priority list is clearer (a [behavior tree](../behavior-tree/) reads better for scripted sequences), or when you need designers to reason about exact conditions. A common mix: utility picks the goal, a behavior tree executes it.

## How it works
1. Each consideration reads an input and normalises it to 0..1 (you do this: `health / maxHealth`, `distance / sightRange`).
2. A response curve maps it to a score: linear, power (`x^p`), inverse (`1 - x^p`), logistic (S shape).
3. An action's score is the product of its consideration scores, times a weight. A zero consideration vetoes the action.
4. Compensation: a product of n numbers shrinks as n grows, so we lift it: `s += (1 - s) * (1 - 1/n) * s`. Two considerations of 0.5 give 0.3125 instead of 0.25; one consideration is unchanged.
5. Pick the highest score (ties go to the lowest index, so it is deterministic). Optionally `chooseWeightedTop(k)` picks randomly among the best k, weighted by score, for variety.
6. Hysteresis: the running action's score is multiplied by `1 + momentum`, and no switch is allowed within `minCommit` seconds of the previous one.

Cost: O(actions x considerations) per decision; evaluate at 2 to 10 Hz rather than every frame.

Tuning (starting guesses, tune by watching the switch count):

| Parameter | Start | Effect |
|---|---|---|
| momentum | 0.15 to 0.25 | must exceed the typical score noise ratio; our test uses +-4% input noise and 0.25 |
| minCommit | 0.5 to 1.0 s | hard floor on switching; too long makes the agent sluggish |
| action weight | 1 (0.25 for idle/wander, 2 for emergencies) | multiplies the final score |
| curve exponent | 2 to ignore small values (early game: low urgency), 0.5 to react early | |
| decision rate | 5 Hz | cheaper and also reduces jitter |

## Code walk-through
Files: `UtilityAI.swift` (curves, actions, brain, example survivor), `main.swift` (tests, `--dump`).

The score with veto and compensation:
```swift
for c in considerations { s *= c.curve.eval(c.input(ctx)); if s == 0 { return 0 } }
let mod = 1 - 1 / n
s += (1 - s) * mod * s
return s * weight
```
Hysteresis in the brain:
```swift
if current >= 0 { s[current] *= 1 + momentum }
...
if best != current && time - lastSwitch >= minCommit { current = best; lastSwitch = time; switches += 1 }
```
The context type `C` is yours; the example uses a `Survivor` struct with health, enemyDist and ammo.

## Pitfalls
- Unnormalised inputs (raw metres) make curves meaningless. Always map to 0..1 first.
- Flip-flopping at a crossover: use momentum, minimum commit, or both. Without them agents jitter between actions every decision.
- Too many considerations multiplied together drive every score towards 0 (hence compensation). Keep 2 to 4 per action.
- Using only a max and ignoring weights: an emergency action (flee) needs a weight or a curve that reaches 1 so it beats everything.
- Randomness without a seed breaks replays and tests. Pass an RNG.
- Score ties from floats: do not compare with `==` for a switch. Our tie rule is "lowest index wins", which is stable.
- Momentum that is too strong locks the agent into a bad action. Test an emergency while an action is running.

## How we test it
10 groups, prints `all checks PASS`:
- curves (values, saturation, clamping); zero consideration veto; compensation (0.5 x 0.5 lifted above 0.25, single unchanged); weight scaling;
- survivor picks shoot / heal / flee / wander in four hand-made situations;
- hysteresis: with no hysteresis over 100 switches in 60 s of noisy input, momentum alone cuts it by 3x, momentum plus commit time keeps it under 40;
- a real change still gets through after the commit time; no switch before it; ties deterministic; top-k picking is seeded and limited to the best k.

Run:
```
swiftc -O UtilityAI.swift main.swift -o /tmp/uai && /tmp/uai
python3 render.py      # writes media/utility.png
```

## Try this
1. Set momentum to 0.05 and minCommit to 0 and count switches with noise 0.04, 0.1 and 0.2.
2. Add an "eat" action with a logistic hunger curve and make it beat "shoot" only when hunger passes 0.8.
3. Switch the picker to `chooseWeightedTop(k: 2)` and look at how often the second best action is chosen.
