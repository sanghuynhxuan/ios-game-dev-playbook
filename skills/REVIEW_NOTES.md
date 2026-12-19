# Critical Review Notes on Existing 55 Skills

Date: 2026-12-19
Scope: Read-only audit of all 55 existing skills across `movement-combat` (13), `ai-spatial` (13), `rendering-math` (14) and `systems-procedural-audio` (15). Per Round 2 rules, **zero existing skill folders were edited**; every finding below is logged for a later cleanup pass.

## Executive Summary

- **Build and test baseline**: **55/55 PASS** (`54` Swift skills compiled with `swiftc -O -swift-version 5` and 0 compiler warnings; `1` Python skill `procedural-sfx-synth` passed 30/30 checks via `python3 -B` on an Apple Silicon laptop class machine).
- **Metal shader snippets (`6/6`)**: Offline `xcrun -sdk macosx metal` is unavailable on this machine (missing `MetalToolchain`), so all `.metal` snippets remain labelled not compile-checked offline. Runtime compilation via `MTLCreateSystemDefaultDevice()?.makeLibrary(source:options:)` succeeded for all 6 files, while static inspection uncovered real layout, bounds, and energy-gain bugs (listed below).
- **Markdown links**: **0 broken relative links** across all 55 skill READMEs and all 4 area index READMEs.
- **Cross-area consistency drift**:
  - `rendering-math` uses readable prose `# Title` headings, places the hero image directly under `# Title`, and links back to `docs/`.
  - `systems-procedural-audio` uses kebab-case folder slugs as `# Title`, places images inside `## What it is`, omits `Related:` links to `docs/`, and has no visual diagrams in 6 of 15 skills (`card-game-engine-core`, `dialogue-and-quest-state`, `haptics-design`, `match3-board-resolver`, `save-system`, `seeded-rng-and-determinism`).
  - `movement-combat` and `ai-spatial` have no images in 3 skills (`state-machines`, `behavior-tree`, `object-pooling`).
  - 8 Swift files in `systems-procedural-audio` duplicate a stripped-down `PCG32` lacking `precondition(bound > 0)` in `below(_:)`.

## Highest-Priority Bugs Found (Fix First)

1. **`rendering-math/frustum-culling` (`cull.metal:10`, `Frustum.swift:35-43`)**: `struct InstanceBounds { float3 center; float radius; };` has stride **32 bytes** in MSL (`float3` is 16-byte aligned and 16-byte sized, leaving 12 bytes tail padding), which silently corrupts packed 16-byte `SIMD4<Float>` uploads from Swift. Also `Frustum.init(viewProjection:)` divides by `simd_length(v.xyz)` without guarding zero, yielding NaN planes on infinite reverse-Z projections.
2. **`rendering-math/post-processing-bloom` (`bloom.metal:22-23`)**: `kWeights` sums to `1.035135` (+3.5% energy gain per 1D pass, +7.15% per 2D pass); taps 4 and 5 were appended to a classic 3-tap (9-texel) normalized kernel without renormalizing.
3. **`rendering-math/uv-and-normals` & `z-fighting-and-depth-precision`**: Two factually wrong iOS Metal format notes: `BC5` and `depth24Unorm_stencil8` are **macOS-only** and unsupported on iOS Apple GPUs (use EAC RG11 / ASTC and `.depth32Float` / `.depth16Unorm` with `.memoryless` storage on TBDR).
4. **`systems-procedural-audio/wave-function-collapse-lite` (`Wfc.swift:62,65,68`)**: `Wfc.solve` reads module-level globals (`tileCount = 5` and `weights`) instead of `s.rules.count`, uses non-uniform tie-breaking `(rng.below(2) == 0)` biased toward bottom-right, and overflows `UInt32` at 32 tiles.
5. **`systems-procedural-audio/card-game-engine-core` (`Cards.swift:68,119-123`)**: Off-by-one turn-1 energy gives Player 1 two energy on their first turn (`turnNumber / 2 + 1`), and moving a played card to `discard` before `resolveQueue()` lets a draw card shuffle and redraw itself on an empty deck.
6. **`systems-procedural-audio/procedural-sfx-synth` (`synth.py:52-55,86-90`)**: `normalize()` subtracts DC mean *after* applying the ADSR envelope, shifting zero endpoints away from 0 and introducing start/end clicks; `explosion()` has no fade-in and ends at ~0.082.
7. **`movement-combat/invincibility-frames` (`main.swift:71-75`)**: The stun-cap test passes vacuously because `update(dt: 0.9)` clears `hitstun = 0.88` and resets `chain = 0` on every iteration, never reaching `chain >= 2`.
8. **`ai-spatial/pathfinding-astar` (`AStar.swift:52-55`)**: Binary-heap comparator `if abs(x.f - y.f) > 1e-4 { return x.f < y.f }` is non-transitive (violates strict weak ordering), risking heap invariant corruption.
9. **`systems-procedural-audio/economy-sinks-and-faucets` (`Economy.swift:89`)**: `health()` divides total income by hardcoded `500` instead of `p.players`.
10. **`systems-procedural-audio/cellular-automata-caves` & `match3-board-resolver`**: Unbounded `while true` / retry loops hang forever on high `initialWall` (e.g. `0.7`) or `colors <= 2` / tiny boards.

