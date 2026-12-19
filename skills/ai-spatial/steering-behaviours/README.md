# Steering behaviours

## What it is
Steering behaviours are small functions that each return an acceleration: seek, flee, arrive, wander, separation, alignment, cohesion and obstacle avoidance. You add a few of them up each frame, clamp the result, and integrate. Simple local rules give lifelike crowds and flocks with no scripting and no pathfinding.

![flock simulation](media/flock.gif)

70 agents with separation, alignment, cohesion, a little wander, soft world walls and three circular obstacles. They split into sub-flocks, turn together and flow around the grey discs.

## When to use / when not
Use it for local movement: flocking birds or fish, crowds that do not bump into each other, chasers that curve in smoothly, units that slow down as they arrive.

Do not use it as the only navigation: steering has no map knowledge, so agents get stuck in dead ends. Combine it with a route from [A*](../pathfinding-astar/) or a [flow field](../flow-field/) and let steering handle the last metres and the neighbours. Do not use it where you need exact, repeatable grid movement (roguelikes, tactics games).

## How it works
Every behaviour returns `(desiredVelocity - currentVelocity) / reaction`, which is an acceleration that would fix the velocity error in `reaction` seconds. Then:

1. Combine the behaviour outputs (see below).
2. Truncate to `maxForce`.
3. `vel += force * dt`, clamp to `maxSpeed`, `pos += vel * dt`.

| Behaviour | Desired velocity |
|---|---|
| seek | full speed toward the target |
| flee | full speed away (optionally only inside a panic radius) |
| arrive | seek with speed `maxSpeed * min(1, dist / slowRadius)`, zero inside `stopRadius` |
| wander | seek a point on a small circle ahead whose angle jitters randomly |
| separation | away from neighbours closer than `radius`, weighted 1/d |
| alignment | the average neighbour velocity |
| cohesion | seek the neighbour centroid |
| obstacle avoidance | sideways push when a look-ahead segment hits an inflated circle, plus braking when close |

Combining: a plain weighted sum is simple, but one big force can starve the others. This sample uses two tiers:
- tier 1, priority order with a shared budget (`accumulate`): obstacle avoidance, then world boundary, then the whole flocking mix;
- tier 2, a weighted sum of separation, alignment, cohesion and wander, each truncated to `maxForce` first.

Starting guesses (all of these are values I picked and tuned by eye, not constants of nature):

| Parameter | Value | Effect |
|---|---|---|
| `maxSpeed` | 12 units/s | cruising speed |
| `maxForce` | 40 units/s^2 | agility: reaches full speed in 0.3 s |
| `reaction` | 0.25 s | smaller is snappier but twitchier; 1.0 makes arrive overshoot |
| neighbour radius | 10 (about 3x agent spacing) | bigger gives larger coherent groups |
| separation radius | 3.5 | personal space |
| weights sep / ali / coh / wander | 1.8 / 1.0 / 0.9 / 0.3 | more separation = looser flock |
| look-ahead | 14 units at full speed, scaled by speed | must exceed the stopping and turning distance |
| wander circle distance / radius / jitter | 4 / 2 / 0.5 rad per step | bigger radius = wilder turns |

Complexity: each agent scans neighbours: O(n^2) naive, O(n * k) with a [spatial hash grid](../spatial-hash-grid/) (k neighbours in range). Naive is fine up to a few hundred agents.

## Code walk-through
Files: `Steering.swift` (behaviours, flock step), `main.swift` (tests, `--dump` for the GIF).

The shared helper that all behaviours go through:
```swift
@inline(__always) func steer(_ a: Agent, desired: Vec2) -> Vec2 { (desired - a.vel) / a.reaction }
```
Arrive is seek with a distance-scaled speed; because the speed target shrinks linearly with distance, the system is critically damped (no overshoot):
```swift
let speed = a.maxSpeed * min(1, dist / slowRadius)
return steer(a, desired: normalized(to) * speed)
```
Obstacle avoidance projects the agent onto its look-ahead segment, finds the nearest circle that is closer than `r + radius + margin`, and pushes sideways:
```swift
var side = (a.pos + h * t) - o.c
side -= h * dot(side, h)          // keep only the sideways part
```
Removing the along-heading part was a real bug: without it a head-on obstacle gave a force pointing backwards (pure braking) and the agent froze in front of it.

`accumulate` spends a force budget in priority order. `stepFlock` takes a snapshot of all agents first so update order does not bias the result, and `resolveCollisions` is a hard backstop that pushes anything inside an obstacle back to its surface.

## Pitfalls
- Using `desired - velocity` without dividing by a reaction time. The correction then takes about a second and arrive overshoots. Add the divisor.
- Summing all forces then truncating: when separation is large it eats the whole budget and alignment and cohesion never act. Use priorities or truncate each force first.
- Avoidance that only brakes: if the obstacle is dead ahead the sideways direction is 0. Compute a perpendicular fallback (done here), otherwise agents stop.
- Steering is not a hard constraint. Agents can still clip obstacles at high speed, so keep a collision resolve as backstop.
- Updating agents in place while others read them: earlier agents see the new frame and later ones the old. Snapshot first.
- Using `Float.random` or the global generator inside wander makes runs non-reproducible. Pass an RNG.
- Neighbour search over all agents is O(n^2). Past a few hundred agents use a spatial hash.
- Global coherence is the wrong metric for a flock that splits into groups. Measure local agreement (we use `localCoherence`).
- World edges: bouncing or teleporting looks bad. Soft walls (ask for a velocity pointing in once inside a margin) look natural.

## How we test it
`main.swift` has 11 groups (about 20 assertions), prints `all checks PASS`:
- seek reaches the target; arrive ends nearly stopped with under 1.5 units overshoot, and plain seek overshoots more;
- flee increases distance and ignores threats outside the panic radius;
- wander repeats exactly for the same seed, differs for another seed, never exceeds max speed;
- separation spreads 30 packed agents; alignment lifts heading agreement from under 0.5 to over 0.95; cohesion halves the spread;
- obstacle avoidance: four start offsets (including exactly head-on) get past a disc without the centre entering it;
- speed and force clamps; priority blending stays inside the budget;
- 60 agents for 20 s: deterministic with the same seeds, inside the world, no agent inside an obstacle, local coherence from under 0.5 to over 0.85, no stacking.

Run:
```
swiftc -O Steering.swift main.swift -o /tmp/steer && /tmp/steer
python3 render.py      # writes media/flock.gif
```

## Try this
1. Set `reaction` to 1.0 and watch the arrive test fail; then set it to 0.05 and look at how twitchy a flock gets.
2. Drop `wSeparation` to 0.3 and measure `minPairDistance` after 20 seconds.
3. Add a predator agent that seeks the nearest flock member while members flee inside a panic radius, and tune until the flock splits and rejoins.
