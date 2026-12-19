import Foundation

/// Apple Silicon / Metal requires constant buffer offsets passed to
/// `setVertexBufferOffset` / `setFragmentBufferOffset` to be 256-byte aligned.
public let metalConstantBufferAlignment: Int = 256

/// Rounds `size` up to the nearest multiple of `alignment` (must be > 0).
/// Returns 0 when `size <= 0`.
public func alignUp(_ size: Int, to alignment: Int = metalConstantBufferAlignment) -> Int {
    precondition(alignment > 0, "alignment must be positive")
    if size <= 0 { return 0 }
    let rem = size % alignment
    return rem == 0 ? size : size + (alignment - rem)
}

public enum RingSliceState: Equatable {
    case available
    case cpuRecording(frameIndex: Int)
    case gpuInFlight(frameIndex: Int)
}

public struct RingAllocation: Equatable {
    public let slotIndex: Int
    public let sliceBaseOffset: Int
    public let offset: Int
    public let requestedBytes: Int
    public let alignedBytes: Int

    public var endOffset: Int { offset + alignedBytes }
}

public struct FrameLease: Equatable {
    public let frameIndex: Int
    public let slotIndex: Int
    public let sliceBaseOffset: Int
    public let sliceCapacity: Int
}

public struct RingUtilizationStats: Equatable {
    public let maxFramesInFlight: Int
    public let sliceCapacity: Int
    public let totalBufferBytes: Int
    public let framesBegun: Int
    public let framesCompleted: Int
    public let totalAllocations: Int
    public let totalRequestedBytes: Int
    public let totalAlignedBytes: Int
    public let peakSliceBytesUsed: Int
    public let averageFrameBytesUsed: Double
    public let peakUtilizationRatio: Double
    public let averageUtilizationRatio: Double
    public let paddingOverheadRatio: Double
    public let blockedAcquireCount: Int
    public let overflowCount: Int
    public let hazardCount: Int
}

/// Pure-Swift CPU model and production-ready linear allocator for a Metal
/// triple-buffered (or N-buffered) dynamic uniform/vertex ring buffer.
public final class MetalCommandRing {
    public let maxFramesInFlight: Int
    public let sliceCapacity: Int
    public let alignment: Int
    public let totalBufferBytes: Int

    public private(set) var availablePermits: Int
    public private(set) var slotStates: [RingSliceState]
    public private(set) var slotUsedBytes: [Int]
    public private(set) var slotPeakBytes: [Int]

    private var backingBytes: [UInt8]
    private var nextSlotCursor: Int = 0

    private struct InFlightRecord {
        let frameIndex: Int
        let slotIndex: Int
        let writtenMarkers: [(offset: Int, expectedTag: UInt64)]
    }

    private var recordingMarkers: [[(offset: Int, expectedTag: UInt64)]]
    private var inFlightQueue: [InFlightRecord] = []

    private var framesBegun: Int = 0
    private var framesCompleted: Int = 0
    private var totalAllocations: Int = 0
    private var totalRequestedBytes: Int = 0
    private var totalAlignedBytes: Int = 0
    private var totalCommittedFrameBytes: Int = 0
    private var blockedAcquireCount: Int = 0
    private var overflowCount: Int = 0
    private var hazardCount: Int = 0

    public init(
        maxFramesInFlight: Int = 3,
        sliceCapacity: Int = 65_536,
        alignment: Int = metalConstantBufferAlignment,
        enableBackingVerification: Bool = true
    ) {
        precondition(maxFramesInFlight >= 1, "maxFramesInFlight must be >= 1")
        precondition(sliceCapacity > 0, "sliceCapacity must be > 0")
        precondition(alignment > 0, "alignment must be > 0")

        self.maxFramesInFlight = maxFramesInFlight
        self.alignment = alignment
        self.sliceCapacity = alignUp(sliceCapacity, to: alignment)
        self.totalBufferBytes = self.sliceCapacity * maxFramesInFlight
        self.availablePermits = maxFramesInFlight
        self.slotStates = Array(repeating: .available, count: maxFramesInFlight)
        self.slotUsedBytes = Array(repeating: 0, count: maxFramesInFlight)
        self.slotPeakBytes = Array(repeating: 0, count: maxFramesInFlight)
        self.recordingMarkers = Array(repeating: [], count: maxFramesInFlight)
        self.backingBytes = enableBackingVerification ? Array(repeating: 0, count: self.totalBufferBytes) : []
    }