---

## Area 1: `movement-combat` (13 skills, 13/13 PASS)

### `acceleration-and-friction`
- **Overspeed bug on neutral input and in air (`Movement.swift:24-30`)**: When `abs(v) > p.maxSpeed` and `inp == 0`, the overspeed branch is skipped and full `decel` (`50.0`) runs instead of `overspeedDecel` (`8.0`), killing dash/knockback momentum 6.25x faster on stick release. Airborne overspeed also uses `ground = 1` instead of scaling by `airDecelScale`.
- **Unguarded division (`Movement.swift:47-53`)**: `timeToMax` and `stoppingDistance` divide by `grip` / `decel` without guarding `<= 0`.
- **Media (`media/accel-ice-air.png`)**: Clean and legible, but waits for `v = 0` at `t = 2` before reversing, so neither `turnAccel` nor `overspeedDecel` is visualized.

### `camera-follow`
- **Trauma decays before frame 0 (`Camera.swift:68, 82-88`)**: Calling `addTrauma` before `update(dt:)` subtracts `traumaDecay * dt` before `renderCenter` is read; `addTrauma` also lacks `max(0, ...)` clamping.
- **Unchecked divisor (`Camera.swift:49`)**: `lookAheadSpeedRef == 0` divides by zero.
- **Explanation gap (`README.md:19, 68`)**: Clarify that exponential smoothing is exact for a stationary step target, not a moving dead-zone target.

### `dash-and-dodge`
- **Frame-rate dependent dash overshoot (`Dash.swift:56-62`)**: On the final frame (`elapsed + dt > duration`), `update` emits full velocity for the entire frame (+11% distance at 30 Hz for a 0.18 s dash). Scale the final step by remaining fraction `(duration - t) / dt`.
- **Recharge remainder dropped (`Dash.swift:37-40`)**: Resetting `rechargeLeft = cfg.rechargeTime` discards negative overshoot, slowing multi-charge recharge at low fps.
- **Fallback direction leak (`Dash.swift:52`)**: Zero `aim` and zero `facing` silently reuse the previous dash direction.
- **Test gap (`main.swift:10`)**: Tests run only at 240 Hz, masking 30/60 Hz overshoot and recharge drift.
- **Media clipping (`media/dash-timeline.png`)**: Second grey `recharge` bar overflows past the right plot border to the image edge; dashed line at `t = 0.36` cuts through `recharge` text.

### `easing-library`
- **README vs test mismatch (`Easing.swift:47-49`, `README.md:75`, `main.swift:12`)**: `springOut(1)` returns `1.00247875`, not `1.0`; `README.md` states every curve ends at 1 without mentioning `main.swift`'s relaxed `0.01` tolerance for `.springOut`.
- **Media clipping (`media/easing-contact-sheet.png`)**: `elasticOut` first overshoot peak (~1.35) clips against the top subplot frame border.

### `hitboxes-hurtboxes`
- **Backwards frame-order advice (`README.md:69` vs `FrameData.swift:45-64`, `main.swift:37-41`)**: README advises ticking attacks before collecting hits, which skips frame `0` (whereas `main.swift` calls `collect()` before `tick()`).
- **Advertised feature absent (`movement-combat/README.md:11`)**: Area index lists hit-stop for this skill, but neither `FrameData.swift` nor `main.swift` implements or tests hit-stop.
- **`FixedStepper` hitch hazard (`FrameData.swift:75-83`)**: Missing max-`dt` clamp (spiral of death after iOS background/resume) and `accumulator >= step - 1e-9` can leave `accumulator` slightly negative.
- **Unchecked index (`FrameData.swift:31`)**: `advantageOnHit(activeIndex:)` has no bounds check.

