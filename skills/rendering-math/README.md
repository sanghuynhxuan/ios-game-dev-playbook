# Rendering maths skills

Fourteen small, original, dependency-free skills for indie iOS games in Swift + Metal. Each folder has a README (what, when, maths, code walk-through, pitfalls, tests, experiments), CPU-testable Swift with a `main.swift` that prints `all checks PASS`, and a Python (numpy + Pillow) render script that writes images to `media/`. Shader topics also carry a `.metal` snippet.

| Skill | What | Run the tests | Render images |
|---|---|---|---|
| [quaternions-and-gimbal-lock](quaternions-and-gimbal-lock/README.md) | Quaternion maths, slerp vs nlerp, why Euler angles lock | `cd quaternions-and-gimbal-lock && swiftc -O Quat.swift main.swift -o t && ./t` | `python3 -B render.py` |
| [transform-hierarchy](transform-hierarchy/README.md) | Parent/child matrices, TRS order, dirty-flag world cache | `cd transform-hierarchy && swiftc -O Transform.swift main.swift -o t && ./t` | `python3 -B render.py` |
| [frustum-culling](frustum-culling/README.md) | Gribb-Hartmann planes for Metal depth, sphere and box tests | `cd frustum-culling && swiftc -O Frustum.swift main.swift -o t && ./t` | `python3 -B render.py` |
| [level-of-detail](level-of-detail/README.md) | Screen fraction LOD with hysteresis and triangle budgets | `cd level-of-detail && swiftc -O Lod.swift main.swift -o t && ./t` | `python3 -B render.py` |
| [texture-atlas-packing](texture-atlas-packing/README.md) | Shelf vs MaxRects packers, padding and edge bleed | `cd texture-atlas-packing && swiftc -O Atlas.swift main.swift -o t && ./t` | `python3 -B render.py` |
| [uv-and-normals](uv-and-normals/README.md) | Tangent space, normal map decode, green channel conventions | `cd uv-and-normals && swiftc -O Normals.swift main.swift -o t && ./t` | `python3 -B render.py` |
| [shadow-mapping-bias](shadow-mapping-bias/README.md) | Acne, slope-scaled bias, peter panning, PCF | `cd shadow-mapping-bias && swiftc -O Shadow.swift main.swift -o t && ./t` | `python3 -B render.py` |
| [z-fighting-and-depth-precision](z-fighting-and-depth-precision/README.md) | Depth resolution, reverse-Z, decal fighting | `cd z-fighting-and-depth-precision && swiftc -O Depth.swift main.swift -o t && ./t` | `python3 -B render.py` |
| [transparency-sorting](transparency-sorting/README.md) | Over blending, sorting, premultiplied alpha, weighted OIT | `cd transparency-sorting && swiftc -O Blend.swift main.swift -o t && ./t` | `python3 -B render.py` |
| [overdraw-and-fillrate](overdraw-and-fillrate/README.md) | Overdraw models, early-z, front-to-back, heat maps | `cd overdraw-and-fillrate && swiftc -O Overdraw.swift main.swift -o t && ./t` | `python3 -B render.py` |
| [gpu-instancing-and-batching](gpu-instancing-and-batching/README.md) | Instance buffers, draw call counts, ring buffers | `cd gpu-instancing-and-batching && swiftc -O Instancing.swift InstancedDraw.swift main.swift -o t && ./t` | `python3 -B render.py` |
| [frame-budget](frame-budget/README.md) | 16.6 and 8.3 ms budgets, percentiles, CPU/GPU split, thermal model | `cd frame-budget && swiftc -O FrameBudget.swift main.swift -o t && ./t` | `python3 -B render.py` |
| [post-processing-bloom](post-processing-bloom/README.md) | Soft-knee bright pass, separable blur, HDR composite | `cd post-processing-bloom && swiftc -O Bloom.swift main.swift -o t && ./t` | `python3 -B render.py` |
| [procedural-noise](procedural-noise/README.md) | Value, Perlin, simplex, fBm, domain warp | `cd procedural-noise && swiftc -O Noise.swift main.swift -o t && ./t` | `python3 -B render.py` |

## Notes

- **Metal snippets are not compile-checked.** The Metal toolchain was missing on the machine where these were written (`xcrun metal` reported a missing toolchain). Every `.metal` file is labelled "not compile-checked" in its first line; check them in Xcode before relying on them. All Swift files were compiled with `swiftc -O` and all tests pass. `InstancedDraw.swift` imports Metal and compiled.
- `_common/viz.py` is a small plotting and layout helper shared by the render scripts (it only needs numpy and Pillow).
- Run the render scripts from inside the skill folder. Remove the compiled `t` binary afterwards; none is committed.
- Constants marked as guesses in the READMEs (per-call CPU cost, thermal constants, tuning ranges) are starting points: measure on your device.
- More background: [visuals and lighting](../../docs/04-visuals-lighting-effects.md), [materials and light cookbook](../../docs/11-cookbook-materials-and-light.md).