    public var inFlightCount: Int { inFlightQueue.count }

    public func sliceBaseOffset(for slotIndex: Int) -> Int {
        slotIndex * sliceCapacity
    }

    /// Acquires the next ring slice for `frameIndex`, simulating a non-blocking
    /// `DispatchSemaphore.wait` check. Returns `nil` when all slots are busy so
    /// callers can wait for a GPU completion signal instead of overwriting active GPU data.
    public func beginFrame(frameIndex: Int) -> FrameLease? {
        guard availablePermits > 0 else {
            blockedAcquireCount += 1
            return nil
        }

        let slot = nextSlotCursor
        guard slotStates[slot] == .available else {
            blockedAcquireCount += 1
            return nil
        }

        availablePermits -= 1
        nextSlotCursor = (nextSlotCursor + 1) % maxFramesInFlight

        // Rewind only this slice's linear bump cursor; sibling slices remain untouched.
        slotUsedBytes[slot] = 0
        recordingMarkers[slot].removeAll(keepingCapacity: true)
        slotStates[slot] = .cpuRecording(frameIndex: frameIndex)
        framesBegun += 1

        return FrameLease(
            frameIndex: frameIndex,
            slotIndex: slot,
            sliceBaseOffset: sliceBaseOffset(for: slot),
            sliceCapacity: sliceCapacity
        )
    }

    /// O(1) linear bump allocation within an actively recording frame slice.
    /// Returns `nil` if `byteCount <= 0`, the slot is not `.cpuRecording`, or the
    /// aligned allocation would overflow the slice capacity.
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

        totalAllocations += 1
        totalRequestedBytes += byteCount
        totalAlignedBytes += aligned

        if !backingBytes.isEmpty {
            let tag = payloadTag ?? makeTag(frameIndex: lease.frameIndex, offset: absoluteOffset)
            writeUInt64(tag, at: absoluteOffset)
            recordingMarkers[slot].append((offset: absoluteOffset, expectedTag: tag))
        }