### `invincibility-frames`
- **Vacuous stun-cap test (`main.swift:71-75`)**: `update(dt: 0.9)` expires `hitstun = 0.88` and resets `chain = 0` every iteration, so the test never reaches `chain >= 2` or tests the 40% floor.
- **Crash & negative damage (`Hurtable.swift:38-40`)**: Empty `comboScaling` traps out of bounds; negative `hit.damage` heals the victim while granting i-frames and advancing `chain`.
- **Missing pitfall helper (`README.md:85`)**: Pitfall 6 recommends clearing i-frames on death/respawn, but `Hurtable` leaves `iframes` and `hitstun` active on death with no `respawn()` method.
- **Media (`media/iframes-and-combo.png`)**: `"lands"` and `"ignored"` nearly collide in the top panel; bottom panel `"stun left (scaled for plot)"` lacks a secondary axis or scale note.

### `jump-physics`
- **Terminal-speed displacement overshoot (`Jump.swift:46-48`)**: While falling at `-terminalSpeed`, `dy = vy * dt - 0.5 * g * dt * dt` still adds `-0.5 * g * dt^2` each step.
- **Missing ground-probe pitfall (`Jump.swift:37-40`)**: Callers must suppress `grounded = true` while `vy > 0` on takeoff frame (as `main.swift:17` does), or line 37 zeroes `vy` and eats the jump.
- **Media clipping (`media/jump-arcs.png`)**: Orange `coyote jump` arc runs past the bottom plot axis (`y = -2`) to the image edge; blue/green/red curves start slightly above `y = 0`.

### `knockback-and-launch`
- **Unnecessary dt integration error (`Knockback.swift:58-59`)**: Discrete `pos += nextVel * dt` under-integrates travel distance by ~2.5% at 60 Hz vs 240 Hz; exact analytic step `pos += (vel - nextVel) / p.drag` eliminates frame-rate drift.
- **Hit-stop remainder dropped (`Knockback.swift:52-55`)**: Quantizes hit-stop duration to whole frames.
- **Unguarded parameters (`Knockback.swift:38`)**: `weight <= 0` or `drag <= 0` causes division by zero / infinite flight.
- **Media clipping (`media/knockback-trajectories.png`)**: Red `"stop"` label at `x = 2.5` is clipped off the right image border (`"stc"`), and upper `"stop"` labels sit outside the top plot frame.

### `melee-combo-system`
- **Diagram contradicts math (`media/combo-timeline.png`)**: Shows `"press in FIN: buffered"` at `t = 1.00` with a `0.15 s` buffer ending at `1.15` (before `FIN` ends at `1.17`), contradicting the red caption (`main.swift:65` pressed at `1.10`). Dashed lines at `0.10` and `0.50` slice through green text.
- **Edge-case bugs (`Combo.swift:41-63`)**: Empty `cfg.moves` crashes; pressing `dodge` on the exact frame `time >= m.total` fires `.dodgeCancelled` instead of `.ended`; large `dt` stepping completely over `[cancelFrom, cancelTo]` misses the cancel window; dodge inputs are not buffered.
- **Minor README inaccuracy (`README.md:18`)**: Attributes stopping after finisher to `cancelFrom == cancelTo` rather than `i + 1 < cfg.moves.count`.

### `squash-and-stretch`
- **No `dt` validation (`Squash.swift:26-38`)**: `dt <= 0` integrates backwards; a 2 s background hitch runs 480 synchronous substeps.
- **Division-by-zero / inversion (`Squash.swift:14, 43, 48`)**: `minAmount <= -1.0`, `maxSpeed <= 0`, or `refSpeed <= 0` produce inf/NaN/negative scale.
- **Missing 3D helper (`README.md:22`)**: README notes 3D `1 / sqrt(along)`, but `SquashSpring` only exposes 2D scales.

### `state-machines`
- **Composite start unresolved (`StateMachine.swift:23, 40`)**: `start()` enters `path(current)` without calling `resolve(current)`, leaving a composite start state un-descended.
- **Re-entrancy, cycles and retain cycles (`StateMachine.swift:7, 19-37, 44-55`)**: No event queue for re-entrant `send` inside callbacks; no cycle guard in `parent`/`initial`; Pitfalls should warn about `[weak self]` retain cycles in closure tables on `final class StateMachine`.
- **Missing media**: ASCII block only; would benefit from a rendered statechart.

