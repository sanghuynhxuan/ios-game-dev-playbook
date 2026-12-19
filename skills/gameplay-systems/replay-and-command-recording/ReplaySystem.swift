import Foundation

public struct InputFlags {
    public static let none: UInt16   = 0
    public static let left: UInt16   = 1 << 0
    public static let right: UInt16  = 1 << 1
    public static let jump: UInt16   = 1 << 2
    public static let dash: UInt16   = 1 << 3
    public static let attack: UInt16 = 1 << 4
}

public struct SimConfig: Codable, Equatable {
    public let simVersion: UInt32
    public let moveAccelMilli: Int32
    public let maxSpeedMilli: Int32
    public let frictionMilli: Int32
    public let gravityMilli: Int32
    public let jumpVelMilli: Int32
    public let dashVelMilli: Int32
    public let dashCooldownTicks: UInt16

    public static let standard = SimConfig(
        simVersion: 1,
        moveAccelMilli: 120,
        maxSpeedMilli: 600,
        frictionMilli: 60,
        gravityMilli: -95,
        jumpVelMilli: 1100,
        dashVelMilli: 1200,
        dashCooldownTicks: 45
    )

    public init(
        simVersion: UInt32,
        moveAccelMilli: Int32,
        maxSpeedMilli: Int32,
        frictionMilli: Int32,
        gravityMilli: Int32,
        jumpVelMilli: Int32,
        dashVelMilli: Int32,
        dashCooldownTicks: UInt16
    ) {
        self.simVersion = simVersion
        self.moveAccelMilli = moveAccelMilli
        self.maxSpeedMilli = maxSpeedMilli
        self.frictionMilli = frictionMilli
        self.gravityMilli = gravityMilli
        self.jumpVelMilli = jumpVelMilli
        self.dashVelMilli = dashVelMilli
        self.dashCooldownTicks = dashCooldownTicks
    }
}

public struct SimState: Codable, Equatable {
    public var tick: UInt32
    public var xMilli: Int32
    public var yMilli: Int32
    public var vxMilli: Int32
    public var vyMilli: Int32
    public var grounded: Bool
    public var dashCooldown: UInt16
    public var score: Int32
    public var rngState: UInt64

    public init(seed: UInt64) {
        self.tick = 0
        self.xMilli = 0
        self.yMilli = 0
        self.vxMilli = 0
        self.vyMilli = 0
        self.grounded = true
        self.dashCooldown = 0
        self.score = 0
        self.rngState = seed
    }

    public init(
        tick: UInt32,
        xMilli: Int32,
        yMilli: Int32,
        vxMilli: Int32,
        vyMilli: Int32,
        grounded: Bool,
        dashCooldown: UInt16,
        score: Int32,
        rngState: UInt64
    ) {
        self.tick = tick
        self.xMilli = xMilli
        self.yMilli = yMilli
        self.vxMilli = vxMilli
        self.vyMilli = vyMilli
        self.grounded = grounded
        self.dashCooldown = dashCooldown
        self.score = score
        self.rngState = rngState
    }

    /// 64-bit FNV-1a state digest for fast desync detection.
    public func stateHash() -> UInt64 {
        var h: UInt64 = 14695981039346656037
        func mix(_ v: UInt64) {
            h ^= v
            h = h &* 1099511628211
        }
        mix(UInt64(tick))
        mix(UInt64(bitPattern: Int64(xMilli)))
        mix(UInt64(bitPattern: Int64(yMilli)))
        mix(UInt64(bitPattern: Int64(vxMilli)))
        mix(UInt64(bitPattern: Int64(vyMilli)))
        mix(grounded ? 1 : 0)
        mix(UInt64(dashCooldown))
        mix(UInt64(bitPattern: Int64(score)))
        mix(rngState)
        return h
    }
}

public enum SimWorld {
    private static func nextRandom(_ state: inout UInt64) -> UInt64 {
        state &+= 0x9e3779b97f4a7c15
        var z = state
        z = (z ^ (z >> 30)) &* 0xbf58476d1ce4e5b9
        z = (z ^ (z >> 27)) &* 0x94d049bb133111eb
        return z ^ (z >> 31)
    }

