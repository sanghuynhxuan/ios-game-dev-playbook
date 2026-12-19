# ad-pacing-rules

## What it is

A deterministic interstitial and rewarded ad pacing engine in pure Swift (`Foundation` only). It enforces first-session FTUE grace periods (both elapsed time and minimum rounds), inter-ad cooldowns, rolling hourly and daily frequency caps, an explicit "never show an interstitial immediately after a player loss" protection rule, an optional loss-streak empathy lock, rewarded-ad pushback so players are not double-hit after opting into a video, and a hard `hasNoAdsEntitlement` override for interstitials that still permits voluntary rewarded ads.

## When to use / when not

Use this between your game-loop breakpoints (round end, menu transitions, revive prompts) and your ad mediation SDK so monetization rules live in one auditable, unit-tested place rather than scattered `if` statements across UI view controllers.

Do not use this to gate ad SDK preloading or waterfall caching: preload ads in the background before the breakpoint, and call `evaluate(kind:context:at:)` right when deciding whether to present the cached ad. Also do not ignore mediation SDK callbacks: only call `recordImpression(_:at:)` after the ad actually starts or finishes presenting, never when a fill fails.

## How it works

### Evaluation priority and player-respect rules

`evaluate(kind:context:at:)` separates voluntary `.rewarded` ads from forced `.interstitial` placements:

- **Rewarded opt-in (`.rewarded` + `.rewardedOptIn`):** Always returns `.allow`. Even players who purchased "Remove Ads", are still inside FTUE grace, just lost a round, or recently saw an interstitial can voluntarily tap a "Watch Ad for 2x Coins / Revive" button.
- **Interstitial (`.interstitial` + `.afterWin` / `.afterLoss` / `.menuBreak`):** Evaluates every rule in priority order and collects all active blocking reasons into `allBlockReasons` (with `primaryBlockReason` set to the highest-priority block for analytics funnels):
  1. `hasNoAdsEntitlement` -> `.noAdsEntitlement`
  2. `blockImmediatelyAfterLoss && context == .afterLoss` -> `.postLossProtection`
  3. `consecutiveLosses >= lossStreakEmpathyThreshold && context != .afterWin` -> `.lossStreakEmpathy(consecutiveLosses:)`
  4. `nowUnix - firstSessionTimestamp < ftueGraceSeconds` -> `.ftueGraceTime(remainingSeconds:)`
  5. `completedRounds < ftueGraceRounds` -> `.ftueGraceRounds(remainingRounds:)`
  6. `nowUnix < nextInterstitialAllowedAt` -> `.interstitialCooldown(remainingSeconds:)`
  7. Impressions in rolling `[nowUnix - 3_600, nowUnix]` `>= hourlyInterstitialCap` -> `.hourlyCapReached`
  8. Impressions in rolling `[nowUnix - 86_400, nowUnix]` `>= dailyInterstitialCap` -> `.dailyCapReached`

### Rewarded pushback (no double-hit)

When `recordImpression(.rewarded, at: nowUnix)` is called, it pushes back `nextInterstitialAllowedAt`:

```text
nextInterstitialAllowedAt = max(nextInterstitialAllowedAt, nowUnix + rewardedPushbackSeconds)
```

If a player watches a 30-second rewarded revive video and then wins the level 20 seconds later, they will not be immediately hit with a forced interstitial.

### Tuning and measured telemetry

| Parameter / Metric | Value | Status | Notes |
|---|---|---|---|
| `ftueGraceSeconds` / `ftueGraceRounds` | `300` s / `3` rounds | GUESS | Protects Day-0 onboarding before first forced interruption |
| `interstitialCooldownSeconds` | `120` s | GUESS | Typical casual baseline; raise to 180-240 s for puzzle/strategy |
| `rewardedPushbackSeconds` | `120` s | GUESS | Eliminates back-to-back rewarded + interstitial fatigue |
| `hourlyInterstitialCap` / `dailyInterstitialCap` | `4` / hr, `15` / 24h | GUESS | Rolling windows prevent burst spikes at clock boundaries |
| `lossStreakEmpathyThreshold` | `3` consecutive losses | GUESS | Pauses menu-break interstitials until the player wins again |
| 1,000-round seeded sim (58% win, 18% rew opt-in) | `105` interstitials, `192` rewarded, `418` loss-blocked, `273` cooldown, `201` cap, `3` FTUE | MEASURED | From `main.swift` simulation (`seed = 0xAD5_2026`) |
| Evaluation throughput (`-O`, 200k evals) | `99.5 ns/eval` | MEASURED | With 10 rolling impressions in history, Apple Silicon laptop class |

## Code walk-through