### `tunnelling-swept-collision`
- **Degenerate segment NaN & zero normal (`Swept.swift:74-79, 85`)**: `a == b` yields `NaN`; circle center directly on segment yields `(0, 0)` normal.
- **Unguarded `substeps` (`Swept.swift:111-113`)**: `thinnestObstacle <= 0` traps on division by zero.
- **Media clipping (`media/tunnelling.png`)**: Panel B grey circles extend outside the top/bottom plot borders, and blue trajectory lines pass through annotation text.

### `tween-and-timeline`
- **Zero-duration trap (`Tween.swift:34`)**: `Int(local / duration)` crashes when `duration == 0`.
- **Infinite-repeat timeline stall (`Tween.swift:58, 97, 101`)**: `.infinity` adds `0` to `cursor`, leaving a loop-only `Timeline` with `duration == 0` so `TimelinePlayer.update` clamps `time` to `0` forever.
- **Markers at `t == 0` skipped (`Tween.swift:103`)**: `$0.time > prev` excludes `0` on the opening step.
- **Media readability (`media/timeline-gantt.png`)**: Track labels overlap curves and overflow narrow track bars.

---

## Area 2: `ai-spatial` (13 skills, 13/13 PASS)

### `behavior-tree`
- **Force-unwrap crash (`GuardExample.swift:45`)**: `w.lastSeenX!` inside a `memory: true` sequence crashes if external code clears `lastSeenX` while `.running`.
- **`Repeater(0, child)` off-by-one (`BehaviorTree.swift:124-139`)**: Still ticks `child` once when `times <= 0`. Clarify that each repeat takes one AI tick.
- **Hot-loop ARC churn & retain cycles (`BehaviorTree.swift:6, 20-28`)**: `Traceable` appends `String` names every tick; closure-holding class nodes warrant a `[weak self]` pitfall note.
- **Weak test (`main.swift:127`)**: `abs(w.guardX - 22) < 12` is too wide to verify arrival at `22`. No media diagram.

### `chunk-streaming`
- **Spawn forward-bias bug (`ChunkStreamer.swift:23, 41`)**: `lastPlayer` defaults to `(0, 0)`, creating a false velocity spike on frame 1 when spawning away from the origin.
- **In-flight slot leak (`ChunkStreamer.swift:78-92`)**: No `failLoad(_:)` or timeout recovery; a failed async iOS load leaks a `maxInFlight` slot permanently.
- **Redundant work & weak test (`ChunkStreamer.swift:47-58`, `main.swift:58`)**: Allocates a `Set<ChunkCoord>` every update; `first.x >= 0 || abs(first.x) <= 1` passes even when `first.x == -1`. `README.md:82` says event counts are under the picture, but `media/chunks.png` prints them at the top.

### `flow-field`
- **Saddle-point stall (`FlowField.swift:103-115, 146-150`)**: Bilinear `smoothDirection` can cancel to `.zero` near opposing walls, and `stepUnits` does not fall back to `cellDirection` when direction is zero.
- **Wall safety (`FlowField.swift:144-151`)**: `smooth == false` skips wall walkability check; `speed * dt > 1` tunnels across 1-cell walls.
- **Float32 ULP & flawed test (`FlowField.swift:87`, `main.swift:177`)**: `1e-5` tie epsilon fails above cost ~1000; gate-reopen test reopens *both* gates simultaneously. `media/flowfield.png` subtitle mentions `"Dark red = unreachable"` with no unreachable cells present.

### `formation-and-group-movement`
- **Frame-rate dependent damping & cadence (`Formation.swift:103, 138, 145`)**: Uses `min(1, 8 * dt)` instead of `1 - exp(-8 * dt)` and frame-counted `reassignEvery = 30` (doubles on 120 Hz ProMotion).
- **Crash hazards & per-frame allocs (`Formation.swift:36, 123-124, 138-141`)**: `.block(columns: 0)` and `reassignEvery <= 0` divide by zero; `slotOffsets` allocates twice per `step`.
- **Tautological test (`main.swift:89`)**: `A && B || B` reduces to `B`, leaving the x-spread clause dead code.
- **Caption direction mismatch (`README.md:8` vs `media/formation.png`)**: Text says turns north then west; y-down render turns south then west.

### `object-pooling`
- **Benchmark mismatch (`README.md:12, 34` vs `main.swift:14-37`)**: README compares "small struct bullets" against "Allocate and drop" and prints `"0.4x to 0.9x"`, but `main.swift` actually pits `Pool<Bullet>` (structs) against `[BulletObj]` (heap classes), the ratio does not match `0.62..1.0 ms` vs `0.63..0.97 ms`, and both heavy tests run `live.removeFirst(100)` (O(3000) shift) every frame.
- **Missing dense+sparse pool pattern (`ObjectPool.swift:68-75`)**: `updateAlive` scans dead slots too and does not pass `Handle` to the callback; documenting a packed dense-array + sparse-handle-table alternative would add major value. Missing `precondition(capacity >= 0)` and no chart media.

