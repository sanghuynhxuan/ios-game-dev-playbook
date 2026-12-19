# Netcode lite

Four small, dependency-free Swift samples covering lockstep determinism, client-side prediction and server reconciliation, snapshot interpolation with bounded extrapolation, and GGPO-style rollback netcode. Every folder has a README guide, original deterministic Swift code (`Foundation` only), a `main.swift` test suite printing `all checks PASS` (exiting 1 on failure), and `render.py` with committed charts in `media/` where helpful.

Run any sample from its folder:
```sh
swiftc -O -swift-version 5 *.swift -o /tmp/skill && /tmp/skill
```

| Skill | One line | Run |
|---|---|---|
| [lockstep-determinism-checklist](lockstep-determinism-checklist/) | Fixed-point Q16.16 math, sorted entity iteration, input-delay queue and per-tick FNV-1a desync check | `swiftc -O -swift-version 5 *.swift -o /tmp/s && /tmp/s` |
| [client-prediction-and-reconciliation](client-prediction-and-reconciliation/) | Client input ring, authoritative server rewind/replay and error smoothing under RTT and 15% loss | same, plus `render.py` |
| [snapshot-interpolation](snapshot-interpolation/) | Timestamped snapshot buffer, cubic Hermite and shortest-arc yaw lerp, and bounded dead reckoning | same, plus `render.py` |
| [rollback-basics](rollback-basics/) | Circular state buffer, remote input prediction, misprediction rewind and input-delay tradeoff sweep | same, plus `render.py` |

Benchmarks in the READMEs were measured with `swiftc -O` on an Apple Silicon laptop class machine. Latency budgets and delay settings marked GUESS should be tested over real cellular and Wi-Fi links (e.g. Apple Network Link Conditioner).
