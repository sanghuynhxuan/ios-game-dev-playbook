# iOS Metal and audio

Four small, dependency-free Swift samples (`Foundation` and `simd` only) focused on Apple Silicon GPU architecture and interactive mobile audio: triple-buffered dynamic uniform rings with 256-byte alignment, Apple TBDR tile-memory and `.memoryless` bandwidth planning, beat/bar-quantized adaptive music stems and stingers, and 3D spatial audio panning with clamped Doppler and voice culling. Every folder has a README guide, original deterministic Swift code, a `main.swift` test suite printing `all checks PASS` (exiting 1 on failure), and `render.py` with committed visuals in `media/` where helpful.

Run any sample from its folder:
```sh
swiftc -O -swift-version 5 *.swift -o /tmp/skill && /tmp/skill
```

| Skill | One line | Run |
|---|---|---|
| [metal-command-ring-and-sync](metal-command-ring-and-sync/) | Triple-buffered frame slices, 256-byte alignment, linear bump allocator and race guard | `swiftc -O -swift-version 5 *.swift -o /tmp/s && /tmp/s` |
| [apple-tbdr-tile-budget-planner](apple-tbdr-tile-budget-planner/) | On-chip 32 KB/64 KB tile-memory estimator, `.memoryless` wins and 60/120 Hz DRAM bandwidth | same, plus `render.py` |
| [adaptive-music-and-stingers](adaptive-music-and-stingers/) | BPM beat/bar clock, quantized state switches, equal-power crossfades and intensity stems | same, plus `render.py` |
| [spatial-audio-3d-panning](spatial-audio-3d-panning/) | 3D distance rolloff, constant-power stereo pan, sound cones, clamped Doppler and voice culling | same, plus `render.py` |

Benchmarks in the READMEs were measured with `swiftc -O` on an Apple Silicon laptop class machine. Always verify TBDR tile usage and audio CPU load on your oldest target iPhone in Xcode Instruments.