The core interstitial gate in `AdPacingEngine.evaluate(kind:context:at:)` (`AdPacingEngine.swift`):

```swift
var reasons: [AdBlockReason] = []

if state.hasNoAdsEntitlement {
    reasons.append(.noAdsEntitlement)
}
if config.blockImmediatelyAfterLoss && context == .afterLoss {
    reasons.append(.postLossProtection)
}
if config.lossStreakEmpathyThreshold > 0
    && state.consecutiveLosses >= config.lossStreakEmpathyThreshold
    && context != .afterWin
{
    reasons.append(.lossStreakEmpathy(consecutiveLosses: state.consecutiveLosses))
}

let elapsedSinceInstall = nowUnix - state.firstSessionTimestamp
if elapsedSinceInstall < config.ftueGraceSeconds {
    reasons.append(.ftueGraceTime(remainingSeconds: config.ftueGraceSeconds - elapsedSinceInstall))
}
if state.completedRounds < config.ftueGraceRounds {
    reasons.append(.ftueGraceRounds(remainingRounds: config.ftueGraceRounds - state.completedRounds))
}
if nowUnix < state.nextInterstitialAllowedAt {
    reasons.append(.interstitialCooldown(remainingSeconds: state.nextInterstitialAllowedAt - nowUnix))
}

let hourCount = rollingCount(windowSeconds: 3_600, at: nowUnix)
if hourCount >= config.hourlyInterstitialCap {
    reasons.append(.hourlyCapReached(count: hourCount, cap: config.hourlyInterstitialCap))
}
let dayCount = rollingCount(windowSeconds: 86_400, at: nowUnix)
if dayCount >= config.dailyInterstitialCap {
    reasons.append(.dailyCapReached(count: dayCount, cap: config.dailyInterstitialCap))
}
return reasons.isEmpty ? .allow : .block(reasons)
```

Collecting every active block reason rather than early-returning makes telemetry debugging straightforward: you can inspect both the primary blocker and whether FTUE or frequency caps were also active at the same moment.

## Pitfalls

1. **Showing an interstitial right after a loss.** Frustration peaks at defeat; stacking an unskippable ad on top of a loss screen causes immediate rage-quits and hurts Day-1 retention far more than the single impression earns.
2. **Double-hitting players after a rewarded ad.** If you only update the interstitial timer on interstitial impressions, a player who voluntarily watches a rewarded video gets slammed by an interstitial on the very next win screen. Always push `nextInterstitialAllowedAt` forward on `.rewarded` impressions.
3. **Disabling rewarded ads when `hasNoAdsEntitlement` is true.** Players buy "Remove Ads" to stop forced interruptions, not to lose optional bonus chests or revives. Gate only `.interstitial` with `hasNoAdsEntitlement`.
4. **Resetting hourly caps on fixed clock boundaries (top of the hour).** A fixed hourly reset lets 4 ads fire at `13:55-13:59` and 4 more at `14:01-14:05` (8 ads in 10 minutes). Rolling 3,600 s and 86,400 s windows eliminate boundary bursts.
5. **Recording an impression before the ad actually shows.** If mediation fails to fill or the player backgrounds the app, calling `recordImpression` prematurely wastes their cap and cooldown without delivering an ad.

## How we test it

Compile and run with:

```bash
swiftc -O -swift-version 5 AdPacingEngine.swift main.swift -o /tmp/t_ad_pacing && /tmp/t_ad_pacing && rm -f /tmp/t_ad_pacing
```

`main.swift` runs 12 checks covering: FTUE grace time and round gates, post-win allow after grace passes, strict post-loss interstitial block, 3-loss empathy lock clearing on next win, cooldown enforcement and exact expiry, rolling 1-hour cap opening after 3,600 s, rolling 24-hour cap opening after 86,400 s, rewarded opt-in bypassing cooldown and FTUE, rewarded ad pushing back next interstitial timer, `hasNoAdsEntitlement` blocking interstitials while allowing rewarded opt-in, multi-reason diagnostics in `allBlockReasons`, and deterministic 1,000-round session simulation.

Expected last line: `all checks PASS (12)`.

## Try this

1. Set `rewardedPushbackSeconds: 0` in the 1,000-round simulation in `main.swift` and measure how many extra interstitials fire (and how much `blkCool` drops) when rewarded videos no longer reset the interstitial timer.
2. Add a per-session interstitial cap (resetting when the gap between rounds exceeds 30 minutes) alongside the rolling hourly and daily caps.
3. Vary `lossStreakEmpathyThreshold` between `2`, `3`, and `0` (disabled) and log how often `.menuBreak` placements are suppressed for players with a 40% win rate.
