# QA tools and store checks

Two small, dependency-free Swift samples covering headless Monte Carlo balance verification with Wilson confidence intervals, and offline App Store Connect metadata, ASO keyword, screenshot and version linting. Every folder has a README guide, original deterministic Swift code (`Foundation` only), a `main.swift` test suite printing `all checks PASS` (exiting 1 on failure), and `render.py` with committed visuals in `media/` where helpful.

Run any sample from its folder:
```sh
swiftc -O -swift-version 5 *.swift -o /tmp/skill && /tmp/skill
```

| Skill | One line | Run |
|---|---|---|
| [balance-simulation-and-monte-carlo](balance-simulation-and-monte-carlo/) | Seeded Monte Carlo runner, Wilson 95% CIs, p10/p50/p90/p99 percentiles and regression gate | `swiftc -O -swift-version 5 *.swift -o /tmp/s && /tmp/s`, plus `render.py` |
| [store-metadata-and-aso-lint](store-metadata-and-aso-lint/) | Offline ASC locale char limits, ASO keyword waste, reject-word, screenshot and version linter | same |

All statistical thresholds and ASO limits marked GUESS or policy-based should be re-checked against current Apple App Store Connect guidelines before submission.
