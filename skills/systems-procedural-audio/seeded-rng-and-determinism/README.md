# seeded-rng-and-determinism

## What it is

A seedable random number generator (PCG32) with unbiased integer ranges, shuffle, and **forkable named streams**, plus the rules that make a game replayable: same seed plus same input log gives the same run, byte for byte.

## When to use / when not

Use it for anything where you want to reproduce a run: bug reports ("seed 8841, tap log attached"), daily challenges, replays, procedural levels, loot, card shuffles, server-side validation of client results, and tests.

Do not use it for security (tokens, purchases, anti-cheat secrets): use `SystemRandomNumberGenerator` or CryptoKit there. PCG is predictable by design.

## How it works

PCG32 keeps a 64-bit state and a stream constant. Each step multiplies the state by a fixed constant, adds the stream constant, and outputs a 32-bit value by an xor-shift followed by a data-dependent rotate. The same seed and stream always give the same sequence on every device. The implementation here matches the published reference vector for seed 42, stream 54 (`0xa15c02b7`, `0x7b47f409`, ...), which the test checks.

Three habits make determinism hold in a real game:

| Habit | Why |
|---|---|
| Never call `Int.random`, `shuffled()`, `Double.random` in gameplay | They use the system RNG, you cannot seed them |
| One forked stream per system (`loot`, `ai`, `cosmetic`, `levelgen`) | An extra draw in one system cannot shift another system |
| Bound with rejection sampling, not `% n` | Modulo bias skews low values (visible in loot rates) |

Also avoid iterating a `Dictionary` or `Set` to make decisions: Swift seeds hashing per launch, so order changes between runs. Sort keys first.

Starting guesses (not measured on your game): use one root seed per run (UInt64), derive forks by label; show the seed to players as a short base 36 string so they can share it.

| Use | Stream label | Rationale |
|---|---|---|
| Loot, crits, procs | `gameplay` | Must replay exactly |
| Level layout | `levelgen:<floor>` | Floor N independent of what happened on floor N-1 |
| Particles, camera shake | `cosmetic` | May draw any number of values per frame |

## Code walk-through

```swift
mutating func nextU32() -> UInt32 {
    let old = state
    state = old &* 6364136223846793005 &+ inc
    let xorshifted = UInt32(truncatingIfNeeded: ((old >> 18) ^ old) >> 27)
    let rot = UInt32(truncatingIfNeeded: old >> 59)
    return (xorshifted >> rot) | (xorshifted << ((~rot &+ 1) & 31))
}

mutating func below(_ bound: Int) -> Int {          // no modulo bias
    let b = UInt32(bound), threshold = (0 &- b) % b
    while true { let r = nextU32(); if r >= threshold { return Int(r % b) } }
}

func fork(_ label: String) -> PCG32 {               // parent is not advanced
    var h: UInt64 = 0xcbf29ce484222325
    for b in label.utf8 { h ^= UInt64(b); h = h &* 0x100000001b3 }
    return PCG32(seed: state ^ h, stream: h)
}
```

`fork` is a pure function of the parent state and the label, so it is stable as long as you fork at the same moment (right after seeding). Fork all streams at startup.

## Pitfalls

1. **A shared stream is fragile.** The test `shared single stream` shows that adding one particle draw at step 3 changes every later hit and drop. Fork per system.
2. **Forking late.** If you fork after the parent has been used, the child depends on how many draws happened. Fork at seed time.
3. **`% n` bias.** For n that does not divide 2^32 low values appear slightly more. Harmless for 6, visible for large tables. Use `below`.
4. **Dictionary and Set order.** Per launch hash seeding makes iteration order differ. Use arrays or sorted keys.
5. **Floating point differences.** The same code on a different CPU or compiler flag can round differently. For lockstep multiplayer use integers or fixed point for state that matters.
6. **Wall clock in game logic.** `Date()` in a decision breaks replay. Pass time in as an input, log it.
7. **Seeding with `Date()` without recording it.** Fine, but store the seed in the save and in crash logs.

## How we test it

13 checks in `main.swift`: published reference vector, same seed same sequence, different seed differs, chi-square uniformity over 10 buckets on 100k draws (critical value 27.88 at 99.9%), `unit()` range and mean, shuffle is a reproducible permutation, fork stability, a replay test of a small simulation from seed plus input log, proof that cosmetic draws on a forked stream do not alter gameplay, and the counter-example with one shared stream.

```
swiftc -O Rng.swift main.swift -o /tmp/rng && /tmp/rng
```

## Try this

1. Change `Sim` so particles draw from `main` and watch the "cosmetic draws" check fail. Explain the failing step.
2. Add a `daily(date:)` helper: `PCG32(seed: splitmix64(UInt64(yyyymmdd)))`, and write a test that two calls on the same day give the same first loot drop.
3. Record the seed and inputs of a 200 step run to a file, reload, and compare final hash. Then change one input and find the first step that differs.