    /// Pure integer-arithmetic simulation step (100% platform- and frame-rate-deterministic).
    public static func step(_ s: inout SimState, input: UInt16, config: SimConfig) {
        let moveLeft = (input & InputFlags.left) != 0
        let moveRight = (input & InputFlags.right) != 0

        if moveRight && !moveLeft {
            s.vxMilli = min(config.maxSpeedMilli, s.vxMilli + config.moveAccelMilli)
        } else if moveLeft && !moveRight {
            s.vxMilli = max(-config.maxSpeedMilli, s.vxMilli - config.moveAccelMilli)
        } else {
            if s.vxMilli > 0 {
                s.vxMilli = max(0, s.vxMilli - config.frictionMilli)
            } else if s.vxMilli < 0 {
                s.vxMilli = min(0, s.vxMilli + config.frictionMilli)
            }
        }

        if (input & InputFlags.jump) != 0 && s.grounded {
            s.vyMilli = config.jumpVelMilli
            s.grounded = false
        }

        if s.dashCooldown > 0 {
            s.dashCooldown -= 1
        }
        if (input & InputFlags.dash) != 0 && s.dashCooldown == 0 {
            let dir: Int32 = moveLeft ? -1 : 1
            s.vxMilli = dir * config.dashVelMilli
            s.dashCooldown = config.dashCooldownTicks
        }

        s.vyMilli += config.gravityMilli
        s.xMilli += s.vxMilli
        s.yMilli += s.vyMilli

        if s.yMilli <= 0 {
            s.yMilli = 0
            s.vyMilli = 0
            s.grounded = true
        }

        if (input & InputFlags.attack) != 0 {
            let roll = Int32(nextRandom(&s.rngState) % 10)
            s.score += 5 + roll
        } else if abs(s.vxMilli) > 0 && (s.tick % 15 == 0) {
            s.score += 1
        }

        s.tick += 1
    }
}

/// Compact 4-byte RLE run: input bitmask held for `count` consecutive ticks (1...65535).
public struct RLEInputRun: Codable, Equatable {
    public let mask: UInt16
    public var count: UInt16

    public init(mask: UInt16, count: UInt16) {
        self.mask = mask
        self.count = count
    }
}

public struct ReplayKeyframe: Codable, Equatable {
    public let tick: UInt32
    public let state: SimState
    public let stateHash: UInt64

    public init(tick: UInt32, state: SimState) {
        self.tick = tick
        self.state = state
        self.stateHash = state.stateHash()
    }

    public init(tick: UInt32, state: SimState, stateHash: UInt64) {
        self.tick = tick
        self.state = state
        self.stateHash = stateHash
    }
}

public struct ReplayRecording: Codable, Equatable {
    public let simVersion: UInt32
    public let initialState: SimState
    public let totalTicks: UInt32
    public let keyframeInterval: UInt32
    public let runs: [RLEInputRun]
    public let keyframes: [ReplayKeyframe]
    public let finalStateHash: UInt64

    public var rawInputBytes: Int {
        Int(totalTicks) * MemoryLayout<UInt16>.size
    }

    public var rleInputBytes: Int {
        runs.count * (MemoryLayout<UInt16>.size * 2)
    }

    public var compressionRatio: Double {
        guard rleInputBytes > 0 else { return 1.0 }
        return Double(rawInputBytes) / Double(rleInputBytes)
    }

    /// Compact little-endian binary serialization (magic "RPL1").
    public func encodeBinary() -> Data {
        var data = Data()
        func putU16(_ v: UInt16) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        func putU32(_ v: UInt32) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        func putI32(_ v: Int32) { putU32(UInt32(bitPattern: v)) }
        func putU64(_ v: UInt64) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        func putState(_ s: SimState) {
            putU32(s.tick)
            putI32(s.xMilli)
            putI32(s.yMilli)
            putI32(s.vxMilli)
            putI32(s.vyMilli)
            data.append(s.grounded ? 1 : 0)
            putU16(s.dashCooldown)
            putI32(s.score)
            putU64(s.rngState)
        }

        data.append(contentsOf: [0x52, 0x50, 0x4C, 0x31]) // "RPL1"
        putU32(simVersion)
        putU32(totalTicks)
        putU32(keyframeInterval)
        putU64(finalStateHash)
        putState(initialState)

        putU32(UInt32(runs.count))
        for r in runs {
            putU16(r.mask)
            putU16(r.count)
        }

        putU32(UInt32(keyframes.count))
        for kf in keyframes {
            putU32(kf.tick)
            putU64(kf.stateHash)
            putState(kf.state)
        }
        return data
    }

