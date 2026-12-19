# Live ops and retention

Eight small, dependency-free Swift samples covering daily streaks, notification scheduling, pure IAP state machines, fair ad pacing, telemetry schemas, deterministic A/B bucketing, safe remote config and main-thread hang watchdogs. Every folder contains a README guide, deterministic Swift code (`Foundation` only), and a `main.swift` test suite printing `all checks PASS` (exiting 1 on failure).

Run any sample from its folder:
```sh
swiftc -O -swift-version 5 *.swift -o /tmp/skill && /tmp/skill
```

| Skill | One line | Run |
|---|---|---|
| [daily-reward-and-streak](daily-reward-and-streak/) | Calendar-day streak, streak-freeze tokens, cycle wrap and clock-rollback/timezone guards | `swiftc -O -swift-version 5 *.swift -o /tmp/s && /tmp/s` |
| [notification-scheduling-logic](notification-scheduling-logic/) | Quiet-hours midnight wrap shifting, daily/weekly caps, dedup and category opt-outs | same |
| [iap-state-machine](iap-state-machine/) | StoreKit-free purchase FSM, Ask-to-Buy pending, idempotent ledger, restore and refunds | same |
| [ad-pacing-rules](ad-pacing-rules/) | FTUE grace, cooldowns, hourly/daily caps, never-after-loss rule and no-ads override | same |
| [analytics-event-schema](analytics-event-schema/) | Snake-case schema validator, PII redaction, deterministic sampling and bounded flush queue | same |
| [ab-test-bucketing](ab-test-bucketing/) | Stable 64-bit hash bucketing, zero-churn ramps, mutual-exclusion layers and chi-squared check | same, plus `render.py` |
| [remote-config-and-feature-flags](remote-config-and-feature-flags/) | Safe defaults overlay, range clamping, SemVer gating, kill-switches and atomic rollback | same |
| [crash-and-hang-watchdog-design](crash-and-hang-watchdog-design/) | Fixed breadcrumb ring buffer, hitch/soft/fatal hang FSM and background pause suppression | same |

All policy defaults marked GUESS (cooldowns, caps, hang thresholds) should be tuned per game and verified against player retention cohorts.
