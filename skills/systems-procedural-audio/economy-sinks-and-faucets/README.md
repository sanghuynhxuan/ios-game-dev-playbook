# economy-sinks-and-faucets

## What it is

A small currency flow model: **faucets** create gold (quests, drops, login bonus), **sinks** destroy it (repair, consumables, upgrades, fees). A simulation of 500 players with different play intensity, a ledger that must reconcile to the last coin, a flow based inflation and deflation detector, and a feedback controller that steers a daily upkeep fee.

![balance over time](media/economy-balance.png)

Red: no sinks, gold piles up forever. Blue: balanced. Green: sinks too hungry, players are broke. Purple: faucets are fine but the upgrade sink is finite and runs out. Orange: same economy with the upkeep controller (right panel is its output).

## When to use / when not

Use it for any game with a soft currency you can earn and spend over weeks: RPGs, idle games, tycoon, crafting, battle pass coins. Run it before launch and before each event that adds a faucet.

Not for hard currency tied to real money (needs accounting, not a sim). Not for pure player to player markets with price discovery (you need agents with preferences; this model has fixed prices).

## How it works

Per player per day: `earn = dailyEarn * intensity * noise + loginBonus`. Intensity is lognormal (sigma 0.5), so the heaviest players earn 3 to 4 times the median. Sinks: repair takes 15 percent of earnings, consumables take `15 * intensity`, and an upgrade is bought whenever it is affordable, costing `500 * 1.03^n`, with a cap on how many exist.

Health is judged on **flow**, not balance: `sinkRatio = sinks / faucets` over the last 30 days. Balances lag, flow does not.

| Reading | Meaning | Action |
|---|---|---|
| ratio under 0.85 | Inflating: supply grows | Add or price up sinks, trim faucets |
| 0.85 to 1.1 | Stable | Watch |
| ratio about 1 and mean balance under 20 percent of one day of income | Deflating: players are broke | Cut costs, raise faucets |

Measured here: no sinks 0 percent, balanced 99.2 percent, finite sink without steering 27.8 percent, controller 122 percent while it drains the surplus (it overshoots, then settles).

Rules of thumb (starting guesses, tune on telemetry):

| Item | Guess |
|---|---|
| Healthy sink/faucet ratio | 0.9 to 1.05 per week |
| Mean balance | 10 to 30 days of median income |
| Controller gain | 0.003 per day per unit of relative error, upkeep clamped to 0 to 10 percent |
| Rich player sink | Something that scales with wealth (upkeep, tax, luxury items) |

## Code walk-through

```swift
for i in 0..<p.players {
    let earn = p.dailyEarn * intensity[i] * (0.8 + 0.4 * rng.unit()) + p.loginBonus
    res.ledger.faucet += earn
    var spend = earn * p.repairShare + min(bal[i], p.consumables * intensity[i])
    bal[i] += earn
    spend += fee * bal[i]                                  // upkeep on stock, steerable
    let upCost = p.upgradeBase * pow(p.upgradeGrowth, Double(upgrades[i]))
    if upgrades[i] < p.maxUpgrades && bal[i] - spend >= upCost { spend += upCost; upgrades[i] += 1 }
    spend = min(spend, bal[i])
    bal[i] -= spend; res.ledger.sink += spend
}
// controller: raise upkeep when mean balance is above target
fee = min(0.1, max(0, fee + 0.003 * (mean - target) / target))
```

The ledger identity `opening + faucets - sinks == closing supply` is asserted in every scenario. If it ever fails you have a bug that creates or deletes money.

## Pitfalls

1. **Sinks that run out.** Fixed content (a finite list of upgrades) stops absorbing gold. Scenario E shows 28 percent sink ratio after the last upgrade. Add a sink that scales with wealth.
2. **Averages hide the tail.** Mean balance is dragged by whales. Track the median and the 95th percentile too.
3. **Sinks that punish the new player.** A flat repair cost kills day one balance. Scale sinks with level or income.
4. **Measuring balances instead of flows.** By the time balance shows inflation it is 3 weeks old. Watch the flow ratio.
5. **A controller with no clamp.** An integrator keeps pushing while the economy responds slowly, then overshoots (the orange curve does, a little). Clamp and use a small gain.
6. **Events as permanent faucets.** A limited time double reward event adds supply that never leaves unless a sink drains it afterwards. Plan the sink with the event.
7. **Invisible fixes.** Players notice silent rebalancing. Explain upkeep or fees in the UI.

## How we test it

15 checks: inflation detected with no sinks; balanced reads stable; finite sink reads inflating; starved economy reads deflating; sane mean balance; 10x gap between the no sink and balanced runs; ledger reconciles in five scenarios; controller pulls mean balance below the uncontrolled run, stays inside its clamp, and the economy no longer reads inflating; same seed gives same economy.

```
swiftc -O Economy.swift main.swift -o /tmp/econ && /tmp/econ
/tmp/econ dump /tmp/edata && python3 render.py /tmp/edata media/economy-balance.png
```

## Try this

1. Add a sink that charges 2 percent of any balance above 2000 per day and show it flattens the whale tail while leaving a median player alone.
2. Model a double gold weekend (days 30 to 37 faucet x2). How many days after it ends until the sink ratio is back to 1?
3. Replace the upkeep controller with a market fee on trades and find the fee needed to hold the same target. Is it a believable number?
