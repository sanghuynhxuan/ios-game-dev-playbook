# Object pooling

## What it is
An object pool pre-creates items once and hands them out and takes them back through a free list, so the hot loop never allocates. Each handle carries a generation number, so a handle that outlived its object (a bullet that died, a target that was recycled) is detected instead of silently pointing at someone else's data.

## When to use / when not
Use it when:
- objects are expensive to create (sprite nodes, particle emitters, audio players, anything with its own arrays or setup);
- spawn and despawn rates are high and you want stable frame times and a flat memory graph;
- other systems keep references to objects that can die (homing missiles, AI targets): generation handles make them safe.

Do not use it when objects are tiny structs in an array you already compact each frame, or when counts are low (a few dozen enemies). Measured below: for small structs a pool was not faster than allocate-and-drop in this test.

## How it works
- Storage: `items[]` (fixed capacity, optionally growable), `generation[]` (UInt32 per slot), `alive[]`, and a `freeList` stack of free slot indices.
- `acquire`: pop a free index, mark alive, return `Handle(index, generation)`. O(1). Returns `nil` when full: pick a policy (drop the spawn, or recycle the oldest).
- `release(handle)`: check the handle is valid (slot alive and generation equal). Then mark dead, increment the generation, run the `reset` hook, push the index on the free list. O(1). A stale handle or a double release returns `false` and changes nothing.
- `updateAlive`: one pass over slots; the closure mutates the item and returns true to retire it.

Why generations: slot 7 holds bullet A. A is released and slot 7 is reused for bullet B. Anyone still holding `Handle(7, gen 0)` fails the check against `generation[7] == 1` and gets nil, not B. A UInt32 generation wraps after about 4 billion reuses of one slot, which is not a practical concern.

Tuning (starting guesses):

| Parameter | Start | Notes |
|---|---|---|
| Capacity | peak live count x 1.25 | measure the peak, log when the pool is full |
| Growable | off for gameplay, on for tools | growth allocates, so it should be a rare event |
| Full policy | drop new spawn (bullets), recycle oldest (decals, particles) | |

Measured (release build, `swiftc -O`, Apple Silicon laptop class machine, best of 5; run-to-run noise on a busy machine was large, so ranges over 4 runs are given):

| Workload | Pool | Allocate and drop | Result |
|---|---|---|---|
| 600 frames, 500 small struct bullets spawned per frame, 60 frame life (about 30,000 live) | 0.62 to 1.0 ms per frame | 0.63 to 0.97 ms per frame | pool is 0.4x to 0.9x the speed: NOT faster |
| 600 frames, 100 "heavy" class objects per frame (64 floats and 16 ints each), 3,000 live | 7.2 to 14.3 ms total | 11.6 to 21.3 ms total | pool is 1.5x to 1.7x faster |

Reading it honestly: for tiny objects the pool's per frame scan over all slots (live and dead) and the handle checks cost about as much as malloc saves. The benefit shows when creation is expensive, and in predictability (no allocator spikes, no memory growth). Measure with your own objects before pooling everything.

## Code walk-through
Files: `ObjectPool.swift`, `main.swift` (tests and `--bench`).

Validity is two comparisons:
```swift
return i >= 0 && i < items.count && alive[i] && generation[i] == h.generation
```
Release bumps the generation so every old handle dies at once:
```swift
alive[i] = false; generation[i] &+= 1; aliveCount -= 1
reset?(&items[i])
freeList.append(h.index)
```
`&+=` wraps instead of trapping. The free list is built reversed so the first acquire returns slot 0, which makes tests and debugging predictable.

## Pitfalls
- Forgetting to reset: a recycled bullet keeps the old velocity and damage. Use the `reset` hook.
- Holding raw indices instead of handles: after reuse they silently control someone else's object. Always keep handles.
- Releasing inside a loop over the same pool without care: use `updateAlive` (retire in the closure) instead of releasing in a separate pass.
- Double release corrupting the free list (the same slot handed out twice). The generation check makes it a no-op here; in a naive pool it is a nasty bug.
- Pool too small: spawns silently fail. Log the high water mark in debug builds.
- Pooling reference types holding big resources forever: the pool keeps them alive. Size it to the real peak.
- Assuming pooling is always faster: measure (see the table above).
- Thread safety: this pool is not thread safe. One pool per thread or add your own lock.

## How we test it
10 groups, prints `all checks PASS`:
- slots fill in order; a full fixed pool returns nil; release then acquire reuses the slot with generation + 1;
- stale handles read nil and cannot write to the new owner; double release is rejected and the free list stays consistent;
- reset hook runs; growable pool grows with distinct slots; `updateAlive` retires exactly the expected items and the slots are reusable;
- 1,000,000 random acquire/release cycles: capacity stays 1000, bookkeeping equals the live list, every live handle valid;
- handles as dictionary keys do not collide after reuse; generation counts releases.

Run:
```
swiftc -O ObjectPool.swift main.swift -o /tmp/pool && /tmp/pool
/tmp/pool --bench
```

## Try this
1. Change the benchmark struct to hold 256 bytes and see when the pool starts to win.
2. Add a "recycle oldest" policy when full and test that old handles to the recycled slot go stale.
3. Store a pooled `Handle` inside another pooled item (a homing missile targeting an enemy) and prove the missile loses its target safely when the enemy dies.
