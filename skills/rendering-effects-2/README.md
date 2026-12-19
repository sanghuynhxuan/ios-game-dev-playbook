# Rendering effects 2

Eight small, dependency-free Swift samples (`Foundation` and `simd` only) covering stylized toon outlines, noise dissolve with HDR edge glow, analytic water shading, projected decals and blob shadows, ribbon trails, zero-allocation CPU particles, analytic sky with height fog, and screen-space ambient occlusion. Shader topics include `.metal` snippets labelled not compile-checked offline (missing Metal toolchain on the authoring machine). Every folder contains a README guide, deterministic Swift code, a `main.swift` test suite printing `all checks PASS`, and a `render.py` script producing its committed figure in `media/`.

Run any sample from its folder:
```sh
swiftc -O -swift-version 5 *.swift -o /tmp/skill && /tmp/skill
```

| Skill | One line | Run |
|---|---|---|
| [toon-outline-and-rim](toon-outline-and-rim/) | Quantized cel bands, Fresnel rim, distance-scaled inverted hull and depth/normal Sobel outlines | `swiftc -O -swift-version 5 *.swift -o /tmp/s && /tmp/s` |
| [dissolve-and-edge-glow](dissolve-and-edge-glow/) | 2D/3D fBm noise alpha-clip dissolve, remapped threshold, charred rim and HDR ACES burn edge | same, plus `render.py` |
| [water-surface](water-surface/) | Multi-wave Gerstner/sine normals, Beer-Lambert depth absorption, Schlick Fresnel and shore foam | same, plus `render.py` |
| [decals-and-projected-blobs](decals-and-projected-blobs/) | OBB decal projection with normal-angle wall cutoff and height-faded grounded blob shadows | same, plus `render.py` |
| [trails-and-ribbons](trails-and-ribbons/) | Ring-buffered billboarded trail strips, arc-length UVs, width taper and clamped hairpin miters | same, plus `render.py` |
| [particle-system-cpu](particle-system-cpu/) | Fixed-capacity O(1) swap-remove CPU particle pool, 3 emitters, lifetime curves and sub-emitters | same, plus `render.py` |
| [sky-and-fog](sky-and-fog/) | Analytic Rayleigh/Mie sky dome and linear/exp/height fog with aerial-perspective horizon match | same, plus `render.py` |
| [ssao-lite](ssao-lite/) | Hemisphere SSAO kernel, 4x4 noise rotation, range-check halo removal and 5x5 bilateral blur | same, plus `render.py` |

Note: `.metal` files (`toon.metal`, `dissolve.metal`, `water.metal`, `decal.metal`, `sky_fog.metal`, `ssao.metal`) are **not compile-checked** because `xcrun -sdk macosx metal` reported a missing Metal toolchain on the authoring machine; compile them in Xcode before production use.
