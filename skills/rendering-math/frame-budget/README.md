# Frame budget, CPU/GPU split, thermal throttling

![frame budget, thermal model, percentiles](media/frame-budget.png)

*Top left: first order thermal model. Top right: a 15 ms frame is fine at full clock and drops to 30 fps when the clock scales down. Bottom left: frame time histogram with percentiles. Render: [render.py](render.py).*

## What it is

A frame budget is the time you may spend per frame: `1000 / fps` ms, so 16.67 ms at 60 fps, 8.33 ms at 120, 33.3 ms at 30. This skill gives a frame time recorder with percentiles, the CPU/GPU pipelining rule, display quantization, and a simple thermal model to explain why a game that runs well for one minute runs badly after ten.

## When to use / when not

Use from the first playable build: record frame times on a real iPhone, look at p95 and p99, not the average. Skip the thermal model if you only ship short sessions (under about 2 minutes, guess), but any game people play for 10 minutes should be tested with a long run on a warm device.

## How it works

**Budgets.** Test 1: 60 fps is 16.67 ms, 120 fps 8.33 ms. Aim for about 70 to 80% of the budget (guess) so that a few heavy frames do not miss.

**CPU/GPU pipelining.** With triple buffering the CPU prepares frame N+1 while the GPU draws frame N, so the frame time is `max(cpu, gpu)`, not the sum (test 7: cpu 7, gpu 12 gives 12 ms, serial would be 19). Which side is slower decides what to optimize: if the GPU is 12 and the CPU is 7, saving CPU time changes nothing.

| Symptom | Likely bound | First thing to try |
|---|---|---|
| Time scales with resolution | GPU fragment | lower render scale, see [overdraw-and-fillrate](../overdraw-and-fillrate/README.md) |
| Time scales with object count | CPU draw submission | [gpu-instancing-and-batching](../gpu-instancing-and-batching/README.md) |
| Spikes every few seconds | allocation, GC-like work, streaming, shader compile | pre-warm pipelines, pool objects |

**Display quantization.** On a fixed 60 Hz display a frame that takes 17 ms is shown at the next refresh: 33.3 ms (test 8). A 1 ms overrun halves your frame rate. Hence the lock to 30 or 60 and a governor that steps down quality before the budget is missed (see the frame governor sample in the repo's `samples/`).

**Percentiles.** Nearest rank on a sorted copy. Test 4: a steady 12 ms game with a 45 ms hitch every 100 frames has a mean of 12.3 ms (looks perfect) but p99.9 is 45 ms (players feel it). Test 5 counts 6 missed frames in 600.

**Thermal model** (all constants are guesses, fit them from a measured 10 minute run): `dT/dt = (P R - (T - Tamb)) / tau`, with the clock scale falling linearly above `throttleStart` to `minScale` at `throttleEnd`. With `P = 1.8 W`, `R = 12 C/W`, `tau = 120 s` the model starts throttling after 111 s and settles after 30 minutes at 41.7 C with a clock scale of 0.77 (test 9 and 10). Steady state with no throttling is `Tamb + P R` (test 11). Design rule: **make the sustained frame time, not the cold start frame time, fit the budget.**

## Code walk-through

The recorder and the thermal step ([FrameBudget.swift](FrameBudget.swift)):

```swift
func percentile(_ p: Float) -> Float {
    let v = values                                   // sorted copy of the ring
    guard !v.isEmpty else { return 0 }
    let rank = max(1, Int((p / 100 * Float(v.count)).rounded(.up)))
    return v[min(rank, v.count) - 1]
}

mutating func step(dt: Float, watts: Float) {
    let p = watts * scale                            // throttling lowers power, which lowers temperature
    temp += dt * (p * resistance - (temp - ambient)) / tau
}
```

On device, take timestamps from `MTLCommandBuffer.gpuStartTime`/`gpuEndTime` for GPU time and `CACurrentMediaTime()` around your update for CPU time, record both into separate recorders.

## Pitfalls

1. **Averages.** A 1% hitch rate is invisible in the mean and obvious in play.
2. **Measuring cold.** First minute numbers are 20 to 40% better than minute ten on a phone (guess; measure).
3. **Measuring in the simulator or plugged in at a desk with the case off.** Neither matches a hand in a case.
4. **Debug build or Metal API validation on** in timing runs. Profile a release build without validation.
5. **VSync quantization surprise** (17 ms becomes 33 ms). Leave headroom.
6. **Sorting the ring on every frame.** Percentiles here sort a copy: call once per second, not per frame.
7. **Fixing the wrong side.** Optimizing the CPU when the GPU is the longer one (pipelined rule).

## How we test it

```sh
swiftc -O FrameBudget.swift main.swift -o fb && ./fb
```

12 checks: budgets, percentiles, mean, ring wraparound, hitches, pipelined versus serial, quantization, throttle onset, long run state, steady state, monotone clock scale. Expected last line: `all checks PASS`. Render: `python3 -B render.py`.

## Try this

1. Change `tau` to 60 and 240 s and see how long the "fast start" lasts.
2. Add an adaptive controller: if p95 over the last 120 frames exceeds 90% of the budget, drop render scale by 5%; test it never oscillates faster than every 2 s.
3. Feed real measured frame times from a device into `FrameRecorder` and compare p99 with the synthetic histogram.

Related: [iOS shell and fps chapter](../../../docs/06-ios-shell-and-fps.md), [balance and performance](../../../docs/09-balance-and-performance.md).
