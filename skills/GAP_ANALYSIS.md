# Gap Analysis: iOS Game Dev Skills Library (Swift + Metal)

Date: 2026-12-19
Baseline evaluated: 55 Round 1 skills + 49 Round 2 floor skills (104 skills across 10 areas), compared against what a solo developer shipping commercial iOS games in Swift + Metal needs from concept to App Store release and live ops.

## Phase-by-Phase Coverage Matrix

| Phase | Covered well (104-skill baseline) | Missing or shallow |
|---|---|---|
| **1. Design and Genres** | 11 genre cores (platformer, runner, roguelike, TD, idle, rhythm, tactics, Sokoban, bullet-hell, racing AI, merge), card core, match-3, loot/pity, economy sinks/faucets, progression curves, dialogue/quests, difficulty director | Status effects & buff stacking; inventory & equipment slots; RPG damage/armor/EHP mitigation math; crafting & tech-tree DAGs; multi-cell grid building & adjacency networks; spline/track centerline generation |
| **2. Build and Architecture** | State machines, object pooling, save system, seeded RNG, time slicing, chunk streaming, lockstep/prediction/interpolation/rollback netcode | Deterministic input-replay recording & keyframe seek; ECS/archetype data layout & cache locality; iCloud/CloudKit save conflict merge policies |
| **3. Animation and Rigging** | Transform hierarchy, quaternions, squash & stretch, easing, tweens, Verlet ragdoll | **Major gap**: skeletal skinning & clip crossfade; 2-bone analytic IK & FABRIK; 1D/2D locomotion blend trees with phase sync & animation events; secondary-motion spring bones (hair/capes) |
| **4. Visuals and Apple Silicon Metal** | Frustum culling, LOD, atlas packing, UVs/normals, shadow bias, reverse-Z depth, transparency, overdraw, instancing, frame budget, bloom, noise, toon/rim, dissolve, water, decals/blobs, trails, CPU particles, sky/fog, SSAO | **iOS Metal-specific gaps**: triple-buffered command ring & 256-byte constant alignment; Apple TBDR 32 KB tile-memory & `.memoryless` pass budget planner; 3D BVH / mesh culling; GPU indirect draw & compute culling; dynamic resolution scaling (DRS) & MetalFX math; 2D SDF UI / sharp shapes; instanced foliage wind |
| **5. Audio and Haptics** | Procedural retro SFX synth, dB mixer & ducking, haptics rate-limiting, unified feedback event map | **Major gaps**: adaptive music beat/bar quantization, vertical stems & stingers; 3D spatial audio panning, distance rolloff & Doppler math; audio occlusion/reverb zone transitions |
| **6. Balance, QA and Tooling** | Headless genre bots, balance-bots sample, crash/hang watchdog | Statistical Monte Carlo balance runner with Wilson confidence intervals, percentiles & regression gating; automated soak/fuzz crash harness |
| **7. Store, Onboarding and Live Ops** | Safe-area adaptive layout, virtual controls, aim assist, menu stack, FTUE graph, toast/modal queue, accessibility/CVD, localization plurals, settings persistence, daily streaks, notifications, IAP FSM, ad pacing, analytics schema, A/B bucketing, remote config | Offline App Store Connect metadata/ASO/screenshot linter (locale char limits, keyword waste, forbidden reject strings, screenshot size matrix); Game Center leaderboard/achievement anti-tamper validation; receipt/entitlement grace-period & server-sync patterns |

---

## Ranked Backlog for a Solo iOS Developer

### Tier 1: Built immediately in Round 2 (16 highest-ROI skills across 4 new areas)

These fill the widest structural holes for a solo Swift + Metal developer (animation, core gameplay systems, Apple Silicon Metal/audio, and release/balance tooling):

