# Handoff for Next Agent (Round 3 / Astra Continuation)

Date: 2026-12-19
Repo: `ios-game-dev-playbook` (local branch `main`, local commits only, NOT pushed to remote)

## 1. What Is Done

Round 2 completed **100% of the 49 floor skills** plus **16 additional high-ROI gap-fill skills** (**65 new skills total**), bringing the library from **55 to 120 skills** across 14 areas. Every new skill compiles cleanly (`swiftc -O -swift-version 5`), prints `all checks PASS`, has all 42 rendered PNGs visually verified (< 400 KB, zero overlaps/clipping), and is committed locally (one commit per area):

1. `physics-camera-3d` (8 skills, 8 renders) - committed
2. `input-ui-onboarding` (10 skills, 4 renders) - committed
3. `genres` (11 skills, 8 renders) - committed
4. `live-ops-and-retention` (8 skills, 1 render) - committed
5. `rendering-effects-2` (8 skills, 8 renders, 6 `.metal` snippets) - committed
6. `netcode-lite` (4 skills, 3 renders) - committed
7. `gameplay-systems` (6 skills, 2 renders) - committed
8. `ios-metal-and-audio` (4 skills, 3 renders) - committed
9. `qa-tools-and-store` (2 skills, 1 render) - committed
10. `animation-and-rigging` (4 skills, 4 renders, 1 `.metal` snippet) - committed
11. Reports written and committed: [GAP_ANALYSIS.md](GAP_ANALYSIS.md), [REVIEW_NOTES.md](REVIEW_NOTES.md), [ROUND2_RESULTS.md](ROUND2_RESULTS.md), [HANDOFF.md](HANDOFF.md), and updated [skills/README.md](README.md) (120 skills).

Zero existing Round 1 skill folders, `docs/`, `samples/`, `assets/`, or `LICENSE-*` files were modified.

## 2. What Is Left (Ordered by Value for a Solo iOS Developer)

1. **Fix concrete bugs and chart defects in the original 55 Round 1 skills** (if your task permits editing existing folders; Round 2 was read-only on them). Full file+line list is in [REVIEW_NOTES.md](REVIEW_NOTES.md). Highest priority fixes:
   - `rendering-math/frustum-culling/cull.metal:10` (32-byte MSL `float3` padding vs 16-byte Swift `SIMD4`) and `Frustum.swift:35-43` (infinite reverse-Z zero-length normal NaN).
   - `rendering-math/post-processing-bloom/bloom.metal:22-23` (`kWeights` sums to `1.035135`, +7.15% energy gain per 2D pass).
   - `rendering-math/uv-and-normals` and `z-fighting-and-depth-precision` (correct macOS-only `BC5` and `depth24Unorm_stencil8` claims; add `.memoryless` TBDR note and Metal top-left UV pitfall).
   - `systems-procedural-audio/wave-function-collapse-lite/Wfc.swift` (hardcoded global `tileCount = 5`, biased tie-breaking, 31-tile `UInt32` mask limit).
   - `systems-procedural-audio/card-game-engine-core/Cards.swift` (turn-1 energy off-by-one, self-redraw before queue resolve).
   - `systems-procedural-audio/procedural-sfx-synth/synth.py` (DC mean subtraction after ADSR causing pops, clicky explosion release, aliased waveform plots).
   - `movement-combat/invincibility-frames/main.swift:71-75` (vacuous stun-cap test) and `ai-spatial/pathfinding-astar/AStar.swift:52-55` (non-transitive heap comparator).
   - Clipped/overlapping Round 1 charts (`dash-timeline.png`, `jump-arcs.png`, `knockback-trajectories.png`, `combo-timeline.png`, `tunnelling.png`, `slerp-vs-nlerp.png`, `depth-resolution.png`, `frame-budget.png`, `drawcalls-model.png`, `utility.png`, `waves.png`, `economy-balance.png`, `director.png`, `loot-distribution.png`).
2. **Offline Metal shader compile-check** (requires `xcodebuild -downloadComponent MetalToolchain` first): compile all 13 `.metal` files across `rendering-math` (6), `rendering-effects-2` (6), and `animation-and-rigging` (1) with `xcrun -sdk macosx metal -c <file> -o /dev/null`, fix any warnings/errors, and update their not-compile-checked labels.
3. **Round 3 high-value skills** (from [GAP_ANALYSIS.md](GAP_ANALYSIS.md) Tier 2, ordered by solo-dev ROI):
   - `ai-spatial/navmesh-and-funnel-smoothing` (convex polygon navmesh + Simple Stupid Funnel Algorithm)
   - `rendering-math/bvh-ray-acceleration` (SAH BVH construction + fast ray traversal)
   - `ios-metal-and-audio/dynamic-resolution-and-upscaling` (PID GPU-time render-scale governor + MetalFX jitter/reset rules)
   - `ios-metal-and-audio/metal-indirect-draw-culling` (compute frustum/LOD culling writing indirect draw arguments)
   - `physics-camera-3d/spline-tracks-and-roads` (arc-length Catmull-Rom splines, parallel-transport frames, banking and road ribbons)
   - `rendering-effects-2/sdf-2d-ui-and-shapes` (analytic 2D SDF primitives, anti-aliased `fwidth` borders and gauges)
   - `live-ops-and-retention/cloud-save-conflict-resolution` (three-way / monotonic-progress merge for iCloud/CloudKit conflicts)
   - `systems-procedural-audio/ecs-archetype-storage` (SoA dense archetype table + swap-remove + honest cache benchmark)
   - `rendering-effects-2/foliage-wind-and-instancing` (vertex trunk/leaf wind + player bend + TBDR alpha-to-coverage notes)
   - `live-ops-and-retention/leaderboard-anti-cheat-validation` (sanity bounds + replay checksum validation for Game Center)