    public static func decodeBinary(_ data: Data) -> ReplayRecording? {
        var offset = 0
        func need(_ n: Int) -> Bool { offset + n <= data.count }
        func readU8() -> UInt8? {
            guard need(1) else { return nil }
            let v = data[offset]
            offset += 1
            return v
        }
        func readU16() -> UInt16? {
            guard need(2) else { return nil }
            let b0 = UInt16(data[offset])
            let b1 = UInt16(data[offset + 1]) << 8
            offset += 2
            return b0 | b1
        }
        func readU32() -> UInt32? {
            guard need(4) else { return nil }
            var v: UInt32 = 0
            for i in 0..<4 { v |= UInt32(data[offset + i]) << (i * 8) }
            offset += 4
            return v
        }
        func readI32() -> Int32? {
            guard let u = readU32() else { return nil }
            return Int32(bitPattern: u)
        }
        func readU64() -> UInt64? {
            guard need(8) else { return nil }
            var v: UInt64 = 0
            for i in 0..<8 { v |= UInt64(data[offset + i]) << (i * 8) }
            offset += 8
            return v
        }
        func readState() -> SimState? {
            guard let tick = readU32(),
                  let x = readI32(),
                  let y = readI32(),
                  let vx = readI32(),
                  let vy = readI32(),
                  let g = readU8(),
                  let cd = readU16(),
                  let sc = readI32(),
                  let rng = readU64() else { return nil }
            return SimState(
                tick: tick, xMilli: x, yMilli: y, vxMilli: vx, vyMilli: vy,
                grounded: g != 0, dashCooldown: cd, score: sc, rngState: rng
            )
        }

        guard need(4),
              data[0] == 0x52, data[1] == 0x50, data[2] == 0x4C, data[3] == 0x31 else {
            return nil
        }
        offset = 4
        guard let simVer = readU32(),
              let totalTicks = readU32(),
              let kfInterval = readU32(),
              let finalHash = readU64(),
              let initState = readState(),
              let runCount = readU32() else { return nil }

        var runs: [RLEInputRun] = []
        runs.reserveCapacity(Int(runCount))
        for _ in 0..<runCount {
            guard let m = readU16(), let c = readU16() else { return nil }
            runs.append(RLEInputRun(mask: m, count: c))
        }

        guard let kfCount = readU32() else { return nil }
        var kfs: [ReplayKeyframe] = []
        kfs.reserveCapacity(Int(kfCount))
        for _ in 0..<kfCount {
            guard let t = readU32(), let h = readU64(), let st = readState() else { return nil }
            kfs.append(ReplayKeyframe(tick: t, state: st, stateHash: h))
        }

        return ReplayRecording(
            simVersion: simVer,
            initialState: initState,
            totalTicks: totalTicks,
            keyframeInterval: kfInterval,
            runs: runs,
            keyframes: kfs,
            finalStateHash: finalHash
        )
    }
}

public struct ReplayRecorder {
    public let config: SimConfig
    public let initialState: SimState
    public let keyframeInterval: UInt32
    public private(set) var currentState: SimState
    public private(set) var runs: [RLEInputRun] = []
    public private(set) var keyframes: [ReplayKeyframe] = []

    public init(initialState: SimState, config: SimConfig = .standard, keyframeInterval: UInt32 = 120) {
        self.config = config
        self.initialState = initialState
        self.keyframeInterval = max(1, keyframeInterval)
        self.currentState = initialState
        self.keyframes.append(ReplayKeyframe(tick: initialState.tick, state: initialState))
    }

