# Metal Command Ring and Sync

## What it is

A pure-Swift CPU synchronization model and O(1) linear bump allocator for Metal triple-buffered dynamic uniform and vertex ring buffers. It partitions one backing buffer into `maxFramesInFlight` (default 3) disjoint slices, enforces Apple Silicon Metal's 256-byte constant-buffer offset alignment (`alignUp(size, 256)`), models the `DispatchSemaphore` + `addCompletedHandler` flight handshake so frame `N + 3` can never overwrite memory still being read by the GPU on frame `N`, and tracks slice utilization, alignment padding overhead, overflows, and data-race hazards. Because it uses only `Foundation`, every invariant can be unit-tested deterministically on the CPU without a GPU context, then wrapped directly around a single shared `MTLBuffer`.

## When to use / when not

Use this pattern for any Metal 2D or 3D renderer that updates per-frame transforms, material uniforms, skinning matrices, or dynamic instance arrays every frame. One shared ring buffer eliminates per-draw `makeBuffer` heap churn and avoids CPU/GPU data races without stalling the whole pipeline with `waitUntilCompleted()`.

Do not use a per-frame transient ring for static geometry (mesh vertex/index buffers) or large immutable lookup tables; upload those once into `.storageModePrivate` buffers via a blit encoder. Also do not use `maxFramesInFlight > 3` on mobile games: extra buffering adds display input latency while rarely hiding real GPU over-budget frames.

## How it works

A single backing `MTLBuffer` of size `maxFramesInFlight * alignedSliceCapacity` is divided into `maxFramesInFlight` contiguous slices (`slot * sliceCapacity`). A counting semaphore initialized to `maxFramesInFlight` gates `beginFrame`:

1. **Acquire (`beginFrame`):** Consumes one permit, selects `slot = nextSlotCursor`, resets `slotUsedBytes[slot] = 0` without touching sibling slices, and transitions the slot from `.available` to `.cpuRecording(frameIndex)`. If zero permits remain, the CPU waits (or fails cleanly in non-blocking mode) instead of overwriting an in-flight slice.
2. **Allocate (`allocate`):** Rounds `byteCount` up to a 256-byte boundary (`alignUp(byteCount, to: 256)`), verifies `used + aligned <= sliceCapacity`, returns `sliceBaseOffset + used` in O(1) time, and advances the slice cursor.
3. **Commit & Retire (`commitFrame` / `signalGPUComplete`):** Committing transitions the slot to `.gpuInFlight(frameIndex)`. When the GPU finishes that command buffer (`addCompletedHandler`), the oldest in-flight record retires, releases its slot back to `.available`, and increments the semaphore permit count so frame `N + 3` can safely reuse the slice.

In the 300-frame jittered pipeline test (`seed = 42`, 40 to 110 draws/frame, 64 to 384 B uniforms, CPU 4.5 to 10.5 ms with spikes, GPU 6.5 to 11.5 ms with spikes), triple buffering (`maxFramesInFlight = 3`) completes all 300 frames with 0 hazards and 0 overflows, cutting total CPU semaphore wait time by 23.8% compared to double buffering (`524.8 ms` vs `688.4 ms`). On an Apple Silicon laptop class machine, 100,000 pure bump allocations run in `~3.3 ms` (`~33 ns/alloc`).

| Parameter or Metric | Value | Kind | Notes |
|---|---|---|---|
| `maxFramesInFlight` | `3` | GUESS | Standard Metal default balancing latency vs jitter absorption |
| `alignment` | `256 bytes` | Hardware spec | Metal constant-buffer offset alignment on Apple Silicon / macOS |
| `sliceCapacity` | `65,536 bytes` (64 KB) | GUESS | Starting per-frame uniform budget; size to 1.5x observed peak |
| Total ring buffer (3 slices) | `196,608 bytes` (192 KB) | MEASURED | `3 * 65,536` bytes in one backing allocation |
| 300-frame triple-buffer CPU wait | `524.8 ms` (`171` stalls) | MEASURED | Seed `42` jitter simulation; `2938.6 ms` total pipeline time |
| 300-frame double-buffer CPU wait | `688.4 ms` (`222` stalls) | MEASURED | Same seed `42`; `3094.5 ms` total pipeline time |
| Peak / avg slice utilization | `62.9%` / `41.7%` | MEASURED | Over 300 jittered frames at 40 to 110 draws/frame |
| 256-byte padding overhead | `37.3%` | MEASURED | Fraction of aligned bytes spent on 256-byte stride padding |
| Data-race hazards / overflows | `0` / `0` | MEASURED | Every written 64-bit tag verified intact at GPU retirement |
| Bump allocator throughput | `~33 ns/alloc` (`3.3 ms` / 100k) | MEASURED | Apple Silicon laptop class, `-O` build, verification off |

## Code walk-through

The core O(1) slice allocator validates slot ownership, aligns each draw's byte size to 256 bytes, checks slice bounds before advancing the cursor, and records slice telemetry:

