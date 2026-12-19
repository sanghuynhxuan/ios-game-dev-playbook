import Foundation

// MARK: - Seeded RNG (SplitMix64)

public struct SplitMix64 {
    public private(set) var state: UInt64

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

    public mutating func nextUnitDouble() -> Double {
        Double(nextUInt64() >> 11) * (1.0 / Double(1 << 53))
    }

    public mutating func nextRange(_ lo: Double, _ hi: Double) -> Double {
        lo + (hi - lo) * nextUnitDouble()
    }
}

// MARK: - Shared Deterministic Physics (Identical on Client and Server)

public struct SharedMoveParams {
    public var maxSpeed: Double
    public var accel: Double
    public var decel: Double
    public var minX: Double
    public var maxX: Double

    public static let `default` = SharedMoveParams(
        maxSpeed: 8.0,
        accel: 42.0,
        decel: 36.0,
        minX: -25.0,
        maxX: 25.0
    )
}

public struct PlayerState: Equatable {
    public var pos: Double
    public var vel: Double

    public static let zero = PlayerState(pos: 0.0, vel: 0.0)
}

public struct InputCmd: Equatable {
    public var seq: UInt32
    public var moveInput: Double
    public var dt: Double
}

public func stepPlayerPhysics(
    _ state: PlayerState,
    moveInput: Double,
    dt: Double,
    params: SharedMoveParams
) -> PlayerState {
    let clampedInput = max(-1.0, min(1.0, moveInput))
    let targetVel = clampedInput * params.maxSpeed
    let rate = abs(clampedInput) > 1e-6 ? params.accel : params.decel
    let maxDelta = rate * dt
    var vel = state.vel
    let diff = targetVel - vel
    if abs(diff) <= maxDelta {
        vel = targetVel
    } else {
        vel += diff > 0 ? maxDelta : -maxDelta
    }

    var pos = state.pos + vel * dt
    if pos < params.minX {
        pos = params.minX
        if vel < 0 { vel = 0 }
    } else if pos > params.maxX {
        pos = params.maxX
        if vel > 0 { vel = 0 }
    }
    return PlayerState(pos: pos, vel: vel)
}

// MARK: - Deterministic Simulated Network Channel

public struct ChannelConfig {
    public var oneWayLatencySec: Double
    public var jitterSec: Double
    public var dropRate: Double

    public static let zeroLatency = ChannelConfig(oneWayLatencySec: 0.0, jitterSec: 0.0, dropRate: 0.0)
    public static let rtt120Clean = ChannelConfig(oneWayLatencySec: 0.06, jitterSec: 0.0, dropRate: 0.0)
    public static let rtt120Lossy = ChannelConfig(oneWayLatencySec: 0.06, jitterSec: 0.015, dropRate: 0.15)
}

public struct SimulatedChannel<Payload> {
    private struct InFlight {
        let deliverAt: Double
        let order: UInt64
        let payload: Payload
    }

    public let config: ChannelConfig
    private var rng: SplitMix64
    private var queue: [InFlight] = []
    private var sendCounter: UInt64 = 0
    public private(set) var sentCount: Int = 0
    public private(set) var droppedCount: Int = 0
    public private(set) var deliveredCount: Int = 0

    public init(config: ChannelConfig, seed: UInt64) {
        self.config = config
        self.rng = SplitMix64(seed: seed)
    }

    public mutating func send(_ payload: Payload, at now: Double) {
        sentCount += 1
        if config.dropRate > 0.0 && rng.nextUnitDouble() < config.dropRate {
            droppedCount += 1
            return
        }
        let jitter = config.jitterSec > 0.0 ? rng.nextRange(-config.jitterSec, config.jitterSec) : 0.0
        let delay = max(0.0, config.oneWayLatencySec + jitter)
        sendCounter += 1
        queue.append(InFlight(deliverAt: now + delay, order: sendCounter, payload: payload))
    }

    public mutating func receiveReady(at now: Double) -> [Payload] {
        var ready: [InFlight] = []
        var remaining: [InFlight] = []
        for item in queue {
            if item.deliverAt <= now + 1e-9 {
                ready.append(item)
            } else {
                remaining.append(item)
            }
        }
        queue = remaining
        ready.sort {
            if $0.deliverAt != $1.deliverAt { return $0.deliverAt < $1.deliverAt }
            return $0.order < $1.order
        }
        deliveredCount += ready.count
        return ready.map { $0.payload }
    }
}

// MARK: - Authoritative Server