    public mutating func recordTick(input: UInt16) {
        if let last = runs.last, last.mask == input, last.count < UInt16.max {
            runs[runs.count - 1].count += 1
        } else {
            runs.append(RLEInputRun(mask: input, count: 1))
        }

        SimWorld.step(&currentState, input: input, config: config)

        let elapsed = currentState.tick - initialState.tick
        if elapsed % keyframeInterval == 0 {
            keyframes.append(ReplayKeyframe(tick: currentState.tick, state: currentState))
        }
    }

    public func finalize() -> ReplayRecording {
        ReplayRecording(
            simVersion: config.simVersion,
            initialState: initialState,
            totalTicks: currentState.tick - initialState.tick,
            keyframeInterval: keyframeInterval,
            runs: runs,
            keyframes: keyframes,
            finalStateHash: currentState.stateHash()
        )
    }
}

public enum VerificationResult: Equatable {
    case verified(finalHash: UInt64)
    case versionMismatch(recorded: UInt32, runtime: UInt32)
    case desync(atTick: UInt32, expectedHash: UInt64, actualHash: UInt64)
}

public struct ReplayPlayer {
    public let recording: ReplayRecording
    public let config: SimConfig
    public private(set) var currentState: SimState
    private let runStartTicks: [UInt32]

    public init(recording: ReplayRecording, config: SimConfig = .standard) {
        self.recording = recording
        self.config = config
        self.currentState = recording.initialState
        var starts: [UInt32] = []
        starts.reserveCapacity(recording.runs.count)
        var cursor: UInt32 = recording.initialState.tick
        for r in recording.runs {
            starts.append(cursor)
            cursor += UInt32(r.count)
        }
        self.runStartTicks = starts
    }

    /// Binary search over RLE runs for O(log R) input lookup at any tick.
    public func input(atTick tick: UInt32) -> UInt16 {
        guard !runStartTicks.isEmpty else { return InputFlags.none }
        var lo = 0
        var hi = runStartTicks.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if runStartTicks[mid] <= tick {
                lo = mid
            } else {
                hi = mid - 1
            }
        }
        return recording.runs[lo].mask
    }

    /// O(log K + keyframeInterval) seek forward or backward using nearest prior keyframe.
    /// Returns the number of simulation ticks executed to reach `targetTick`.
    @discardableResult
    public mutating func seek(to targetTick: UInt32) -> UInt32 {
        let clamped = min(recording.initialState.tick + recording.totalTicks, max(recording.initialState.tick, targetTick))

        // Find latest keyframe with tick <= clamped.
        var bestState = recording.initialState
        for kf in recording.keyframes where kf.tick <= clamped {
            bestState = kf.state
        }

        currentState = bestState
        var simulated: UInt32 = 0
        while currentState.tick < clamped {
            let mask = input(atTick: currentState.tick)
            SimWorld.step(&currentState, input: mask, config: config)
            simulated += 1
        }
        return simulated
    }

    /// Full linear replay verifying every keyframe hash and the final world hash.
    public func verifyIntegrity(checkVersion: Bool = true) -> VerificationResult {
        if checkVersion && recording.simVersion != config.simVersion {
            return .versionMismatch(recorded: recording.simVersion, runtime: config.simVersion)
        }

        var state = recording.initialState
        let kfMap: [UInt32: UInt64] = Dictionary(uniqueKeysWithValues: recording.keyframes.map { ($0.tick, $0.stateHash) })

        if let expected0 = kfMap[state.tick], expected0 != state.stateHash() {
            return .desync(atTick: state.tick, expectedHash: expected0, actualHash: state.stateHash())
        }

        for run in recording.runs {
            for _ in 0..<run.count {
                SimWorld.step(&state, input: run.mask, config: config)
                if let expected = kfMap[state.tick], expected != state.stateHash() {
                    return .desync(atTick: state.tick, expectedHash: expected, actualHash: state.stateHash())
                }
            }
        }

        let actualFinal = state.stateHash()
        if actualFinal != recording.finalStateHash {
            return .desync(atTick: state.tick, expectedHash: recording.finalStateHash, actualHash: actualFinal)
        }
        return .verified(finalHash: actualFinal)
    }
}
