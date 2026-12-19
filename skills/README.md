# Skills library

120 small, original skills. Each folder has a guide (what it is, how it works with numbers, pitfalls, tuning table), dependency-free code, a test program that prints `all checks PASS`, and rendered images or audio where the skill is visible.

Run any Swift skill with `swiftc -O -swift-version 5 *.swift -o t && ./t` from its folder. Python render scripts need numpy and Pillow. Metal snippets are labelled when not compile-checked.


## Movement and combat

How things move, jump, hit and get hit, and how the camera follows.

| Skill | What you get |
|---|---|
| [acceleration-and-friction](movement-combat/acceleration-and-friction/README.md) | A one-axis velocity model that turns an input value (-1 to 1) into smooth speed: how fast you ramp up, how... |
| [camera-follow](movement-combat/camera-follow/README.md) | A 2D side-view camera built from five small ideas: a dead zone (the target can wander without moving the... |
| [dash-and-dodge](movement-combat/dash-and-dodge/README.md) | A dash controller: a short burst of movement in a locked direction, with a window of invulnerability inside... |
| [easing-library](movement-combat/easing-library/README.md) | Sixteen easing functions in one `enum`: each maps normalised time `t` (0 to 1) to progress |
| [hitboxes-hurtboxes](movement-combat/hitboxes-hurtboxes/README.md) | The standard way to make melee attacks precise and readable: every move is a list of **frames** (startup... |
| [invincibility-frames](movement-combat/invincibility-frames/README.md) | The small state around "I just got hit": a window where more hits are ignored (invincibility frames... |
| [jump-physics](movement-combat/jump-physics/README.md) | A jump controller where designers type two numbers they can feel (apex height and time to apex) and gravity... |
| [knockback-and-launch](movement-combat/knockback-and-launch/README.md) | The physics of "I hit you and you fly away": a launch speed that grows with the victim's damage and shrinks... |
| [melee-combo-system](movement-combat/melee-combo-system/README.md) | A data-driven attack chain: each move has startup, active and recovery time and a cancel window in which the... |
| [squash-and-stretch](movement-combat/squash-and-stretch/README.md) | A tiny spring that drives a sprite or mesh scale so things look soft and alive: stretched along the direction... |
| [state-machines](movement-combat/state-machines/README.md) | A finite state machine (FSM) says a character is in exactly one state (idle, run, jump, hurt) and only a... |
| [tunnelling-swept-collision](movement-combat/tunnelling-swept-collision/README.md) | "Tunnelling" is when a fast object moves farther in one frame than an obstacle is thick, so a collision test... |
| [tween-and-timeline](movement-combat/tween-and-timeline/README.md) | A tween animates one number from `from` to `to` over a duration with an easing curve, optionally with a... |

Full area index: [movement-combat](movement-combat/README.md)

## AI and spatial structures

Finding paths, deciding, seeing, and handling thousands of units cheaply.

| Skill | What you get |
|---|---|
| [behavior-tree](ai-spatial/behavior-tree/README.md) | A behavior tree (BT) is a tree of small nodes that is ticked from the root every AI frame |
| [chunk-streaming](ai-spatial/chunk-streaming/README.md) | Large worlds are cut into square chunks |
| [flow-field](ai-spatial/flow-field/README.md) | A flow field is a grid where every cell stores the direction to walk toward a goal |
| [formation-and-group-movement](ai-spatial/formation-and-group-movement/README.md) | A formation is a set of slots (offsets from a leader, rotated by the leader's heading) |
| [object-pooling](ai-spatial/object-pooling/README.md) | An object pool pre-creates items once and hands them out and takes them back through a free list, so the hot... |
| [pathfinding-astar](ai-spatial/pathfinding-astar/README.md) | A* finds the cheapest route between two grid cells by always expanding the cell with the lowest `f = g + h`... |
| [perception-and-line-of-sight](ai-spatial/perception-and-line-of-sight/README.md) | Perception answers "can this enemy see (or remember) the player right now?" |
| [quadtree](ai-spatial/quadtree/README.md) | A point quadtree: a square region that splits into four children when it holds too many points, so dense... |
| [spatial-hash-grid](ai-spatial/spatial-hash-grid/README.md) | A uniform grid that buckets units by cell so "who is near me?" touches a handful of cells instead of every... |
| [steering-behaviours](ai-spatial/steering-behaviours/README.md) | Steering behaviours are small functions that each return an acceleration: seek, flee, arrive, wander... |
| [time-slicing-and-budgeting](ai-spatial/time-slicing-and-budgeting/README.md) | Time slicing spreads expensive work (pathfinding, AI thinking, mesh building, loading) across many frames so... |
| [utility-ai](ai-spatial/utility-ai/README.md) | Utility AI scores every possible action from 0 to 1 using the current situation and picks the best one |
| [wave-director](ai-spatial/wave-director/README.md) | A wave director builds each enemy wave from a budget of points: every enemy type has a cost, each wave gets a... |

Full area index: [ai-spatial](ai-spatial/README.md)

## Rendering maths and performance

The maths and tricks behind what you see: rotations, culling, shadows, bloom, noise.

| Skill | What you get |
|---|---|
| [frame-budget](rendering-math/frame-budget/README.md) | A frame budget is the time you may spend per frame: `1000 / fps` ms, so 16.67 ms at 60 fps, 8.33 ms at 120... |
| [frustum-culling](rendering-math/frustum-culling/README.md) | The camera sees a truncated pyramid (the frustum) bounded by six planes: left, right, bottom, top, near, far |
| [gpu-instancing-and-batching](rendering-math/gpu-instancing-and-batching/README.md) | Each draw call costs CPU time (validate state, encode, submit) |
| [level-of-detail](rendering-math/level-of-detail/README.md) | Level of detail means drawing a cheaper version of an object when it is small on screen: fewer triangles... |
| [overdraw-and-fillrate](rendering-math/overdraw-and-fillrate/README.md) | **Overdraw** is how many times a pixel is shaded per frame |
| [post-processing-bloom](rendering-math/post-processing-bloom/README.md) | Bloom makes bright things glow: keep only the very bright pixels (bright pass), blur them, add the blur back... |
| [procedural-noise](rendering-math/procedural-noise/README.md) | Noise is a smooth, repeatable pseudo random function of position |
| [quaternions-and-gimbal-lock](rendering-math/quaternions-and-gimbal-lock/README.md) | A unit quaternion `q = (w, x, y, z)` stores a rotation as an axis `a` and an angle `theta`: `w =... |
| [shadow-mapping-bias](rendering-math/shadow-mapping-bias/README.md) | A shadow map is a depth image rendered from the light |
| [texture-atlas-packing](rendering-math/texture-atlas-packing/README.md) | A texture atlas is one big texture holding many small images (sprites, UI icons, tiles) |
| [transform-hierarchy](rendering-math/transform-hierarchy/README.md) | A scene graph where every node stores a **local** transform (position, rotation, scale relative to its... |
| [transparency-sorting](rendering-math/transparency-sorting/README.md) | An opaque pixel can be drawn in any order, the depth buffer sorts it out |
| [uv-and-normals](rendering-math/uv-and-normals/README.md) | * **UVs** map a 3D surface onto a 2D texture: each vertex stores `(u, v)`. * **Tangent space** is a small... |
| [z-fighting-and-depth-precision](rendering-math/z-fighting-and-depth-precision/README.md) | The depth buffer stores a number per pixel, and two surfaces whose stored numbers are equal (or swap... |

Full area index: [rendering-math](rendering-math/README.md)

## Systems, procedural content and audio

Saves, loot, economy, generators, rules engines, synthesized sound, haptics.

| Skill | What you get |
|---|---|
| [audio-mixer-and-ducking](systems-procedural-audio/audio-mixer-and-ducking/README.md) | The gain math behind a game mixer: decibel conversions, a bus tree (master, music, sfx, voice) where gains... |
| [card-game-engine-core](systems-procedural-audio/card-game-engine-core/README.md) | The rules core of a two player card game with no UI: decks, zones (deck, hand, discard), an energy system, an... |
| [cellular-automata-caves](systems-procedural-audio/cellular-automata-caves/README.md) | Organic cave maps from a cellular automaton: fill the grid with random rock, repeatedly replace each cell by... |
| [dialogue-and-quest-state](systems-procedural-audio/dialogue-and-quest-state/README.md) | A branching dialogue graph where choices are gated by **flags** and set flags, quest status that is **derived... |
| [difficulty-director](systems-procedural-audio/difficulty-director/README.md) | A dynamic difficulty system that watches how the player did in the last few encounters and nudges a single... |
| [dungeon-generation-bsp](systems-procedural-audio/dungeon-generation-bsp/README.md) | Rooms and corridors by **binary space partitioning**: cut the map into leaves, put one room in each leaf... |
| [economy-sinks-and-faucets](systems-procedural-audio/economy-sinks-and-faucets/README.md) | A small currency flow model: **faucets** create gold (quests, drops, login bonus), **sinks** destroy it... |
| [haptics-design](systems-procedural-audio/haptics-design/README.md) | A design table that maps game events to haptic patterns, a user intensity setting, and a **rate limiter** so... |
| [loot-tables-and-pity](systems-procedural-audio/loot-tables-and-pity/README.md) | Weighted loot tables with rarity tiers, plus two bad-luck protections: a **soft and hard pity** timer for the... |
| [match3-board-resolver](systems-procedural-audio/match3-board-resolver/README.md) | The rules engine of a match-3 game, no UI: find runs of 3 or more, clear them, apply gravity, refill, repeat... |
| [procedural-sfx-synth](systems-procedural-audio/procedural-sfx-synth/README.md) | Five retro game sound effects (jump, coin, hit, laser, explosion) made from math: oscillators, sweeps... |
| [progression-curves](systems-procedural-audio/progression-curves/README.md) | XP and stat curves you can design from a **time target** instead of guessing constants: linear, polynomial... |
| [save-system](systems-procedural-audio/save-system/README.md) | A small save-file layer for iOS games: a versioned schema, a chain of migration functions (v1 to v2 to v3)... |
| [seeded-rng-and-determinism](systems-procedural-audio/seeded-rng-and-determinism/README.md) | A seedable random number generator (PCG32) with unbiased integer ranges, shuffle, and **forkable named... |
| [wave-function-collapse-lite](systems-procedural-audio/wave-function-collapse-lite/README.md) | A small constraint solver in the spirit of wave function collapse: every cell of a grid starts with all tiles... |

Full area index: [systems-procedural-audio](systems-procedural-audio/README.md)

## Physics and 3D camera

Rigid-body impulses, springs, 3D character movement, orbit cameras, picking, ballistics, vehicles and ragdolls.

| Skill | What you get |
|---|---|
| [camera-3d-follow-orbit](physics-camera-3d/camera-3d-follow-orbit/README.md) | Spherical orbit camera with instant spring-arm pull-in, half-life pop-out and look-ahead |
| [character-controller-3d](physics-camera-3d/character-controller-3d/README.md) | 3D capsule collide-and-slide with slope limits, stair auto-step, headroom check and ground snap |
| [joints-and-springs](physics-camera-3d/joints-and-springs/README.md) | Damped Hooke springs, XPBD distance chains, angle limits and sub-stepped high-stiffness stability |
| [projectile-ballistics](physics-camera-3d/projectile-ballistics/README.md) | Low and high ballistic arc solver, moving-target lead intercept and quadratic air-drag model |
| [ragdoll-lite](physics-camera-3d/ragdoll-lite/README.md) | Verlet stick-figure ragdoll with iterative distance/bend constraints and floor friction settling |
| [raycast-and-picking](physics-camera-3d/raycast-and-picking/README.md) | Screen-to-world unproject (Metal [0, 1] NDC) and sphere, AABB, plane and Moller-Trumbore picking |
| [rigid-body-2d-impulses](physics-camera-3d/rigid-body-2d-impulses/README.md) | 2D circle and AABB impulses, restitution threshold, Coulomb friction and slop-stabilized stacking |
| [vehicle-arcade-physics](physics-camera-3d/vehicle-arcade-physics/README.md) | Arcade kart acceleration, speed-scaled steering, drift slip, boost charge and traction assist |

Full area index: [physics-camera-3d](physics-camera-3d/README.md)

## Input, UI and onboarding

Touch controls, aim assist, adaptive layouts, UI stacks, FTUE flows, accessibility, localization and settings.

| Skill | What you get |
|---|---|
| [accessibility-options](input-ui-onboarding/accessibility-options/README.md) | Reduce-motion scaling, AX3 text clamp, WCAG contrast and color-blindness palette simulation |
| [aim-assist](input-ui-onboarding/aim-assist/README.md) | Reticle slowdown, active-input pull, bullet magnetism, range falloff and target hysteresis |
| [haptic-and-sound-feedback-map](input-ui-onboarding/haptic-and-sound-feedback-map/README.md) | Semantic event to juice-tier audio/haptic/visual table with cooldowns and voice stealing |
| [localization-plurals-and-layout](input-ui-onboarding/localization-plurals-and-layout/README.md) | CLDR plural rules (EN/FR/VI/RU/AR), placeholder safety validator and pseudo-loc overflow test |
| [menu-navigation-state](input-ui-onboarding/menu-navigation-state/README.md) | Screen and modal stack with focus restoration, transition lock and deep-link routing |
| [safe-area-and-adaptive-layout](input-ui-onboarding/safe-area-and-adaptive-layout/README.md) | Safe-area insets, anchored HUD, aspect-fit/fill, hybrid FOV and 44 pt hit-target checks |
| [settings-persistence](input-ui-onboarding/settings-persistence/README.md) | Versioned JSON settings, v1 to v2 migration, range clamping, dirty flag and section reset |
| [toast-and-popup-queue](input-ui-onboarding/toast-and-popup-queue/README.md) | Priority modal queue, HUD toast slots, dedup, cooldown, rate limit, combat gate and TTL |
| [tutorial-and-ftue-flow](input-ui-onboarding/tutorial-and-ftue-flow/README.md) | Directed FTUE step graph, safe checkpoint resume, skip paths, stall hints and cycle check |
| [virtual-joystick-and-gestures](input-ui-onboarding/virtual-joystick-and-gestures/README.md) | Floating/fixed thumbstick with radial dead zone, power curve and tap/hold/swipe recogniser |

Full area index: [input-ui-onboarding](input-ui-onboarding/README.md)

## Genre logic cores

Small, playable, headless Swift logic cores with playtest bots for 11 common mobile game genres.

| Skill | What you get |
|---|---|
| [endless-runner-spawner](genres/endless-runner-spawner/README.md) | 3-lane chunk pool, speed ramp, reachability invariant validator and lookahead bot |
| [idle-game-offline-progress](genres/idle-game-offline-progress/README.md) | `BigNum` (>1e308), O(1) closed-form buyMax, diminishing offline cap and clock-tamper guard |
| [merge-game-core](genres/merge-game-core/README.md) | Grid tier merging, chain combos, energy spawner, customer orders, deadlock check and bot |
| [platformer-level-rules](genres/platformer-level-rules/README.md) | Tilemap, one-way ledges, spikes, checkpoints, coins, goal flag and autonomous clear bot |
| [puzzle-sliding-and-sokoban](genres/puzzle-sliding-and-sokoban/README.md) | Sokoban rules, static corner dead-squares, optimal A* solver and reverse-pull generator |
| [racing-ai-rubber-band](genres/racing-ai-rubber-band/README.md) | Bounded pace rails, neutral deadband and final-lap fairness taper across multi-lap sims |
| [rhythm-timing-judgement](genres/rhythm-timing-judgement/README.md) | Tap/hold timing windows, trimmed-mean latency calibration, combo accuracy and grade |
| [roguelike-run-loop](genres/roguelike-run-loop/README.md) | Branching floor map, composable relic hooks, synergy DPS checks and 100-seed bot runs |
| [shooter-projectile-patterns](genres/shooter-projectile-patterns/README.md) | Zero-alloc bullet pool, 5 bullet-hell emitters and player dodge-corridor density check |
| [tower-defense-core](genres/tower-defense-core/README.md) | BFS anti-blocking placement, 4 targeting policies, upgrade math and greedy defense bot |
| [turn-based-tactics-grid](genres/turn-based-tactics-grid/README.md) | Terrain BFS movement, grid LOS, directional cover, flanking and tactical AI tile scoring |

Full area index: [genres](genres/README.md)

## Live ops and retention

Daily streaks, notification scheduling, IAP state machines, ad pacing, telemetry, A/B tests, remote config and watchdogs.

| Skill | What you get |
|---|---|
| [ab-test-bucketing](live-ops-and-retention/ab-test-bucketing/README.md) | Stable 64-bit hash bucketing, zero-churn ramps, mutual-exclusion layers and chi-squared check |
| [ad-pacing-rules](live-ops-and-retention/ad-pacing-rules/README.md) | FTUE grace, cooldowns, hourly/daily caps, never-after-loss rule and no-ads override |
| [analytics-event-schema](live-ops-and-retention/analytics-event-schema/README.md) | Snake-case schema validator, PII redaction, deterministic sampling and bounded flush queue |
| [crash-and-hang-watchdog-design](live-ops-and-retention/crash-and-hang-watchdog-design/README.md) | Fixed breadcrumb ring buffer, hitch/soft/fatal hang FSM and background pause suppression |
| [daily-reward-and-streak](live-ops-and-retention/daily-reward-and-streak/README.md) | Calendar-day streak, streak-freeze tokens, cycle wrap and clock-rollback/timezone guards |
| [iap-state-machine](live-ops-and-retention/iap-state-machine/README.md) | StoreKit-free purchase FSM, Ask-to-Buy pending, idempotent ledger, restore and refunds |
| [notification-scheduling-logic](live-ops-and-retention/notification-scheduling-logic/README.md) | Quiet-hours midnight wrap shifting, daily/weekly caps, dedup and category opt-outs |
| [remote-config-and-feature-flags](live-ops-and-retention/remote-config-and-feature-flags/README.md) | Safe defaults overlay, range clamping, SemVer gating, kill-switches and atomic rollback |

Full area index: [live-ops-and-retention](live-ops-and-retention/README.md)

## Rendering effects 2

Stylized toon outlines, dissolve burn edges, water shading, decals, trails, CPU particles, sky/fog and SSAO.

| Skill | What you get |
|---|---|
| [decals-and-projected-blobs](rendering-effects-2/decals-and-projected-blobs/README.md) | OBB decal projection with normal-angle wall cutoff and height-faded grounded blob shadows |
| [dissolve-and-edge-glow](rendering-effects-2/dissolve-and-edge-glow/README.md) | 2D/3D fBm noise alpha-clip dissolve, remapped threshold, charred rim and HDR ACES burn edge |
| [particle-system-cpu](rendering-effects-2/particle-system-cpu/README.md) | Fixed-capacity O(1) swap-remove CPU particle pool, 3 emitters, lifetime curves and sub-emitters |
| [sky-and-fog](rendering-effects-2/sky-and-fog/README.md) | Analytic Rayleigh/Mie sky dome and linear/exp/height fog with aerial-perspective horizon match |
| [ssao-lite](rendering-effects-2/ssao-lite/README.md) | Hemisphere SSAO kernel, 4x4 noise rotation, range-check halo removal and 5x5 bilateral blur |
| [toon-outline-and-rim](rendering-effects-2/toon-outline-and-rim/README.md) | Quantized cel bands, Fresnel rim, distance-scaled inverted hull and depth/normal Sobel outlines |
| [trails-and-ribbons](rendering-effects-2/trails-and-ribbons/README.md) | Ring-buffered billboarded trail strips, arc-length UVs, width taper and clamped hairpin miters |
| [water-surface](rendering-effects-2/water-surface/README.md) | Multi-wave Gerstner/sine normals, Beer-Lambert depth absorption, Schlick Fresnel and shore foam |

Full area index: [rendering-effects-2](rendering-effects-2/README.md)

## Netcode lite

Lockstep determinism, client-side prediction, snapshot interpolation and GGPO-style rollback netcode.

| Skill | What you get |
|---|---|
| [client-prediction-and-reconciliation](netcode-lite/client-prediction-and-reconciliation/README.md) | Client input ring, authoritative server rewind/replay and error smoothing under RTT and 15% loss |
| [lockstep-determinism-checklist](netcode-lite/lockstep-determinism-checklist/README.md) | Fixed-point Q16.16 math, sorted entity iteration, input-delay queue and per-tick FNV-1a desync check |
| [rollback-basics](netcode-lite/rollback-basics/README.md) | Circular state buffer, remote input prediction, misprediction rewind and input-delay tradeoff sweep |
| [snapshot-interpolation](netcode-lite/snapshot-interpolation/README.md) | Timestamped snapshot buffer, cubic Hermite and shortest-arc yaw lerp, and bounded dead reckoning |

Full area index: [netcode-lite](netcode-lite/README.md)

## Core gameplay systems

Status effects, stackable inventory, hyperbolic damage/EHP, crafting DAGs, RLE replays and grid building.

| Skill | What you get |
|---|---|
| [crafting-and-recipe-graph](gameplay-systems/crafting-and-recipe-graph/README.md) | Multi-ingredient recipes, max-craftable solver, raw breakdown, tech-tree DAG and cycle check |
| [damage-formula-and-mitigation](gameplay-systems/damage-formula-and-mitigation/README.md) | Hyperbolic armor vs linear DR, flat/percent pen, elemental scaling, crit EV and shield overflow |
| [grid-building-and-placement](gameplay-systems/grid-building-and-placement/README.md) | Rotated rectangular/L footprints, occupancy grid, adjacency bonuses and power-network BFS |
| [inventory-and-equipment-slots](gameplay-systems/inventory-and-equipment-slots/README.md) | Stackable grid, weight caps, atomic 2H equip rollback, stat-delta preview and split/merge |
| [replay-and-command-recording](gameplay-systems/replay-and-command-recording/README.md) | RLE input stream compression, periodic keyframe seeking and FNV-1a desync detection |
| [status-effects-and-buff-stacking](gameplay-systems/status-effects-and-buff-stacking/README.md) | Buff/debuff stacking modes, ordered stat modifiers, dt-safe DoT ticks, immunity and cleanse |

Full area index: [gameplay-systems](gameplay-systems/README.md)

## iOS Metal and audio

Apple Silicon triple-buffered command rings, TBDR tile budgets, adaptive music stems and 3D spatial audio.

| Skill | What you get |
|---|---|
| [adaptive-music-and-stingers](ios-metal-and-audio/adaptive-music-and-stingers/README.md) | BPM beat/bar clock, quantized state switches, equal-power crossfades and intensity stems |
| [apple-tbdr-tile-budget-planner](ios-metal-and-audio/apple-tbdr-tile-budget-planner/README.md) | On-chip 32 KB/64 KB tile-memory estimator, `.memoryless` wins and 60/120 Hz DRAM bandwidth |
| [metal-command-ring-and-sync](ios-metal-and-audio/metal-command-ring-and-sync/README.md) | Triple-buffered frame slices, 256-byte alignment, linear bump allocator and race guard |
| [spatial-audio-3d-panning](ios-metal-and-audio/spatial-audio-3d-panning/README.md) | 3D distance rolloff, constant-power stereo pan, sound cones, clamped Doppler and voice culling |

Full area index: [ios-metal-and-audio](ios-metal-and-audio/README.md)

## QA tools and store checks

Statistical Monte Carlo balance gating and offline App Store Connect metadata, ASO and screenshot linting.

| Skill | What you get |
|---|---|
| [balance-simulation-and-monte-carlo](qa-tools-and-store/balance-simulation-and-monte-carlo/README.md) | Seeded Monte Carlo runner, Wilson 95% CIs, p10/p50/p90/p99 percentiles and regression gate |
| [store-metadata-and-aso-lint](qa-tools-and-store/store-metadata-and-aso-lint/README.md) | Offline ASC locale char limits, ASO keyword waste, reject-word, screenshot and version linter |

Full area index: [qa-tools-and-store](qa-tools-and-store/README.md)

## Animation and rigging

Skeletal skinning and clip crossfades, analytic 2-bone IK and FABRIK, locomotion blend trees and spring bones.

| Skill | What you get |
|---|---|
| [animation-state-and-blend-tree](animation-and-rigging/animation-state-and-blend-tree/README.md) | 1D/2D locomotion blend trees, normalized phase sync, interrupt transitions and wrap-safe clip events |
| [inverse-kinematics-2bone-fabrik](animation-and-rigging/inverse-kinematics-2bone-fabrik/README.md) | Analytic 2-bone IK with pole vector (knee/elbow bend) and pinned multi-joint FABRIK solver |
| [secondary-motion-spring-bones](animation-and-rigging/secondary-motion-spring-bones/README.md) | Inertial Verlet/PBD hair and cape chains with stiffness, drag, wind and torso sphere collision |
| [skeletal-skinning-and-blending](animation-and-rigging/skeletal-skinning-and-blending/README.md) | Joint bind/inverse-bind palette, 4-bone LBS deformation, shortest-arc slerp crossfade and Metal snippet |

Full area index: [animation-and-rigging](animation-and-rigging/README.md)
