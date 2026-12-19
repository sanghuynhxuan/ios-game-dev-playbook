import Foundation

var passedChecks = 0
var failedChecks = 0

func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    if condition() {
        passedChecks += 1
        print("  [PASS] \(message)")
    } else {
        failedChecks += 1
        print("  [FAIL] \(message)")
    }
}

print("=== metal-command-ring-and-sync checks ===")

// 1. 256-byte constant buffer alignment
check(
    alignUp(0, to: 256) == 0 &&
    alignUp(1, to: 256) == 256 &&
    alignUp(80, to: 256) == 256 &&
    alignUp(256, to: 256) == 256 &&
    alignUp(257, to: 256) == 512 &&
    alignUp(513, to: 256) == 768,
    "256-byte alignment rounds 0->0, 1->256, 80->256, 256->256, 257->512, 513->768"
)

// 2. Partitioning one backing buffer into 3 aligned slices
let ring = MetalCommandRing(maxFramesInFlight: 3, sliceCapacity: 1000)
check(
    ring.sliceCapacity == 1024 && ring.totalBufferBytes == 3072 && ring.availablePermits == 3,
    "3-slot ring rounds sliceCapacity 1000->1024 and partitions 3072-byte backing buffer"
)

// 3. Disjoint non-overlapping byte ranges across frames 0, 1, 2
let f0 = ring.beginFrame(frameIndex: 0)!
let a0 = ring.allocate(in: f0, byteCount: 80, payloadTag: 0xAAA0)!
let b0 = ring.allocate(in: f0, byteCount: 300, payloadTag: 0xAAA1)!
ring.commitFrame(f0)

let f1 = ring.beginFrame(frameIndex: 1)!
let a1 = ring.allocate(in: f1, byteCount: 128, payloadTag: 0xBBB0)!
ring.commitFrame(f1)

let f2 = ring.beginFrame(frameIndex: 2)!
let a2 = ring.allocate(in: f2, byteCount: 256, payloadTag: 0xCCC0)!
ring.commitFrame(f2)

let disjoint =
    a0.offset == 0 && b0.offset == 256 && b0.endOffset == 768 &&
    a1.offset == 1024 && a1.endOffset == 1280 &&
    a2.offset == 2048 && a2.endOffset == 2304 &&
    a0.offset % 256 == 0 && b0.offset % 256 == 0 && a1.offset % 256 == 0 && a2.offset % 256 == 0
check(disjoint, "frames 0, 1, 2 receive disjoint, 256-byte-aligned byte ranges across slices 0, 1, 2")

// 4. Attempting to acquire frame 3 while all 3 slots are in flight fails cleanly
let blockedF3 = ring.beginFrame(frameIndex: 3)
check(
    blockedF3 == nil && ring.availablePermits == 0 && ring.utilizationStats().blockedAcquireCount == 1,
    "acquiring frame 3 while 3 slots are GPU-in-flight returns nil instead of overwriting"
)

// 5. Frame 3 reuses slot 0 ONLY after GPU signals frame 0 complete
let completedFrame = ring.signalGPUComplete()
let f3 = ring.beginFrame(frameIndex: 3)
check(
    completedFrame == 0 && f3 != nil && f3!.slotIndex == 0 && f3!.sliceBaseOffset == 0,
    "frame 3 reuses slot 0 immediately after GPU completion handler retires frame 0"
)

// 6. Per-frame reset rewinds slice 0 to offset 0 without touching active sibling slices 1 & 2
let a3 = ring.allocate(in: f3!, byteCount: 64, payloadTag: 0xDDD0)!
let sibling1Intact = ring.readTag(at: a1.offset) == 0xBBB0 && ring.slotUsedBytes[1] == 256
let sibling2Intact = ring.readTag(at: a2.offset) == 0xCCC0 && ring.slotUsedBytes[2] == 256
check(
    a3.offset == 0 && a3.endOffset == 256 && sibling1Intact && sibling2Intact,
    "slice 0 reset rewinds offset to 0 without altering sibling slices 1 and 2"
)

// 7. Oversized allocation exceeding slice capacity returns nil and never bleeds into slice 1
let overflowAttempt = ring.allocate(in: f3!, byteCount: 900)
let sibling1StillIntact = ring.readTag(at: a1.offset) == 0xBBB0
check(
    overflowAttempt == nil &&
    ring.slotUsedBytes[0] == 256 &&
    ring.utilizationStats().overflowCount == 1 &&
    sibling1StillIntact,
    "oversized allocation returns nil, keeps cursor safe, and never overflows into slice 1"
)

// 8. Zero or negative byte counts are rejected cleanly
let zeroAlloc = ring.allocate(in: f3!, byteCount: 0)
let negAlloc = ring.allocate(in: f3!, byteCount: -32)
check(
    zeroAlloc == nil && negAlloc == nil && ring.slotUsedBytes[0] == 256,
    "non-positive allocation sizes (0 and -32) are rejected without advancing cursor"
)