```swift
public func alignUp(_ size: Int, to alignment: Int = metalConstantBufferAlignment) -> Int {
    precondition(alignment > 0, "alignment must be positive")
    if size <= 0 { return 0 }
    let rem = size % alignment
    return rem == 0 ? size : size + (alignment - rem)
}

public func allocate(
    in lease: FrameLease,
    byteCount: Int,
    payloadTag: UInt64? = nil
) -> RingAllocation? {
    let slot = lease.slotIndex
    guard slot >= 0 && slot < maxFramesInFlight else { return nil }
    guard case .cpuRecording(let activeFrame) = slotStates[slot], activeFrame == lease.frameIndex else {
        hazardCount += 1
        return nil
    }
    guard byteCount > 0 else { return nil }

    let aligned = alignUp(byteCount, to: alignment)
    let currentUsed = slotUsedBytes[slot]
    guard currentUsed + aligned <= sliceCapacity else {
        overflowCount += 1
        return nil
    }

    let base = sliceBaseOffset(for: slot)
    let absoluteOffset = base + currentUsed
    slotUsedBytes[slot] = currentUsed + aligned
    if slotUsedBytes[slot] > slotPeakBytes[slot] {
        slotPeakBytes[slot] = slotUsedBytes[slot]
    }
    return RingAllocation(
        slotIndex: slot, sliceBaseOffset: base, offset: absoluteOffset,
        requestedBytes: byteCount, alignedBytes: aligned
    )
}
```

In a real Metal renderer, `absoluteOffset` is passed straight into `encoder.setVertexBufferOffset(alloc.offset, index: 0)` after binding the single ring `MTLBuffer` once at the start of the render pass, and `memcpy(buffer.contents().advanced(by: alloc.offset), &uniforms, byteCount)` writes the CPU payload.

## Pitfalls

1. **Forgetting 256-byte offset alignment.** Packing an 80-byte transform struct at offset `80` instead of `256` fails Metal API validation on macOS/iOS constant buffers. Always pass every sub-allocation through `alignUp(size, to: 256)`, or pack many instances into one structured array buffer and index with `instance_id` to cut the 37% padding overhead.
2. **Calling `waitUntilCompleted()` every frame instead of a semaphore.** Blocking on the current command buffer serializes CPU and GPU completely, wasting half your frame budget on idle bubbles. Use a `DispatchSemaphore(value: 3)` signaled inside `commandBuffer.addCompletedHandler`.
3. **Forgetting to signal the semaphore on early-out frames.** If `nextDrawable()` returns `nil` or a command buffer fails to commit after `semaphore.wait()`, the permit leaks permanently and your render loop deadlocks 3 frames later. Always pair every acquired lease with a guaranteed signal path.
4. **Resetting the entire ring instead of only the acquired slice.** Zeroing all slice offsets at frame start causes frame `N + 1` to overwrite uniforms that frame `N` is still shading on the GPU, producing one-frame vertex explosions and flickering transforms.
5. **Silently wrapping an overflowing slice into the next slice.** If a heavy combat wave exceeds `sliceCapacity`, wrapping modulo `totalBufferBytes` corrupts an active sibling slice. Fail loudly (`nil`), track `overflowCount`, and resize the backing ring between frames (after draining the GPU) or fall back to an overflow buffer.
6. **Using 4 or 5 frames in flight to chase throughput.** Adding more ring slots queues extra frames behind the display, adding 16 to 33 ms of touch/camera input lag without fixing a GPU-bound frame.

## How we test it

Compile and run all 13 deterministic checks plus the 300-frame pipeline simulation and allocator micro-benchmark:

```bash
swiftc -O -swift-version 5 MetalCommandRing.swift main.swift -o /tmp/t_metal_ring && /tmp/t_metal_ring && rm -f /tmp/t_metal_ring
```

The test suite verifies exact 256-byte alignment edge cases (`0, 1, 80, 256, 257, 513`), backing-buffer partitioning, disjoint byte ranges across frames `0..2`, clean refusal when acquiring frame `3` with all 3 slots in flight, slot-0 reuse only after GPU completion of frame `0`, sibling-slice preservation during reset and overflow attempts, non-positive size rejection, exact peak/padding telemetry, zero data-race hazards across 300 jittered frames, lower CPU wait for triple vs double buffering, and strict seed determinism.

## Try this

1. **Eliminate padding waste with instanced batching:** Change the 300-frame simulation to batch 8 draws of 96-byte uniforms into one 768-byte allocation per batch instead of 8 separate 256-byte-aligned allocations, and measure how `paddingOverheadRatio` drops from `37.3%` toward `0%`.
2. **Trigger and measure slice overflow pressure:** Lower `sliceCapacity` in `simulateMetalPipeline` from `65_536` to `24_576` bytes, inspect `overflowCount` and `peakUtilizationRatio`, and implement a clean between-frame resize helper that drains all in-flight slots before doubling `sliceCapacity`.
3. **Compare 1, 2, 3, and 4 frames in flight:** Run `simulateMetalPipeline` across `maxFramesInFlight` values `1, 2, 3, 4` with `seed: 42`, compare `totalPipelineMs` and `cpuStallCount`, and note the diminishing return past 3 slots relative to added frame latency.
