# Idle game offline progress

## What it is

An idle and incremental game economy core built from three interlocking modules: (1) `BigNum`, a normalized base-10 floating representation (`mantissa` in `[1, 10)` + `exponent: Int64`) that computes arithmetic, powers, comparisons, and human suffixes (`K`/`M`/`B`/`T`/scientific) far past IEEE-754 `Double` overflow (`1e308`); (2) geometric generator cost scaling (`base * growth^owned`) with an O(1) closed-form `buyMax` solver refined to exact single-purchase parity; and (3) an offline progress simulator with an 8-hour hard cap, a continuous diminishing-return efficiency curve past 2 hours, and a multi-layer clock-tamper guard.

## When to use / when not

Use this pattern for clickers, incremental tycoons, idle RPGs, or any mobile game that awards resource accumulation while closed and lets players scale currencies past `1e308` or buy thousands of generator levels in a single tap.

Do not use `BigNum` where exact integer penny precision is required (real-money ledgers, PvP trading houses, or inventory counts that fit safely in `Int64`). Keep `BigNum` for unbounded soft currencies and use exact `Int64` for hard/premium currencies.

## How it works

1. **Overflow-free `BigNum` arithmetic.** Every non-zero value is normalized to `mantissa * 10^exponent` with `1 <= |mantissa| < 10`. Multiplication adds `Int64` exponents (`1e500 * 1e500 = 1.00e1000`), powers compute `log10` and split into integer exponent + fractional mantissa, and addition short-circuits when `|expA - expB| > 16` (beyond IEEE-754 53-bit significand resolution) so huge-plus-tiny sums never lose precision or underflow.
2. **Closed-form geometric `buyMax`.** With unit `n` costing `c_n = base * r^n`, the total cost to buy `k` units starting at `owned` is:

```
totalCost(k) = nextCost * (r^k - 1) / (r - 1)
```

Inverting this inequality gives the affordable count in O(1) time regardless of whether `k = 5` or `k = 9,854`:

```
k = floor( log10( 1 + (currency / nextCost) * (r - 1) ) / log10(r) )
```

A quick `+/-1` boundary check (`while costForBulk(k + 1) <= currency` and `while costForBulk(k) > currency`) eliminates floating-point rounding drift at exact boundary budgets.

3. **Diminishing-return offline curve and tamper guards.** Elapsed time `t` is first vetted against clock tampering:
   - Negative wall-clock deltas (`< -1 s`) flag `.backwardClockJump` and award `0`.
   - Same-boot monotonic uptime mismatches (`wallDelta - monoDelta > 60 s`) flag `.monotonicClockMismatch` and fall back to the trustworthy monotonic delta.
   - Unverified forward jumps beyond `30 days` without a server timestamp flag `.suspiciousForwardJump` and clamp to a conservative `1-hour` quarantine cap (`quarantineCapSeconds`).
   - Verified deltas clamp at `hardCapSeconds = 8 h`. Up to the `2 h` knee (`7,200 s`), offline production runs at 100% rate. Past `2 h`, marginal efficiency decays as `sqrt(knee / s)`, integrating cleanly to:

```
effectiveSeconds(t) = knee + 2 * sqrt(knee) * (sqrt(t) - sqrt(knee))   for knee < t <= 8h
```

This yields `2.00 h` effective time for `2 h` offline, `3.66 h` (`91.4%` avg) for `4 h`, and exactly `6.00 h` (`75.0%` avg) at the `8 h` cap.

### Parameters and measured verification results

| Parameter / Metric | Value | Kind | Notes |
|---|---|---|---|
| `growthRate` (`r`) | `1.15` | GUESS | Standard incremental exponential cost curve |
| `hardCapSeconds` / `fullEfficiencyKneeSeconds` | `8 h` (`28,800 s`) / `2 h` (`7,200 s`) | GUESS | Encourages periodic check-ins without punishing sleep |
| `monotonicToleranceSeconds` / `suspiciousForwardThreshold` | `60 s` / `30 days` | GUESS | Allows normal NTP drift while catching manual jumps |
| `BigNum(1e500) * BigNum(1e500)` | `1.00e1000` | MEASURED | Zero overflow past IEEE-754 `1e308` limit |
| `buyMax` exact loop parity (21 budget x owned cases) | `21 / 21` exact matches | MEASURED | Matches iterative purchase loop on every case |
| `buyMax` at `1e600` budget (`r = 1.15`, `base = 10`) | `9,854` units in O(1) | MEASURED | Apple Silicon laptop class, exact upper bound |
| Diminishing offline yield (`1 h` / `4 h` / `8 h` / `24 h`) | `1.00 h` / `3.66 h` / `6.00 h` / `6.00 h` | MEASURED | Strictly concave past 2h, flat past 8h cap |