// Drain remaining frames cleanly and confirm zero hazards
ring.commitFrame(f3!)
let done1 = ring.signalGPUComplete()
let done2 = ring.signalGPUComplete()
let done3 = ring.signalGPUComplete()
check(
    done1 == 1 && done2 == 2 && done3 == 3 &&
    ring.inFlightCount == 0 && ring.utilizationStats().hazardCount == 0,
    "FIFO GPU completion drains frames 1, 2, 3 in order with 0 data-race hazards"
)

// 9. Padding overhead and utilization metrics accuracy
let statsRing = MetalCommandRing(maxFramesInFlight: 3, sliceCapacity: 2048, enableBackingVerification: false)
let sf0 = statsRing.beginFrame(frameIndex: 0)!
_ = statsRing.allocate(in: sf0, byteCount: 64)   // aligned 256
_ = statsRing.allocate(in: sf0, byteCount: 192)  // aligned 256
_ = statsRing.allocate(in: sf0, byteCount: 512)  // aligned 512 -> total 1024 / 2048 = 50%
statsRing.commitFrame(sf0)
_ = statsRing.signalGPUComplete()
let st = statsRing.utilizationStats()
check(
    st.peakSliceBytesUsed == 1024 &&
    abs(st.peakUtilizationRatio - 0.5) < 1e-9 &&
    st.totalRequestedBytes == 768 &&
    st.totalAlignedBytes == 1024 &&
    abs(st.paddingOverheadRatio - 0.25) < 1e-9,
    "utilization metrics compute exact peak (50%) and alignment padding overhead (25%)"
)

// 10. 300-frame CPU/GPU pipeline with jitter has 0 data-race hazards and 0 overflows
let sim3 = simulateMetalPipeline(frames: 300, maxFramesInFlight: 3, sliceCapacity: 65_536, seed: 42)
check(
    sim3.stats.framesCompleted == 300 &&
    sim3.stats.hazardCount == 0 &&
    sim3.stats.overflowCount == 0 &&
    sim3.maxObservedInFlight == 3,
    "300-frame jittered CPU/GPU pipeline completes with 0 hazards, 0 overflows, max in-flight 3"
)

// 11. Triple buffering vs double buffering reduces CPU semaphore wait under identical jitter
let sim2 = simulateMetalPipeline(frames: 300, maxFramesInFlight: 2, sliceCapacity: 65_536, seed: 42)
check(
    sim3.totalCPUWaitMs < sim2.totalCPUWaitMs && sim3.cpuStallCount < sim2.cpuStallCount,
    "triple buffering reduces CPU semaphore wait vs double buffering under identical jitter"
)

// 12. Determinism check
let sim3Repeat = simulateMetalPipeline(frames: 300, maxFramesInFlight: 3, sliceCapacity: 65_536, seed: 42)
check(
    sim3 == sim3Repeat,
    "300-frame simulation is strictly deterministic for identical seeds"
)

// Micro-benchmark: 100,000 O(1) bump allocations (verification disabled to measure pure allocator path)
let benchRing = MetalCommandRing(maxFramesInFlight: 3, sliceCapacity: 1_048_576, enableBackingVerification: false)
let benchStart = ProcessInfo.processInfo.systemUptime
var benchAllocs = 0
for frame in 0..<250 {
    let l = benchRing.beginFrame(frameIndex: frame)!
    for _ in 0..<400 {
        if benchRing.allocate(in: l, byteCount: 160) != nil {
            benchAllocs += 1
        }
    }
    benchRing.commitFrame(l)
    _ = benchRing.signalGPUComplete()
}
let benchElapsedMs = (ProcessInfo.processInfo.systemUptime - benchStart) * 1000.0

print(String(format: "\n--- Measured Metrics (Apple Silicon laptop class) ---"))
print(String(format: "Triple-buffered 300f: stalls=%d, cpuWait=%.1f ms, total=%.1f ms, peakUtil=%.1f%%, avgUtil=%.1f%%, padOverhead=%.1f%%",
             sim3.cpuStallCount, sim3.totalCPUWaitMs, sim3.totalPipelineMs,
             sim3.stats.peakUtilizationRatio * 100.0, sim3.stats.averageUtilizationRatio * 100.0,
             sim3.stats.paddingOverheadRatio * 100.0))
print(String(format: "Double-buffered 300f: stalls=%d, cpuWait=%.1f ms, total=%.1f ms",
             sim2.cpuStallCount, sim2.totalCPUWaitMs, sim2.totalPipelineMs))
print(String(format: "Allocator throughput: %d bump allocs in %.3f ms (%.1f ns/alloc)",
             benchAllocs, benchElapsedMs, (benchElapsedMs * 1_000_000.0) / Double(benchAllocs)))

if failedChecks > 0 {
    print("FAILED: \(failedChecks) check(s)")
    exit(1)
}
print("all checks PASS")