        return RingAllocation(
            slotIndex: slot,
            sliceBaseOffset: base,
            offset: absoluteOffset,
            requestedBytes: byteCount,
            alignedBytes: aligned
        )
    }

    /// Transitions a recording slice to `.gpuInFlight` (simulating `commandBuffer.commit()`).
    @discardableResult
    public func commitFrame(_ lease: FrameLease) -> Bool {
        let slot = lease.slotIndex
        guard slot >= 0 && slot < maxFramesInFlight else { return false }
        guard case .cpuRecording(let activeFrame) = slotStates[slot], activeFrame == lease.frameIndex else {
            return false
        }

        totalCommittedFrameBytes += slotUsedBytes[slot]
        slotStates[slot] = .gpuInFlight(frameIndex: lease.frameIndex)
        inFlightQueue.append(
            InFlightRecord(
                frameIndex: lease.frameIndex,
                slotIndex: slot,
                writtenMarkers: recordingMarkers[slot]
            )
        )
        return true
    }

    /// Simulates a Metal `addCompletedHandler` callback for the oldest in-flight frame.
    /// Verifies that every tagged uniform written by the CPU remained intact while the GPU read it,
    /// then releases the slice and increments the semaphore permit count.
    @discardableResult
    public func signalGPUComplete() -> Int? {
        guard !inFlightQueue.isEmpty else { return nil }
        let record = inFlightQueue.removeFirst()

        if !backingBytes.isEmpty {
            for marker in record.writtenMarkers {
                let actual = readUInt64(at: marker.offset)
                if actual != marker.expectedTag {
                    hazardCount += 1
                }
            }
        }

        slotStates[record.slotIndex] = .available
        availablePermits += 1
        framesCompleted += 1
        return record.frameIndex
    }

    /// Reads the 64-bit tag written at a given absolute buffer offset (for verification tests).
    public func readTag(at offset: Int) -> UInt64? {
        guard !backingBytes.isEmpty, offset >= 0, offset + 8 <= backingBytes.count else {
            return nil
        }
        return readUInt64(at: offset)
    }

    public func utilizationStats() -> RingUtilizationStats {
        let peakBytes = slotPeakBytes.max() ?? 0
        let committedCount = max(framesCompleted + inFlightQueue.count, 1)
        let avgBytes = Double(totalCommittedFrameBytes) / Double(committedCount)
        let peakRatio = Double(peakBytes) / Double(sliceCapacity)
        let avgRatio = avgBytes / Double(sliceCapacity)
        let padRatio = totalAlignedBytes > 0
            ? Double(totalAlignedBytes - totalRequestedBytes) / Double(totalAlignedBytes)
            : 0.0

        return RingUtilizationStats(
            maxFramesInFlight: maxFramesInFlight,
            sliceCapacity: sliceCapacity,
            totalBufferBytes: totalBufferBytes,
            framesBegun: framesBegun,
            framesCompleted: framesCompleted,
            totalAllocations: totalAllocations,
            totalRequestedBytes: totalRequestedBytes,
            totalAlignedBytes: totalAlignedBytes,
            peakSliceBytesUsed: peakBytes,
            averageFrameBytesUsed: avgBytes,
            peakUtilizationRatio: peakRatio,
            averageUtilizationRatio: avgRatio,
            paddingOverheadRatio: padRatio,
            blockedAcquireCount: blockedAcquireCount,
            overflowCount: overflowCount,
            hazardCount: hazardCount
        )
    }

    private func makeTag(frameIndex: Int, offset: Int) -> UInt64 {
        let f = UInt64(bitPattern: Int64(frameIndex))
        let o = UInt64(bitPattern: Int64(offset))
        return (f &* 0x9E37_79B9_7F4A_7C15) ^ (o &+ 0xD1B5_4A32_D192_ED03)
    }

    private func writeUInt64(_ value: UInt64, at offset: Int) {
        var v = value
        for i in 0..<8 {
            backingBytes[offset + i] = UInt8(truncatingIfNeeded: v)
            v >>= 8
        }
    }

    private func readUInt64(at offset: Int) -> UInt64 {
        var result: UInt64 = 0
        for i in 0..<8 {
            result |= UInt64(backingBytes[offset + i]) << (i * 8)
        }
        return result
    }
}

/// Deterministic SplitMix64 PRNG for jittered CPU/GPU pipeline simulation.
public struct SplitMix64 {
    private var state: UInt64

    public init(seed: UInt64) {
        self.state = seed
    }

    public mutating func nextUInt64() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    public mutating func nextDouble() -> Double {
        Double(nextUInt64() >> 11) * (1.0 / Double(UInt64(1) << 53))
    }

    public mutating func nextDouble(in range: ClosedRange<Double>) -> Double {
        range.lowerBound + nextDouble() * (range.upperBound - range.lowerBound)
    }

    public mutating func nextInt(in range: ClosedRange<Int>) -> Int {
        let span = UInt64(range.upperBound - range.lowerBound + 1)
        return range.lowerBound + Int(nextUInt64() % span)
    }
}

public struct PipelineSimulationResult: Equatable {
    public let framesSimulated: Int
    public let maxFramesInFlight: Int
    public let maxObservedInFlight: Int
    public let cpuStallCount: Int
    public let totalCPUWaitMs: Double
    public let totalPipelineMs: Double
    public let averageFrameIntervalMs: Double
    public let stats: RingUtilizationStats
}