### `pathfinding-astar`
- **Non-transitive heap comparator (`AStar.swift:52-55`)**: Tolerance check `abs(x.f - y.f) > 1e-4` violates strict weak ordering; scale `h` by `1 + 1e-4` or quantize keys instead.
- **Per-search heap allocations (`AStar.swift:101-104`)**: Allocates 3 full-grid arrays per search; add reusable generation-stamped scratch buffers to Pitfalls.
- **Media (`media/astar.png`)**: Clean; closed mud cells appear purple without mention in the legend line.

### `perception-and-line-of-sight`
- **DDA float overshoot (`Perception.swift:41`)**: Grazing Float32 rays can step past `(ex, ey)` and march out of bounds.
- **Start-in-wall bug (`Perception.swift:79`)**: `cells.dropLast()` checks `cells.first`; use `.dropFirst().dropLast()`.
- **Missing `reset()` (`Perception.swift:88-98`)**: Needed for pooled enemies.
- **Media (`media/visibility.png`)**: Demo target path passes through a solid wall on the lower right, and the bottom yellow cone ray extends below the grid border.

### `quadtree`
- **False zero-allocation claim (`README.md:68` vs `Quadtree.swift:90, 103`)**: Both query methods allocate `var stack = [0]` per call, and every `Node` holds a heap `[Entry]` array.
- **Weak reuse test (`main.swift:81-90`)**: Checks `liveNodeCount == 1` instead of checking that backing `nodes.count` did not grow. Missing `capacity > 0` / `maxDepth >= 0` guards.

### `spatial-hash-grid`
- **Warm-rebuild reallocation (`SpatialHashGrid.swift:56-58`)**: `cellItems.count != pts.count` reallocates whenever entity count changes by 1 (contradicting README line 66); grow only when `cellItems.count < pts.count`.
- **Crash & naming (`SpatialHashGrid.swift:69-71`, `README.md:1`)**: Negative `radius` traps `x0...x1`. Clarify that the code is a dense uniform grid (`cols * rows` array), not a hash table, and note off-map border-cell pileup.

### `steering-behaviours`
- **Obstacle penetration bug (`Steering.swift:190`, `main.swift:127`, `media/flock.gif`)**: Uses `o.r + a.radius * 0.5` instead of `o.r + a.radius`, visibly clipping agents halfway into grey obstacles on frame 0 of `flock.gif`.
- **README vs code mismatch & dt bug (`Steering.swift:60, 178`)**: `wan` is not truncated to `maxForce` as claimed; `wanderAngle` jitter is unscaled by `sqrt(dt)`. Zero-division guards missing in `reaction`, `slowRadius`, `velocityCoherence`, and `spread`.

### `time-slicing-and-budgeting`
- **Re-entrancy index bug (`TimeSlicing.swift:51-54`)**: Holding index `bi` across `jobs[bi].step()` corrupts/crashes if a job cancels an earlier job or itself; track by `id`.
- **Guards & media (`TimeSlicing.swift:63-66`, `media/frametimes.png`)**: Missing `slices > 0` guard and negative-frame modulo handling; `frametimes.png` lacks y-axis ticks and x-axis frame labels.

### `utility-ai`
- **`minCommit` locks invalid actions (`UtilityAI.swift:68-75`)**: Does not bypass `minCommit` when the current action's score drops to `0` (e.g. shoot with 0 ammo).
- **Example logic bug (`UtilityAI.swift:115-118`)**: `flee` multiplies by `noAmmo`, so a near-death survivor with full ammo scores `0.0` for fleeing. Empty `actions` crashes.
- **Media collision (`media/utility.png`)**: Panel 3 title overlaps directly onto panel 2's decision strip.

### `wave-director`
- **Swarm splitting (`WaveDirector.swift:20, 62, 71-78`)**: `composition` flattens `groupSize = 3` swarms and `schedule` shuffles them apart across the entire wave.
- **Crash/loop hazards (`WaveDirector.swift:36-37, 55-64`)**: `breatherEvery <= 0`, `cost <= 0`, `groupSize <= 0`, all-zero weights, and `burstiness > 1` negative spawn times are unguarded.
- **Undocumented 0.9x span & media (`WaveDirector.swift:49`, `media/waves.png`)**: Compresses spawns into `0.9 * waveDuration`; `waves.png` lacks y-axis ticks and the white budget curve slices through green `"rest"` labels.