1. **`animation-and-rigging/skeletal-skinning-and-blending`** - Joint bind/inverse-bind math, 4-bone LBS skinning, clip crossfade + Metal skinning snippet.
2. **`animation-and-rigging/inverse-kinematics-2bone-fabrik`** - Analytic 2-bone IK with pole vector (foot/hand planting) + multi-joint FABRIK.
3. **`animation-and-rigging/animation-state-and-blend-tree`** - 1D/2D locomotion blend space, normalized phase sync, interrupt transitions, clip events.
4. **`animation-and-rigging/secondary-motion-spring-bones`** - Cape/hair/charm inertial spring-bone chains with sphere collider push-out.
5. **`gameplay-systems/status-effects-and-buff-stacking`** - Buff/debuff/DoT engine, stacking modes, additive-vs-multiplicative ordering, cleanse/immunity.
6. **`gameplay-systems/inventory-and-equipment-slots`** - Stackable grid, slot/weight caps, 2H equip validation, stat-delta preview, atomic swap.
7. **`gameplay-systems/damage-formula-and-mitigation`** - Hyperbolic armor, elemental multipliers, crit EV, shield overflow, EHP curve analysis.
8. **`gameplay-systems/crafting-and-recipe-graph`** - Multi-ingredient recipes, max-craftable solver, tech-tree DAG cycle check, atomic consume.
9. **`gameplay-systems/replay-and-command-recording`** - Deterministic input recorder, RLE compression, keyframe seek and desync hash check.
10. **`gameplay-systems/grid-building-and-placement`** - Multi-cell rotated footprints, occupancy bitgrid, adjacency bonuses and power/road BFS network.
11. **`ios-metal-and-audio/metal-command-ring-and-sync`** - Triple-buffered frame slots, 256-byte Apple Silicon alignment, bump allocator and overrun guard.
12. **`ios-metal-and-audio/apple-tbdr-tile-budget-planner`** - On-chip 32 KB tile-memory estimator, `.memoryless` pass validator and DRAM bandwidth calculator.
13. **`ios-metal-and-audio/adaptive-music-and-stingers`** - BPM beat/bar clock, quantized state transitions, vertical intensity stems and equal-power crossfade.
14. **`ios-metal-and-audio/spatial-audio-3d-panning`** - 3D distance rolloff, azimuth equal-power pan, directional cones, clamped Doppler and voice culling.
15. **`qa-tools-and-store/balance-simulation-and-monte-carlo`** - Seeded Monte Carlo soak runner, Wilson 95% confidence intervals, p10/p50/p90/p99 and regression gate.
16. **`qa-tools-and-store/store-metadata-and-aso-lint`** - Offline ASC locale length/keyword/duplicate/reject-word linter, screenshot dimension & version check.

### Tier 2: Recommended next for Round 3 (handed off to the next agent)

Ranked by value per hour for a solo iOS developer:

1. **Fix existing 55-skill issues logged in `skills/REVIEW_NOTES.md`** (top priority: MSL `float3` 32-byte padding bug in `cull.metal`, 1.035135 blur energy gain in `bloom.metal`, iOS-unsupported `BC5` / `depth24Unorm_stencil8` doc fixes, `Wfc.swift` globals & tie-bias, `Cards.swift` turn-1 energy & self-redraw, `synth.py` DC-after-ADSR pops, `invincibility-frames` vacuous test, clipped charts).
2. **Offline Metal shader compilation pass** once `xcodebuild -downloadComponent MetalToolchain` is installed: compile-check all `.metal` files across `rendering-math`, `rendering-effects-2`, and `animation-and-rigging` and remove "not compile-checked" labels where verified.
3. **`ai-spatial/navmesh-and-funnel-smoothing`** - Convex polygon navmesh graph + Simple Stupid Funnel Algorithm for smooth 3D paths without grid jaggedness.
4. **`rendering-math/bvh-ray-acceleration`** - Top-down SAH Bounding Volume Hierarchy for fast 3D raycasts and broad-phase picking on large meshes.
5. **`ios-metal-and-audio/dynamic-resolution-and-upscaling`** - PID-style render-scale governor targeting GPU frame time with hysteresis + MetalFX temporal jitter/history reset rules.
6. **`ios-metal-and-audio/metal-indirect-draw-culling`** - GPU compute frustum/LOD culling writing `MTLDrawIndexedPrimitivesIndirectArguments` (CPU logic model + `.metal` compute shader).
7. **`physics-camera-3d/spline-tracks-and-roads`** - Catmull-Rom / cubic Bezier arc-length parameterized splines, Frenet vs parallel-transport frames (zero twist flip), curvature banking and road ribbon mesh generation.
8. **`rendering-effects-2/sdf-2d-ui-and-shapes`** - Analytic 2D SDF primitives (rounded box, capsule, ring, smooth-min union), crisp anti-aliased `fwidth` borders, soft shadows and gauges in one quad.
9. **`live-ops-and-retention/cloud-save-conflict-resolution`** - Three-way / monotonic-progress merge policies for iCloud/CloudKit offline device conflicts without silent progress wipe.
10. **`systems-procedural-audio/ecs-archetype-storage`** - Structure-of-Arrays (SoA) component table with dense iteration, swap-remove, sparse entity handles and honest cache benchmark vs OOP classes.
11. **`rendering-effects-2/foliage-wind-and-instancing`** - Vertex wind bending (trunk sway + leaf flutter phase offset), player-bend interaction field and alpha-to-coverage vs alpha-test notes on Apple TBDR.
12. **`live-ops-and-retention/leaderboard-anti-cheat-validation`** - Server/client sanity bounds (score rate, physics max velocity, duration consistency, replay checksum verification) for Game Center leaderboards.
