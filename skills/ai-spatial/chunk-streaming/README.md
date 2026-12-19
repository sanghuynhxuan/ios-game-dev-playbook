# Chunk streaming

## What it is
Large worlds are cut into square chunks. The streamer keeps only the chunks near the player in memory: it queues loads for chunks that come inside a load radius, loads the nearest first with a limited number in flight, and unloads chunks only after they are well outside (hysteresis), so walking along a boundary does not make chunks load and unload over and over.

![chunk window](media/chunks.png)

The player (white dot, trail behind) walks fast to the south east. Green chunks are loaded, orange are loading, blue are queued. The yellow ring is the load radius, the red ring is where chunks are dropped.

## When to use / when not
Use it for open worlds, endless runners, tile maps, terrain, anything bigger than memory or where load time per frame matters.

Do not use it for levels that fit in memory and load once, or for tiny maps. Do not stream chunks whose loading cannot be cancelled without handling the late completion (see Pitfalls).

## How it works
Distances are measured in chunk units from the player to each chunk centre.
- Load if `distance <= loadRadius` and the chunk is unknown.
- Unload if `distance > loadRadius + hysteresis`. Chunks between the two radii stay as they are.
- New chunks join a queue sorted by distance, minus a bonus (`forwardBias`, 0.5 chunk, a starting guess) for chunks in the direction of travel, so you load what you are walking into first.
- `maxInFlight` (2 to 4) limits concurrent loads so IO and CPU stay smooth.
- Queued chunks that fall out of range are cancelled. A load that finishes after the player left is discarded (`completeLoad` returns false).
- States: queued, loading, loaded. You do the real loading; the streamer only decides.

Tuning (starting guesses):

| Parameter | Start | Notes |
|---|---|---|
| chunk size | 16 to 64 world units | smaller: finer streaming, more overhead; larger: hitches per chunk |
| load radius | player speed x load time x 2, at least 2 chunks | must outrun the player |
| hysteresis | 1 to 1.5 chunks | measured below |
| maxInFlight | 2 | raise on fast storage |
| forwardBias | 0.5 chunk | 0 disables look-ahead |
| update rate | 5 to 10 Hz, or when the player changes chunk | |

Measured effect of hysteresis (test 5): the player jitters back and forth 9 units across a chunk boundary 400 times with chunk size 10 and radius 3: with hysteresis 0 the streamer produced more than 100 load/unload events after warm-up; with 1.5 it produced 0.

## Code walk-through
Files: `ChunkStreamer.swift`, `main.swift` (tests, `--dump`).

The whole policy is two comparisons against `distance`:
```swift
for (c, s) in state where distance(c, player: p) > loadRadius + hysteresis { ... unload or cancel ... }
...
if state[c] == nil && distance(c, player: p) <= loadRadius { state[c] = .queued; queue.append(c) }
```
Ordering uses a priority key computed once per chunk:
```swift
return distance(c, player: p) - forwardBias * max(0, ahead)
```
where `ahead` is the cosine between the movement direction and the direction to the chunk. Late completion is handled explicitly:
```swift
if distance(c, player: p) > loadRadius + hysteresis { state[c] = nil; cancelled += 1; return false }
```
Chunk coordinates use `rounded(.down)`, so negative positions land in the right chunk.

## Pitfalls
- No hysteresis: chunks thrash when the player stands on a boundary.
- Unload radius smaller than load radius makes chunks unload the frame they load.
- Load radius too small for the player's speed: the player outruns the loads and sees holes. Raise the radius or slow loads down less.
- Ignoring late completions: a chunk that finishes after the player left is installed and never unloaded (a leak). Always re-check on completion.
- Starting all loads at once: a spike. Cap `maxInFlight` and spread work with [time slicing](../time-slicing-and-budgeting/).
- Unloading objects other systems still reference (enemies in a chunk). Use handles and check validity.
- Teleporting: the queue is re-sorted and stale entries cancelled, but also clear gameplay state tied to the old area.
- Using `Int(x / size)`: truncation puts -0.5 in chunk 0 rather than -1.

## How we test it
9 groups, prints `all checks PASS` (a fake synchronous loader completes loads on demand):
- the initial window equals the number of chunk centres inside the circle, each loaded once;
- only `maxInFlight` loads start; the first ones are next to the player; a completed load frees one slot;
- walking along a line moves the window, unloads only chunks outside the radius, keeps the player's chunk loaded;
- hysteresis stops boundary churn (over 100 events vs 0);
- teleporting cancels stale queue entries and discards the late load;
- negative coordinates, determinism, and an invariant over a random walk: nothing stays loaded beyond radius plus hysteresis.

Run:
```
swiftc -O ChunkStreamer.swift main.swift -o /tmp/chunks && /tmp/chunks
python3 render.py      # writes media/chunks.png
```

## Try this
1. Set hysteresis to 0 in `--dump` and compare the event counts printed under the picture.
2. Make `maxInFlight` 1 and walk faster: at what speed does the player outrun loading?
3. Add a "keep" list (the quest area) that is never unloaded regardless of distance.