---

## Area 3: `rendering-math` (14 skills, 14/14 PASS)

### `frame-budget`
- **Redundant sorting (`FrameBudget.swift:17, 26-29`)**: `mean`, `missed`, and `hitches` all copy and sort the sample buffer unnecessarily (`hitches` sorts twice).
- **Missing ProMotion cadence (`README.md:27`, `FrameBudget.swift:37-40`)**: Models only fixed 60 Hz quantization instead of iOS ProMotion `CAFrameRateRange` steps (120/80/60/48/40/30/24 Hz); `presentedMs(workMs: 0)` returns `0`.
- **Media overlap (`media/frame-budget.png`)**: Top-right blue curve runs through its legend; bottom-left `frames` legend overlaps green `p50` line; threshold lines lack value labels.

### `frustum-culling`
- **MSL 32-byte `float3` padding trap (`cull.metal:10`)**: `struct InstanceBounds { float3 center; float radius; };` is 32 bytes in MSL, misreading packed 16-byte `SIMD4<Float>` Swift arrays; use `float4 centerAndRadius;` or `packed_float3`.
- **Infinite reverse-Z NaN (`Frustum.swift:35-43`)**: Divides by `simd_length(v.xyz)` without guarding zero length on an infinite far plane.
- **Media legibility (`media/culling-topdown.png`)**: Blue `"far"` label sits directly on an orange circle.

### `gpu-instancing-and-batching`
- **Struct size contradiction (`Instancing.swift:11-19` vs `README.md:17`)**: Doc comment says 32 bytes while README says 48 bytes; removing unnecessary `padding: SIMD2<Float>` achieves true 32-byte stride.
- **Silent key collision & missing bounds (`Instancing.swift:26`, `InstancedDraw.swift:24-29`, `instanced.metal:21`)**: `mesh * 1000 + material` collides when `material >= 1000`; `InstanceRing.upload` lacks `instances.count <= maxInstances` check; `instanced.metal` leaves transformed normals unnormalized under scale.
- **Media (`media/drawcalls-model.png`)**: Right panel `16.6 ms` label is struck through by the red line; `8.3 ms` label sits near `3 ms`.

### `level-of-detail`
- **Division guard & Metal pitfall (`Lod.swift:48-50`, `README.md:13, 21`)**: `crossFade` divides by `start - end` without guarding equality; add pitfall that per-LOD mesh/shader switches split instancing batches unless bucketed by `(mesh, material, lod)`.
- **Media (`media/lod-hysteresis.png`)**: Minor grammar `"1 switches"`; threshold lines lack inline labels.

### `overdraw-and-fillrate`
- **Apple TBDR details (`README.md:28, 30`, `Overdraw.swift:58`)**: Alpha-test `discard_fragment()` punch-through HSR behavior is documented Apple GPU behavior (not a guess); recommend submission order opaque -> alpha-tested -> translucent, and note `.rgba16Float` doubles tile memory (8 B/px) against the 32 KB on-chip tile limit.

### `post-processing-bloom`
- **Blur kernel energy gain (`bloom.metal:22-23`)**: `kWeights` sums to `1.035135` (+7.15% energy gain per 2D pass); renormalize or use genuine bilinear Gaussian offsets.
- **Undocumented exposure & missing gamma (`bloom.metal:38`)**: Unexplained `c *= 0.8;` and omitted linear-to-sRGB conversion.
- **Architecture mismatch (`Bloom.swift:49-56` vs `README.md:19`)**: Swift implements single-level full-res blur while README/render describe a 4-level pyramid. `sigma <= 0` yields NaN. `media/bloom.png` leaves slot 6 blank (good spot for an LDR-clamped comparison).

### `procedural-noise`
- **Missing ridged fBm (`Noise.swift` vs `README.md:26`)**: Documented and rendered, not implemented in Swift. `octaves <= 0` yields NaN.
- **Exact math marked as guess (`README.md:23`)**: Gustavson's simplex scale factor `70` is derived analytically for `sqrt(2)` gradients (not a guess).

### `quaternions-and-gimbal-lock`
- **Violates own Pitfall 2 (`Quat.swift:41, 58` vs `README.md:70`)**: Uses `2 * acosf(...)` despite warning against its precision loss near 0; switch to `2 * atan2f(length(xyz), abs(w))`. Zero-length axis/quat lacks guard.
- **Media clipping (`media/slerp-vs-nlerp.png`)**: Right caption clips off the right border; orange arrowhead overlaps `"t=0.62"`.