public struct ServerSnapshot: Equatable {
    public var serverTick: Int
    public var lastProcessedSeq: UInt32
    public var state: PlayerState
    public var serverTime: Double
}

public struct ServerImpulse {
    public var atTick: Int
    public var deltaPos: Double
    public var deltaVel: Double
}

public struct AuthoritativeServer {
    public let params: SharedMoveParams
    public private(set) var state: PlayerState = .zero
    public private(set) var lastProcessedSeq: UInt32 = 0
    public private(set) var serverTick: Int = 0
    public var scheduledImpulse: ServerImpulse?

    public init(params: SharedMoveParams = .default, scheduledImpulse: ServerImpulse? = nil) {
        self.params = params
        self.scheduledImpulse = scheduledImpulse
    }

    public mutating func step(arrivedInputs: [InputCmd], now: Double) -> ServerSnapshot {
        // Process arrived inputs in ascending sequence order, rejecting stale/duplicates.
        let sorted = arrivedInputs.sorted { $0.seq < $1.seq }
        for cmd in sorted where cmd.seq > lastProcessedSeq {
            state = stepPlayerPhysics(state, moveInput: cmd.moveInput, dt: cmd.dt, params: params)
            lastProcessedSeq = cmd.seq
        }

        // Optional server-side authoritative impulse (e.g. trap knockback / collision).
        if let imp = scheduledImpulse, serverTick == imp.atTick {
            state.pos = max(params.minX, min(params.maxX, state.pos + imp.deltaPos))
            state.vel += imp.deltaVel
        }

        serverTick += 1
        return ServerSnapshot(
            serverTick: serverTick,
            lastProcessedSeq: lastProcessedSeq,
            state: state,
            serverTime: now
        )
    }
}

// MARK: - Client-Side Prediction & Reconciliation

public struct InputRingBuffer {
    public let capacity: Int
    private var buffer: [InputCmd] = []

    public init(capacity: Int = 128) {
        self.capacity = max(1, capacity)
        self.buffer.reserveCapacity(self.capacity)
    }

    public var count: Int { buffer.count }
    public var items: [InputCmd] { buffer }

    public mutating func push(_ cmd: InputCmd) {
        if buffer.count >= capacity {
            buffer.removeFirst(buffer.count - capacity + 1)
        }
        buffer.append(cmd)
    }

    public mutating func dropUpTo(seq: UInt32) {
        if let firstUnacked = buffer.firstIndex(where: { $0.seq > seq }) {
            if firstUnacked > 0 {
                buffer.removeFirst(firstUnacked)
            }
        } else {
            buffer.removeAll(keepingCapacity: true)
        }
    }
}

public struct PredictedClient {
    public let params: SharedMoveParams
    public let smoothRate: Double
    public let hardSnapThreshold: Double

    public private(set) var predictedState: PlayerState = .zero
    public private(set) var visualOffset: Double = 0.0
    public private(set) var unackedInputs: InputRingBuffer
    public private(set) var nextSeq: UInt32 = 1
    public private(set) var lastAckedSeq: UInt32 = 0
    public private(set) var lastServerTick: Int = -1
    public private(set) var staleSnapshotsIgnored: Int = 0
    public private(set) var reconcileCount: Int = 0
    public private(set) var maxUnackedObserved: Int = 0

    public var renderedPos: Double {
        predictedState.pos + visualOffset
    }

    public init(
        params: SharedMoveParams = .default,
        ringCapacity: Int = 128,
        smoothRate: Double = 14.0,
        hardSnapThreshold: Double = 6.0
    ) {
        self.params = params
        self.unackedInputs = InputRingBuffer(capacity: ringCapacity)
        self.smoothRate = smoothRate
        self.hardSnapThreshold = hardSnapThreshold
    }

    /// Samples input, predicts locally, buffers unacked command, and decays visual smoothing offset.
    public mutating func sampleAndPredict(moveInput: Double, dt: Double) -> InputCmd {
        let cmd = InputCmd(seq: nextSeq, moveInput: moveInput, dt: dt)
        nextSeq &+= 1
        unackedInputs.push(cmd)
        if unackedInputs.count > maxUnackedObserved {
            maxUnackedObserved = unackedInputs.count
        }
        predictedState = stepPlayerPhysics(predictedState, moveInput: cmd.moveInput, dt: cmd.dt, params: params)

        // Exponentially smooth any residual visual correction offset toward zero.
        if abs(visualOffset) > 1e-9 {
            visualOffset *= exp(-smoothRate * dt)
            if abs(visualOffset) < 1e-6 {
                visualOffset = 0.0
            }
        }
        return cmd
    }