4. **Update top-level `README.md`** (outside Round 2's allowed paths) when ready to publish: line 17 still says `55 skills`; update to the final total before pushing.

## 3. Known Issues and Environment Notes

- **Missing Metal Toolchain**: `xcrun -sdk macosx metal` fails on this machine with `missing Metal Toolchain`. All 7 new `.metal` files are clearly marked `// NOT COMPILE-CHECKED` on line 1 and in their READMEs.
- **Python environment**: `/usr/bin/python3` does not have `numpy`/`Pillow`; use a Python 3 with `numpy` and `Pillow` (for example Homebrew `python3 -B render.py`) when regenerating media. Always pass `-B` so no `__pycache__` lands in the repo.
- **Pre-existing grep note**: `samples/asc/asc_client.py` (untouched) has one pre-existing comment matching a secret-keyword grep; ignore that untouched file or ask before editing `samples/`.
- **Real-device numbers**: All new benchmarks were measured on an Apple Silicon laptop class machine; real iPhone GPU/thermal numbers are not measured.
- **Local commits only**: Nothing has been pushed to `origin/main`; keep `git push` gated on explicit user approval.

## 4. Exact Verification Commands

Run from the repo root:

```sh
# 1. Compile and test any single Swift skill (outputs binary outside repo)
cd skills/<area>/<skill> && swiftc -O -swift-version 5 *.swift -o /tmp/t_skill && /tmp/t_skill && rm -f /tmp/t_skill

# 2. Compile and test all Swift skills in an area
for d in skills/<area>/*/; do
  [ -f "$d/main.swift" ] || continue
  echo "=== $d ==="
  swiftc -O -swift-version 5 "$d"*.swift -o /tmp/t_skill && /tmp/t_skill && rm -f /tmp/t_skill || exit 1
done

# 3. Regenerate a skill's media without creating __pycache__
cd skills/<area>/<skill> && python3 -B render.py

# 4. Repo-wide hygiene grep (escaped patterns so this command never self-matches; must return 0 hits across skills/)
grep -rnE $'\xe2\x80\x94|\xe2\x80\x93|/[U]sers/|/[V]olumes/|@[g]mail|A[K]IA|B[E]GIN .*PRIVATE' skills/
find skills/ -name ".DS_Store" -o -name "__pycache__" -o -name "*.pyc"
find skills/ -path "*/media/*" -size +400k

# 5. Check Metal shaders once MetalToolchain is installed
for f in $(find skills/ -name "*.metal"); do
  xcrun -sdk macosx metal -c "$f" -o /dev/null && echo "OK $f" || echo "FAIL $f"
done
```

## 5. Format Rules (10 Lines)

1. 100% original text, code and generated media; never copy verbatim from third-party repos (credit ideas in `CREDITS.md`).
2. Zero private info: no personal names, absolute machine paths, keys, tokens, or emails (only `support@sanghuynhxuan.com`).
3. Zero em dash and zero en dash characters anywhere (use commas, colons, parentheses, or plain ASCII hyphen `-`).
4. Every skill `README.md` has exact sections: What it is / When to use / How it works (numbers + tuning table) / Code walk-through (20 to 40 lines) / Pitfalls (4+) / How we test it / Try this (3).
5. Mark every number `MEASURED` (run by you) or `GUESS` (starting value); label laptop benchmarks "Apple Silicon laptop class".
6. Dependency-free Swift (`Foundation` and `simd` only; no UIKit/Metal/SwiftUI in logic files), seeded RNG, explicit `dt`.
7. `main.swift` runs 8 to 16 meaningful `check(...)` assertions, exits 1 on failure, and prints `all checks PASS` last.
8. Visual skills include `render.py` (`numpy` + `Pillow` only) writing < 400 KB PNG/GIF to `media/`; inspect every image and fix overlaps/clipping.
9. Label `.metal` snippets `// NOT COMPILE-CHECKED` on line 1 (and in README) unless `xcrun -sdk macosx metal -c` passes.
10. Keep `skills/README.md` (descriptions < 110 chars) and area `README.md` updated; leave zero binaries, `__pycache__` or `.DS_Store`; commit locally one commit per area, never push.