### `shadow-mapping-bias`
- **Missing near-plane check (`shadow.metal:28`)**: Checks `ndc.z > 1.0` but omits `ndc.z < 0.0`.
- **Exact size marked guess & angle guard (`README.md:31`, `Shadow.swift:29, 33`)**: `2048*2048*4 = 16 MiB` is exact; guard `elevation` near `0` or `pi/2`.

### `texture-atlas-packing`
- **Exact ASTC rates & missing iOS block pitfalls (`README.md:37, 80`)**: ASTC 4x4 = 8 bpp and 8x8 = 2 bpp are exact. Add two real iOS pitfalls: align atlas rects to ASTC block boundaries (4x4 / 8x8) to avoid cross-sprite block bleed, and align to `2^L` texels for mipmapped atlases. Guard `blit` bounds (`Atlas.swift:91-98`). Minor `"Left/Right"` caption mismatch in `media/atlas-and-seams.png`.

### `transform-hierarchy`
- **Negative-scale & cycle bugs (`Transform.swift:58-79`)**: `reparent(keepWorld:)` corrupts/NaNs mirrored transforms (det = -1) and divides by zero on zero scale; `add(_:)` lacks cycle protection and `removeFromParent()` is absent.

### `transparency-sorting`
- **WBOIT vs TBDR programmable blending (`README.md:36`)**: Clarify that WBOIT uses standard fixed-function per-attachment blending (RGBA16F accum + R8 revealage), whereas Apple TBDR programmable blending (`color(n)` / imageblocks) enables an exact on-chip k-buffer with zero DRAM round-trips.

### `uv-and-normals`
- **Unsupported iOS format & Metal UV origin (`README.md:19, 27, 31-32`, `Normals.swift:6, 12, 21`)**: `BC5` is macOS-only (use EAC RG11 or ASTC on iOS). Add Metal top-left UV origin (`MTKTextureLoader` default + `SRGB: false`) pitfall affecting bitangent sign and green-channel flip. Guard degenerate UV area and parallel tangent/normal NaNs.

### `z-fighting-and-depth-precision`
- **Unsupported iOS depth format & `.memoryless` (`README.md:13`)**: `depth24Unorm_stencil8` is macOS-only (iOS supports `.depth16Unorm`, `.depth32Float`, `.depth32Float_stencil8`); highlight `storageMode = .memoryless` + `storeAction = .dontCare` (0 bytes RAM on Apple TBDR single-pass depth).
- **`.ulp` artifact & chart clipping (`Depth.swift:39-41`, `media/depth-resolution.png`)**: `depthReverse.ulp` underestimates error near finite `far`; top chart curves extend below the bottom plot axis across the `1e0` tick label.

---

## Area 4: `systems-procedural-audio` (15 skills, 15/15 PASS)

### `audio-mixer-and-ducking`
- **Per-sample transcendentals & audio-thread race (`Mixer.swift:7-15, 28-36, 48-55`)**: Calls `exp`/`log10`/`pow` every sample instead of caching coefficients; mutable `final class Bus` has no thread-safety warning for `AVAudioEngine` render callbacks.
- **Limiter description mismatch (`README.md:67` vs `Mixer.swift:50-54`)**: Code clamps the *current* sample (0-sample latency hard step), not the next sample. Add iOS `AVAudioSession` interruption and Bluetooth HFP sample-rate change pitfalls.
- **Media overlap (`media/mixer-ducking.png`)**: Red `0 dB` line cuts through `"duck gain (dB)"` legend.

### `card-game-engine-core`
- **Turn-1 energy & self-redraw (`Cards.swift:68, 119-123, 129-135`)**: `turnNumber / 2 + 1` gives Player 1 two energy on their first turn; discarding a played card before `resolveQueue()` allows self-redraw on empty deck; `Game.hash` omits `delayed` effects and `rng` state. No diagram.

### `cellular-automata-caves`
- **Infinite retry loop (`Cave.swift:80-91` vs `README.md:55`)**: `while true` lacks the retry cap recommended in Pitfall 3; high `initialWall` hangs forever.

### `dialogue-and-quest-state`
- **Crash & flag validator bugs (`Dialogue.swift:28, 59-66, 69-81`)**: Force-unwraps `g.nodes[g.start]!`; checks unused `"!"` prefix instead of `Req.value`; hitting `stateLimit` reports unvisited nodes as `gated` with no `truncated` flag. No diagram.