    /// Reconciles an authoritative server snapshot. Returns raw position correction magnitude, or nil if stale.
    @discardableResult
    public mutating func reconcile(snapshot: ServerSnapshot) -> Double? {
        if snapshot.lastProcessedSeq < lastAckedSeq {
            staleSnapshotsIgnored += 1
            return nil
        }
        if snapshot.lastProcessedSeq == lastAckedSeq && snapshot.serverTick <= lastServerTick {
            staleSnapshotsIgnored += 1
            return nil
        }

        let oldPredictedPos = predictedState.pos
        let oldRenderedPos = renderedPos

        lastAckedSeq = snapshot.lastProcessedSeq
        lastServerTick = snapshot.serverTick
        unackedInputs.dropUpTo(seq: snapshot.lastProcessedSeq)

        // Reset to server authoritative state and replay all remaining unacked inputs in order.
        var replayed = snapshot.state
        for cmd in unackedInputs.items {
            replayed = stepPlayerPhysics(replayed, moveInput: cmd.moveInput, dt: cmd.dt, params: params)
        }
        predictedState = replayed
        reconcileCount += 1

        let rawCorrection = abs(predictedState.pos - oldPredictedPos)
        let newOffset = oldRenderedPos - predictedState.pos
        if abs(newOffset) > hardSnapThreshold {
            visualOffset = 0.0
        } else {
            visualOffset = newOffset
        }
        return rawCorrection
    }
}

// MARK: - Deterministic Simulation Harness

public struct TracePoint {
    public var time: Double
    public var clientPredicted: Double
    public var serverAuth: Double
    public var reconciledVisual: Double
    public var rawReconError: Double
    public var visualErrorOffset: Double
    public var unackedCount: Int
}

public struct SimulationResult {
    public var trace: [TracePoint]
    public var finalClientPos: Double
    public var finalServerPos: Double
    public var finalVisualPos: Double
    public var maxRawReconError: Double
    public var maxUnackedCount: Int
    public var c2sDropped: Int
    public var s2cDropped: Int
    public var staleIgnored: Int
}

public func runPredictionSimulation(
    ticks: Int,
    dt: Double = 1.0 / 60.0,
    channelConfig: ChannelConfig,
    seed: UInt64,
    serverImpulse: ServerImpulse? = nil,
    inputProvider: (Int, Double) -> Double
) -> SimulationResult {
    var server = AuthoritativeServer(params: .default, scheduledImpulse: serverImpulse)
    var client = PredictedClient(params: .default)
    var c2s = SimulatedChannel<InputCmd>(config: channelConfig, seed: seed ^ 0x1111_2222)
    var s2c = SimulatedChannel<ServerSnapshot>(config: channelConfig, seed: seed ^ 0x3333_4444)

    var trace: [TracePoint] = []
    trace.reserveCapacity(ticks)
    var maxReconErr = 0.0

    for tick in 0..<ticks {
        let now = Double(tick) * dt

        // 1. Client samples local input, predicts immediately, and transmits command.
        let move = inputProvider(tick, now)
        let cmd = client.sampleAndPredict(moveInput: move, dt: dt)
        c2s.send(cmd, at: now)

        // 2. Server receives arrived client inputs, steps authoritative physics, broadcasts snapshot.
        let arrivedInputs = c2s.receiveReady(at: now)
        let snap = server.step(arrivedInputs: arrivedInputs, now: now)
        s2c.send(snap, at: now)

        // 3. Client receives arrived snapshots and reconciles.
        var stepReconErr = 0.0
        let arrivedSnaps = s2c.receiveReady(at: now)
        for s in arrivedSnaps {
            if let err = client.reconcile(snapshot: s) {
                stepReconErr = max(stepReconErr, err)
            }
        }
        maxReconErr = max(maxReconErr, stepReconErr)

        trace.append(TracePoint(
            time: now,
            clientPredicted: client.predictedState.pos,
            serverAuth: server.state.pos,
            reconciledVisual: client.renderedPos,
            rawReconError: stepReconErr,
            visualErrorOffset: abs(client.visualOffset),
            unackedCount: client.unackedInputs.count
        ))
    }

    return SimulationResult(
        trace: trace,
        finalClientPos: client.predictedState.pos,
        finalServerPos: server.state.pos,
        finalVisualPos: client.renderedPos,
        maxRawReconError: maxReconErr,
        maxUnackedCount: client.maxUnackedObserved,
        c2sDropped: c2s.droppedCount,
        s2cDropped: s2c.droppedCount,
        staleIgnored: client.staleSnapshotsIgnored
    )
}