/// Simulates a multi-frame CPU encode + GPU execute pipeline with deterministic
/// timing jitter and variable per-frame uniform allocations.
public func simulateMetalPipeline(
    frames: Int = 300,
    maxFramesInFlight: Int = 3,
    sliceCapacity: Int = 65_536,
    seed: UInt64 = 0xC0FFEE_2026
) -> PipelineSimulationResult {
    let ring = MetalCommandRing(
        maxFramesInFlight: maxFramesInFlight,
        sliceCapacity: sliceCapacity,
        enableBackingVerification: true
    )
    var rng = SplitMix64(seed: seed)

    var cpuClockMs: Double = 0.0
    var gpuQueueFreeAtMs: Double = 0.0
    var gpuCompletionTimesMs: [Double] = []
    var maxObservedInFlight: Int = 0
    var cpuStallCount: Int = 0
    var totalCPUWaitMs: Double = 0.0

    for frame in 0..<frames {
        // Retire any GPU command buffers that finished before CPU reached this frame.
        while let earliest = gpuCompletionTimesMs.first, earliest <= cpuClockMs {
            gpuCompletionTimesMs.removeFirst()
            _ = ring.signalGPUComplete()
        }

        // Acquire a ring slot. If all slots are busy, wait for the oldest GPU frame.
        var lease = ring.beginFrame(frameIndex: frame)
        if lease == nil {
            if let earliest = gpuCompletionTimesMs.first {
                let waitMs = max(0.0, earliest - cpuClockMs)
                totalCPUWaitMs += waitMs
                cpuStallCount += 1
                cpuClockMs = earliest
                gpuCompletionTimesMs.removeFirst()
                _ = ring.signalGPUComplete()
                lease = ring.beginFrame(frameIndex: frame)
            }
        }

        guard let activeLease = lease else {
            break
        }

        // Encode 40 to 110 draws with varying uniform sizes (64 to 384 bytes).
        let drawCount = rng.nextInt(in: 40...110)
        for _ in 0..<drawCount {
            let uniformSize = rng.nextInt(in: 64...384)
            _ = ring.allocate(in: activeLease, byteCount: uniformSize)
        }

        // CPU encoding time with occasional spikes (e.g., animation / culling spikes).
        var cpuEncodeMs = rng.nextDouble(in: 4.5...10.5)
        if rng.nextDouble() < 0.08 {
            cpuEncodeMs += rng.nextDouble(in: 4.0...9.0)
        }
        cpuClockMs += cpuEncodeMs

        // Commit command buffer to serialized GPU queue.
        _ = ring.commitFrame(activeLease)
        var gpuExecMs = rng.nextDouble(in: 6.5...11.5)
        if rng.nextDouble() < 0.12 {
            gpuExecMs += rng.nextDouble(in: 5.0...10.0)
        }
        let gpuStartMs = max(cpuClockMs, gpuQueueFreeAtMs)
        let gpuFinishMs = gpuStartMs + gpuExecMs
        gpuQueueFreeAtMs = gpuFinishMs
        gpuCompletionTimesMs.append(gpuFinishMs)

        if ring.inFlightCount > maxObservedInFlight {
            maxObservedInFlight = ring.inFlightCount
        }
    }

    // Drain remaining GPU frames at end of simulation.
    while !gpuCompletionTimesMs.isEmpty {
        let finish = gpuCompletionTimesMs.removeFirst()
        cpuClockMs = max(cpuClockMs, finish)
        _ = ring.signalGPUComplete()
    }

    let stats = ring.utilizationStats()
    return PipelineSimulationResult(
        framesSimulated: frames,
        maxFramesInFlight: maxFramesInFlight,
        maxObservedInFlight: maxObservedInFlight,
        cpuStallCount: cpuStallCount,
        totalCPUWaitMs: totalCPUWaitMs,
        totalPipelineMs: gpuQueueFreeAtMs,
        averageFrameIntervalMs: gpuQueueFreeAtMs / Double(max(frames, 1)),
        stats: stats
    )
}
