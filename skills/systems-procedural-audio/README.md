# Systems, procedural generation and audio

Fifteen small, tested building blocks for iOS games written in Swift (Foundation only) plus one Python audio synth. Every folder has a README (what, when, how, code, pitfalls, tests, experiments), a `main.swift` or test script that prints `all checks PASS`, and media where the topic is visual or audible. All code is original and uses seeded randomness, so results are reproducible.

Run any Swift skill from its folder: `swiftc -O *.swift -o /tmp/skill && /tmp/skill` (use `-swift-version 5` if your compiler defaults to Swift 6 strict concurrency).

| Skill | One line | Run |
|---|---|---|
| [save-system](save-system/) | Versioned save, migration chain, atomic write, backup fallback | `swiftc -O *.swift -o /tmp/s && /tmp/s` |
| [seeded-rng-and-determinism](seeded-rng-and-determinism/) | PCG32, forkable streams, replay-safe randomness | same, inside the folder |
| [loot-tables-and-pity](loot-tables-and-pity/) | Weighted drops, soft and hard pity, 100k drop simulation | same, plus `render.py` for the chart |
| [progression-curves](progression-curves/) | XP curves fitted to time-to-level targets, stat scaling | same, plus `render.py` |
| [economy-sinks-and-faucets](economy-sinks-and-faucets/) | Currency flow sim, inflation detector, upkeep controller | same, plus `render.py` |
| [dungeon-generation-bsp](dungeon-generation-bsp/) | BSP rooms and corridors with a flood fill connectivity proof | same, plus `render.py` |
| [cellular-automata-caves](cellular-automata-caves/) | Smoothed noise caves, keep the largest region | same, plus `render.py` |
| [wave-function-collapse-lite](wave-function-collapse-lite/) | Adjacency constraint solver with propagation and backtracking | same, plus `render.py` |
| [match3-board-resolver](match3-board-resolver/) | Matches, gravity, refill, cascades, deadlock reshuffle | same |
| [card-game-engine-core](card-game-engine-core/) | Zones, effect queue, turn phases, deterministic replay | same |
| [dialogue-and-quest-state](dialogue-and-quest-state/) | Flag gated dialogue graph, quest status, graph checker | same |
| [procedural-sfx-synth](procedural-sfx-synth/) | Jump, coin, hit, laser, explosion from math (Python, numpy) | `python3 test_synth.py` and `python3 make_sfx.py media` |
| [audio-mixer-and-ducking](audio-mixer-and-ducking/) | dB buses, sidechain ducking, peak limiter | same as Swift, plus `render.py` |
| [haptics-design](haptics-design/) | Event to haptic pattern table, intensity scaling, rate limiting | same |
| [difficulty-director](difficulty-director/) | Adaptive difficulty with rails, no hidden cheating | same, plus `render.py` |

The `render.py` scripts read data written by `<binary> dump <dir>` and need Python 3 with numpy and Pillow.

Related material in this repo: [audio and video](../../docs/05-audio-video.md), [balance and performance](../../docs/09-balance-and-performance.md), [balance bots](../../samples/balance-bots/), [audio samples](../../samples/audio/).