### `difficulty-director`
- **Cold-start & hardcoded step (`Director.swift:41, 46-54`)**: Adjusts on encounter 1 before window fills; line 51 hardcodes `-0.05` instead of `-maxStepDown`; `stress` unclamped.
- **Media (`media/director.png`)**: Curves cut through legend; right panel title says `"8 encounter mean"` while code uses `windowSize = 5`; fractional integer ticks.

### `dungeon-generation-bsp`
- **Divide-by-zero & corridor note (`Bsp.swift:78-91`)**: Missing `minLeaf > 2 * margin` guard; note that `anyRoom` can carve corridors across unrelated rooms rather than linking nearest sibling rooms.

### `economy-sinks-and-faucets`
- **Hardcoded `/ 500` player count (`Economy.swift:89`)**: Corrupts deflation threshold whenever `p.players != 500`. Doc comment on line 84 says 20 days while code checks 20% of 1 day.
- **Media (`media/economy-balance.png`)**: Red curve slices through legend; broken spacing (`A nosinks`, `nosteering`, `Dsame`); fractional day ticks.

### `haptics-design`
- **Doc omission & priority starvation (`README.md:17-26`, `Haptics.swift:11, 33, 57-69`)**: `rumbleEngine` missing from README table; low-priority `uiTap`/`coin` spam can fill `globalCap` and starve priority 3/4 combat hits; warn to use monotonic `CACurrentMediaTime()`, never wall-clock `Date()`. No diagram.

### `loot-tables-and-pity`
- **Edge cases & doc numbers (`Loot.swift:21-29`, `README.md:39, 77`)**: `pick` recomputes total in O(n) and crashes on empty tables; trailing 0-weight entry reachable on float rounding; `1 / 0.006 = 166.7` (printed `166`); Pitfall 6 `"0.4 percent"` matches no table value.
- **Media (`media/loot-distribution.png`)**: Zero numeric X or Y tick labels on all 3 panels.

### `match3-board-resolver`
- **Infinite loops (`Match3.swift:46-54, 92-103`)**: `fillNoMatches` hangs if `colors <= 2`; `ensurePlayable` hangs on tiny boards (`2x2`). Note that calling `resolve` after shuffle silently destroys tiles. No diagram.

### `procedural-sfx-synth`
- **DC removal pops & explosion click (`synth.py:12-17, 45-55, 86-90`, `test_synth.py:16`)**: `normalize()` subtracts mean *after* ADSR, creating start/end clicks; `explosion()` lacks fade-in and ends at ~0.082; `adsr` truncates release if `a+d+r > 1`; `bitcrush(bits=1)` divides by zero; `test_synth.py` leaks `mkdtemp()`.
- **Media (`media/sfx-spectrograms.png`)**: Bottom waveform strips show aliased/signed bar artifacts (e.g. `coin` pinned below zero) instead of `[min, max]` envelopes; spectrogram Y-axis crops `6000 Hz` `hit` sweep at `4.3 kHz`.

### `progression-curves`
- **`fitPoly` ignores `base` rate (`Curves.swift:21-25, 42-45`)**: Hardcodes `base = 1` XP/min; `level(forXP:)` is `O(maxLevel log maxLevel)` instead of prefix sums.
- **Media (`media/progression-curves.png`)**: Fractional level ticks; stopping at level 30 hides the exponential crossover warning.

### `save-system`
- **Backup window & `JSONSerialization` hazards (`SaveSystem.swift:57, 62-72, 86-94`)**: `removeItem` then `copyItem` leaves a crash window without a valid backup and swallows disk-full errors; add `F_FULLFSYNC` + parent-dir `fsync` APFS note; `JSONSerialization` throws uncatchable ObjC exceptions on NaN/Inf; document `LoadResult.version` returning pre-migration version on upgrade vs current on `.fresh`. No diagram.

### `seeded-rng-and-determinism`
- **Overflow & fork hash mixing (`Rng.swift:28-38, 53-57`)**: `int(in:)` traps if `r.count > UInt32.max`; `fork(_:)` would better decorrelate short labels by passing `state ^ h` through `splitmix64`. No diagram.

### `wave-function-collapse-lite`
- **Globals, biased ties & bitmask cap (`Wfc.swift:26, 62, 65-75`)**: Hardcodes global `tileCount`/`weights` inside `solve`; tie-breaking `rng.below(2) == 0` biases toward bottom-right (use reservoir sampling); discards failed-branch `backtracks`; `(1 << UInt32(rules.count)) - 1` supports at most 31 tiles, not 32; note `rules[a][b]` is isotropic (directional rules needed for roads/pipes).