## Code walk-through

The O(1) `buyMax` solver in `IdleGameEconomy.swift` combines `BigNum.log10Value` with exact boundary refinement:

```swift
public func buyMax(currency: BigNum) -> (count: Int64, totalCost: BigNum) {
    let first = nextUnitCost
    if currency < first { return (0, .zero) }

    let rMinus1 = BigNum(growthRate - 1.0)
    let inner = (currency / first) * rMinus1 + .one
    let kDouble = inner.log10Value / log10(growthRate)
    var k = max(Int64(1), Int64(floor(kDouble)))

    // Precision refinement guards against log10 rounding off-by-one at exact boundaries
    while costForBulk(count: k + 1) <= currency {
        k += 1
    }
    while k > 0 && costForBulk(count: k) > currency {
        k -= 1
    }
    return (k, costForBulk(count: k))
}
```

- Because `inner.log10Value` operates on `log10(mantissa) + Double(exponent)`, it never overflows even when `currency` is `1e600` or `1e50000`.
- The two `while` guards run at most 1 to 2 iterations and eliminate the classic idle-game bug where a "Buy Max" button flashes affordable yet fails when tapped because `floor(log10(...))` rounded up by `1e-15`.
- `costForBulk` uses the same geometric series formula as `purchaseBulk`, guaranteeing the previewed price and deducted price always agree.

## Pitfalls

1. **Relying on native `Double` for late-game currencies.** Once production reaches `1e308`, `Double` silently turns into `.infinity`, breaking every cost comparison and corrupting save files permanently. Adopt a `(mantissa, exponent)` struct from day one.
2. **Looping one-by-one for "Buy Max".** An iterative purchase loop works fine at `k = 50` and freezes the main thread for seconds after a prestige multiplier drops `1e600` currency (`k = 9,854+`). Use the closed-form geometric series formula plus a `+/-1` check.
3. **Trusting `Date()` alone for offline progress.** Players on iOS can toggle "Set Automatically" off, advance the system clock by a year, reopen the app, and claim infinite offline earnings. Always pair wall-clock deltas with monotonic uptime (`ProcessInfo.processInfo.systemUptime`) for same-boot sessions, hard caps, and server-time verification when online.
4. **Silently discarding `BigNum` subtraction cancellation.** When subtracting two nearly equal `BigNum` values (`1.0000000000000002e50 - 1.0e50`), floating-point noise can leave a tiny bogus residual like `2.2e34` instead of zero. Zero out sums whose magnitude falls below `1e-15 * abs(big.mantissa)`.
5. **Discontinuous offline efficiency steps.** Dropping efficiency abruptly from 100% to 20% at an arbitrary cutoff can feel jarring or confusing in the summary UI. Integrating a continuous marginal curve like `sqrt(knee / s)` keeps effective time smooth and easy to explain (`2h -> 2h`, `8h -> 6h`).

## How we test it

Compile and run the 12 verification checks:

```
swiftc -O -swift-version 5 IdleGameEconomy.swift main.swift -o /tmp/t_idle && /tmp/t_idle && rm -f /tmp/t_idle
```

`main.swift` verifies: `1e500 * 1e500 == 1.00e1000` without overflow; addition across 700-order-of-magnitude exponent gaps; formatting across `K`, `M`, `B`, `T`, and scientific notation (`3.10e42`, `1.00e1000`); exact parity between closed-form `buyMax` and iterative single-unit purchasing across 21 cases; `buyMax` buying `9,854` units at `1e600` currency in O(1); linear 100% offline yield inside the 2h knee; strictly sub-linear diminishing yield at 4h (`3.66 h`) and 8h (`6.00 h`); 24h capping identically to 8h; backward clock jumps returning `0` with `.backwardClockJump`; monotonic uptime mismatches falling back to true monotonic delta with `.monotonicClockMismatch`; unverified `+1 year` jumps flagging `.suspiciousForwardJump` and quarantine-capping while trusted server deltas override cleanly; and bit-exact determinism.

## Try this

1. Add a `prestigeMultiplier` (`BigNum`) that scales from `lifetimeEarned.powDouble(0.35)` and verify that resetting generators while keeping the multiplier accelerates `buyMax` counts on the next run.
2. Extend `BigNum.formatted()` with engineering suffixes (`aa`, `ab`, `ac`, ...) every 3 orders of magnitude above `T` (`1e15`) and add a check confirming `1e18` formats as `1.00ab`.
3. Add a multi-generator offline tick simulator where unlocking an auto-buyer purchases generators every 10 minutes during an offline window, and compare its yield against the static-rate `OfflineProgressSimulator`.
