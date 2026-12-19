import Foundation

// MARK: - Deterministic 2-Player Fighting/Action Game State (Fixed-Point Int64)

public struct FrameInput: Equatable {
    public var move: Int8     // -1 left, 0 neutral, +1 right
    public var attack: Bool
    public var dash: Bool

    public static let neutral = FrameInput(move: 0, attack: false, dash: false)

    public init(move: Int8 = 0, attack: Bool = false, dash: Bool = false) {
        self.move = max(-1, min(1, move))
        self.attack = attack
        self.dash = dash
    }
}

public struct FighterState: Equatable {
    public static let scale: Int64 = 1024 // 1.0 world unit = 1024 fixed units

    public var x: Int64
    public var vx: Int64
    public var hp: Int32
    public var attackTimer: Int32
    public var dashCooldown: Int32
    public var hitstun: Int32
    public var facing: Int8

    public var posUnits: Double {
        Double(x) / Double(Self.scale)
    }
}

public struct GameState: Equatable {
    public var frame: Int
    public var p0: FighterState
    public var p1: FighterState

    public static let initial = GameState(
        frame: 0,
        p0: FighterState(x: -3 * FighterState.scale, vx: 0, hp: 100, attackTimer: 0, dashCooldown: 0, hitstun: 0, facing: 1),
        p1: FighterState(x: 3 * FighterState.scale, vx: 0, hp: 100, attackTimer: 0, dashCooldown: 0, hitstun: 0, facing: -1)
    )

    public func checksum() -> UInt64 {
        var h: UInt64 = 14695981039346656037
        let prime: UInt64 = 1099511628211
        func feed(_ v: UInt64) {
            var x = v
            for _ in 0..<8 {
                h ^= UInt64(UInt8(truncatingIfNeeded: x))
                h &*= prime
                x >>= 8
            }
        }
        feed(UInt64(bitPattern: Int64(frame)))
        for f in [p0, p1] {
            feed(UInt64(bitPattern: f.x))
            feed(UInt64(bitPattern: f.vx))
            feed(UInt64(bitPattern: Int64(f.hp)))
            feed(UInt64(bitPattern: Int64(f.attackTimer)))
            feed(UInt64(bitPattern: Int64(f.dashCooldown)))
            feed(UInt64(bitPattern: Int64(f.hitstun)))
            feed(UInt64(bitPattern: Int64(f.facing)))
        }
        return h
    }
}

public func stepGameState(_ state: GameState, p0Input: FrameInput, p1Input: FrameInput) -> GameState {
    var next = state
    next.frame += 1

    let accel: Int64 = 64
    let maxWalkVx: Int64 = 160      // ~9.37 units/s at 60 Hz
    let dashVx: Int64 = 420         // snappy burst impulse
    let arenaLimit: Int64 = 12 * FighterState.scale
    let attackRange: Int64 = 2400   // ~2.34 units

    func updateMovement(_ f: inout FighterState, input: FrameInput) {
        if f.dashCooldown > 0 { f.dashCooldown -= 1 }
        if f.attackTimer > 0 { f.attackTimer -= 1 }

        if f.hitstun > 0 {
            f.hitstun -= 1
            f.vx = (f.vx * 85) / 100
        } else {
            if input.move != 0 {
                f.facing = input.move
            }
            if input.dash && f.dashCooldown == 0 {
                let dir: Int64 = input.move != 0 ? Int64(input.move) : Int64(f.facing)
                f.vx = dir * dashVx
                f.dashCooldown = 18
            } else if input.move != 0 {
                let target = Int64(input.move) * maxWalkVx
                if f.vx < target {
                    f.vx = min(target, f.vx + accel)
                } else if f.vx > target {
                    f.vx = max(target, f.vx - accel)
                }
            } else {
                f.vx = (f.vx * 78) / 100
                if abs(f.vx) < 8 { f.vx = 0 }
            }

            if input.attack && f.attackTimer == 0 {
                f.attackTimer = 10 // active on frames 6..8
            }
        }

        f.x += f.vx
        if f.x < -arenaLimit { f.x = -arenaLimit; f.vx = 0 }
        if f.x > arenaLimit { f.x = arenaLimit; f.vx = 0 }
    }

    updateMovement(&next.p0, input: p0Input)
    updateMovement(&next.p1, input: p1Input)

    // Symmetric hit detection on active attack window (attackTimer == 7)
    let p0Hits = (next.p0.attackTimer == 7) && (next.p0.hitstun == 0) && abs(next.p1.x - next.p0.x) <= attackRange
    let p1Hits = (next.p1.attackTimer == 7) && (next.p1.hitstun == 0) && abs(next.p0.x - next.p1.x) <= attackRange

    if p0Hits {
        next.p1.hp = max(0, next.p1.hp - 10)
        next.p1.hitstun = 8
        let pushDir: Int64 = next.p1.x >= next.p0.x ? 1 : -1
        next.p1.vx = pushDir * 320
    }
    if p1Hits {
        next.p0.hp = max(0, next.p0.hp - 10)
        next.p0.hitstun = 8
        let pushDir: Int64 = next.p0.x >= next.p1.x ? 1 : -1
        next.p0.vx = pushDir * 320
    }

    return next
}

// MARK: - Circular State Snapshot Ring Buffer

public struct StateSnapshotRing {
    public let capacity: Int
    private var frames: [Int]
    private var states: [GameState]

    public init(capacity: Int) {
        self.capacity = max(2, capacity)
        self.frames = Array(repeating: -1, count: self.capacity)
        self.states = Array(repeating: .initial, count: self.capacity)
    }

    public mutating func save(frame: Int, state: GameState) {
        let slot = frame % capacity
        frames[slot] = frame
        states[slot] = state
    }

    public func load(frame: Int) -> GameState? {
        guard frame >= 0 else { return nil }
        let slot = frame % capacity
        return frames[slot] == frame ? states[slot] : nil
    }
}

// MARK: - Per-Frame Input History Ring

public struct InputHistoryEntry {
    public var frame: Int = -1
    public var localInput: FrameInput = .neutral
    public var hasLocal: Bool = false
    public var usedRemoteInput: FrameInput = .neutral
    public var confirmedRemoteInput: FrameInput? = nil
}

public struct InputHistoryRing {
    public let capacity: Int
    private var entries: [InputHistoryEntry]

    public init(capacity: Int) {
        self.capacity = max(8, capacity)
        self.entries = Array(repeating: InputHistoryEntry(), count: self.capacity)
    }

    private mutating func ensureSlot(frame: Int) -> Int {
        let idx = frame % capacity
        if entries[idx].frame != frame {
            entries[idx] = InputHistoryEntry(frame: frame)
        }
        return idx
    }

    public mutating func setLocal(frame: Int, input: FrameInput) {
        let idx = ensureSlot(frame: frame)
        entries[idx].localInput = input
        entries[idx].hasLocal = true
    }

    public func localInput(for frame: Int) -> FrameInput {
        let idx = frame % capacity
        if entries[idx].frame == frame && entries[idx].hasLocal {
            return entries[idx].localInput
        }
        return .neutral
    }

    public mutating func setUsedRemote(frame: Int, input: FrameInput) {
        let idx = ensureSlot(frame: frame)
        entries[idx].usedRemoteInput = input
    }

    public func usedRemoteInput(for frame: Int) -> FrameInput {
        let idx = frame % capacity
        return entries[idx].frame == frame ? entries[idx].usedRemoteInput : .neutral
    }

    /// Stores confirmed remote input; returns false if already stored for this exact frame.
    @discardableResult
    public mutating func setConfirmedRemote(frame: Int, input: FrameInput) -> Bool {
        let idx = ensureSlot(frame: frame)
        if entries[idx].confirmedRemoteInput != nil {
            return false
        }
        entries[idx].confirmedRemoteInput = input
        return true
    }

    public func confirmedRemoteInput(for frame: Int) -> FrameInput? {
        guard frame >= 0 else { return nil }
        let idx = frame % capacity
        return entries[idx].frame == frame ? entries[idx].confirmedRemoteInput : nil
    }
}

// MARK: - GGPO-Style Rollback Session

public struct RollbackEvent {
    public var atFrame: Int
    public var rollbackToFrame: Int
    public var depth: Int
    public var visualSnapUnits: Double
}

public struct RollbackSession {
    public let localPlayerIndex: Int
    public let maxRollbackFrames: Int
    public let inputDelay: Int

    public private(set) var currentFrame: Int = 0
    public private(set) var confirmedFrame: Int = -1
    public private(set) var currentState: GameState = .initial
    public private(set) var lastConfirmedRemoteInput: FrameInput = .neutral

    public private(set) var stateRing: StateSnapshotRing
    public private(set) var inputHistory: InputHistoryRing

    public private(set) var rollbackCount: Int = 0
    public private(set) var totalResimFrames: Int = 0
    public private(set) var maxRollbackDepth: Int = 0
    public private(set) var stallCount: Int = 0
    public private(set) var maxVisualSnapUnits: Double = 0.0
    public private(set) var events: [RollbackEvent] = []

    public init(localPlayerIndex: Int, maxRollbackFrames: Int = 8, inputDelay: Int = 0) {
        self.localPlayerIndex = localPlayerIndex
        self.maxRollbackFrames = max(1, maxRollbackFrames)
        self.inputDelay = max(0, inputDelay)
        self.stateRing = StateSnapshotRing(capacity: self.maxRollbackFrames + 1)
        self.inputHistory = InputHistoryRing(capacity: max(32, self.maxRollbackFrames * 4 + self.inputDelay + 8))

        // Pre-seed frames 0 ..< inputDelay with neutral inputs on both peers.
        for f in 0..<self.inputDelay {
            self.inputHistory.setLocal(frame: f, input: .neutral)
            _ = self.inputHistory.setConfirmedRemote(frame: f, input: .neutral)
        }
    }

    public var canAdvanceFrame: Bool {
        (currentFrame - (confirmedFrame + 1)) < maxRollbackFrames
    }

    private func remoteFighterPos(_ state: GameState) -> Double {
        localPlayerIndex == 0 ? state.p1.posUnits : state.p0.posUnits
    }

    private func stepWith(_ state: GameState, local: FrameInput, remote: FrameInput) -> GameState {
        if localPlayerIndex == 0 {
            return stepGameState(state, p0Input: local, p1Input: remote)
        } else {
            return stepGameState(state, p0Input: remote, p1Input: local)
        }
    }

    /// Computes expected remote input for frame `f`: confirmed if arrived, else repeat last confirmed <= f.
    private func expectedRemoteInput(for frame: Int, fallback: FrameInput) -> FrameInput {
        if let confirmed = inputHistory.confirmedRemoteInput(for: frame) {
            return confirmed
        }
        // Scan backward within recent history for latest confirmed input
        let minScan = max(0, frame - maxRollbackFrames - inputDelay - 4)
        if frame > minScan {
            for prev in stride(from: frame - 1, through: minScan, by: -1) {
                if let c = inputHistory.confirmedRemoteInput(for: prev) {
                    return c
                }
            }
        }
        return fallback
    }

    /// Advances simulation by 1 frame using local input + confirmed/predicted remote input.
    /// Returns the delayed local input packet to send to the remote peer, or nil if stalled.
    public mutating func advanceFrame(localRawInput: FrameInput) -> (frame: Int, input: FrameInput)? {
        guard canAdvanceFrame else {
            stallCount += 1
            return nil
        }

        let targetFrame = currentFrame + inputDelay
        inputHistory.setLocal(frame: targetFrame, input: localRawInput)

        // Save snapshot BEFORE stepping currentFrame so rollback can restore exact pre-step state.
        stateRing.save(frame: currentFrame, state: currentState)

        let localForFrame = inputHistory.localInput(for: currentFrame)
        let remoteForFrame: FrameInput
        if let confirmed = inputHistory.confirmedRemoteInput(for: currentFrame) {
            remoteForFrame = confirmed
            lastConfirmedRemoteInput = confirmed
        } else {
            remoteForFrame = lastConfirmedRemoteInput
        }
        inputHistory.setUsedRemote(frame: currentFrame, input: remoteForFrame)

        currentState = stepWith(currentState, local: localForFrame, remote: remoteForFrame)
        currentFrame += 1

        // Advance confirmedFrame contiguously if remote input for newly stepped frame was already present.
        while confirmedFrame + 1 < currentFrame && inputHistory.confirmedRemoteInput(for: confirmedFrame + 1) != nil {
            confirmedFrame += 1
            if let c = inputHistory.confirmedRemoteInput(for: confirmedFrame) {
                lastConfirmedRemoteInput = c
            }
        }

        return (targetFrame, localRawInput)
    }

    /// Ingests an arriving remote input packet; rolls back and re-simulates if prediction differed.
    /// Returns exact rollback depth (0 if prediction matched or packet was for a future/duplicate frame).
    @discardableResult
    public mutating func receiveRemoteInput(frame: Int, input: FrameInput) -> Int {
        guard frame >= 0 else { return 0 }
        // Ignore already-confirmed frames or duplicates
        if frame <= confirmedFrame { return 0 }
        let inserted = inputHistory.setConfirmedRemote(frame: frame, input: input)
        if !inserted { return 0 }

        // Future frame not yet simulated: buffered for later, zero rollback needed.
        if frame >= currentFrame {
            return 0
        }

        // Scan unconfirmed simulated frames to find earliest divergence between expected and used remote input.
        let scanStart = max(0, confirmedFrame + 1)
        var earliestMispredict: Int? = nil
        var runningPred = confirmedFrame >= 0
            ? (inputHistory.confirmedRemoteInput(for: confirmedFrame) ?? lastConfirmedRemoteInput)
            : .neutral

        for f in scanStart..<currentFrame {
            if let c = inputHistory.confirmedRemoteInput(for: f) {
                runningPred = c
            }
            if runningPred != inputHistory.usedRemoteInput(for: f) {
                earliestMispredict = f
                break
            }
        }

        var depth = 0
        if let rewindFrame = earliestMispredict, var restored = stateRing.load(frame: rewindFrame) {
            let preRemoteX = remoteFighterPos(currentState)
            var pred = rewindFrame > 0
                ? (inputHistory.confirmedRemoteInput(for: rewindFrame - 1) ?? expectedRemoteInput(for: rewindFrame - 1, fallback: .neutral))
                : .neutral

            for f in rewindFrame..<currentFrame {
                stateRing.save(frame: f, state: restored)
                if let c = inputHistory.confirmedRemoteInput(for: f) {
                    pred = c
                }
                inputHistory.setUsedRemote(frame: f, input: pred)
                let lIn = inputHistory.localInput(for: f)
                restored = stepWith(restored, local: lIn, remote: pred)
            }

            currentState = restored
            let postRemoteX = remoteFighterPos(currentState)
            let snapDist = abs(postRemoteX - preRemoteX)

            depth = currentFrame - rewindFrame
            rollbackCount += 1
            totalResimFrames += depth
            if depth > maxRollbackDepth { maxRollbackDepth = depth }
            if snapDist > maxVisualSnapUnits { maxVisualSnapUnits = snapDist }
            events.append(RollbackEvent(
                atFrame: currentFrame,
                rollbackToFrame: rewindFrame,
                depth: depth,
                visualSnapUnits: snapDist
            ))
        }

        // Advance confirmedFrame contiguously.
        while confirmedFrame + 1 < currentFrame && inputHistory.confirmedRemoteInput(for: confirmedFrame + 1) != nil {
            confirmedFrame += 1
            if let c = inputHistory.confirmedRemoteInput(for: confirmedFrame) {
                lastConfirmedRemoteInput = c
            }
        }

        return depth
    }
}

// MARK: - 2-Peer Network Simulation & Sweep Harness

public struct FrameTimelineSample {
    public var tick: Int
    public var localFrame: Int
    public var confirmedFrame: Int
    public var rollbackDepth: Int
    public var rollbackToFrame: Int
}

public struct TwoPeerRunSummary {
    public var rttMs: Int
    public var inputDelay: Int
    public var totalFrames: Int
    public var peer0Checksum: UInt64
    public var peer1Checksum: UInt64
    public var groundTruthChecksum: UInt64
    public var peer0Rollbacks: Int
    public var peer0ResimFrames: Int
    public var peer0MaxDepth: Int
    public var peer0MaxVisualSnap: Double
    public var peer0Stalls: Int
    public var timeline: [FrameTimelineSample]
}

public func scriptedFighterInput(player: Int, frame: Int) -> FrameInput {
    if player == 0 {
        // Approach, dash-in attack, micro-spacing feint, retreat
        let cycle = frame % 64
        let move: Int8 = cycle < 18 ? 1 : (cycle < 30 ? -1 : (cycle < 46 ? 1 : 0))
        let dash = (cycle == 12 || cycle == 36)
        let attack = (cycle == 16 || cycle == 42)
        return FrameInput(move: move, attack: attack, dash: dash)
    } else {
        // Counter-spacing with rapid direction changes, dashes, and counter-attacks
        let cycle = frame % 56
        let move: Int8 = cycle < 14 ? -1 : (cycle < 22 ? 1 : (cycle < 34 ? -1 : (cycle < 44 ? 1 : 0)))
        let dash = (cycle == 14 || cycle == 32)
        let attack = (cycle == 18 || cycle == 35 || cycle == 48)
        return FrameInput(move: move, attack: attack, dash: dash)
    }
}

public func runTwoPeerMatch(
    totalFrames: Int,
    rttMs: Int,
    inputDelay: Int,
    maxRollbackFrames: Int = 8,
    recordTimeline: Bool = false
) -> TwoPeerRunSummary {
    // Convert RTT (ms) to one-way frame transit at 60 Hz (16.667 ms/frame)
    let oneWayFrames = rttMs == 0 ? 0 : Int(ceil((Double(rttMs) * 0.5) / (1000.0 / 60.0)))

    var p0 = RollbackSession(localPlayerIndex: 0, maxRollbackFrames: maxRollbackFrames, inputDelay: inputDelay)
    var p1 = RollbackSession(localPlayerIndex: 1, maxRollbackFrames: maxRollbackFrames, inputDelay: inputDelay)

    var p0ToP1: [(deliverTick: Int, frame: Int, input: FrameInput)] = []
    var p1ToP0: [(deliverTick: Int, frame: Int, input: FrameInput)] = []

    var p0RawInputs: [FrameInput] = []
    var p1RawInputs: [FrameInput] = []
    var timeline: [FrameTimelineSample] = []

    var tick = 0
    let maxTicks = totalFrames + oneWayFrames * 4 + 200
    while (p0.currentFrame < totalFrames || p1.currentFrame < totalFrames || !p0ToP1.isEmpty || !p1ToP0.isEmpty) && tick < maxTicks {
        var rbDepthThisTick = 0
        var rbToThisTick = -1

        // 1. Deliver arrived remote packets before advancing frame
        var remain10: [(deliverTick: Int, frame: Int, input: FrameInput)] = []
        for pkt in p1ToP0 {
            if pkt.deliverTick <= tick {
                let d = p0.receiveRemoteInput(frame: pkt.frame, input: pkt.input)
                if d > rbDepthThisTick {
                    rbDepthThisTick = d
                    rbToThisTick = p0.currentFrame - d
                }
            } else {
                remain10.append(pkt)
            }
        }
        p1ToP0 = remain10

        var remain01: [(deliverTick: Int, frame: Int, input: FrameInput)] = []
        for pkt in p0ToP1 {
            if pkt.deliverTick <= tick {
                _ = p1.receiveRemoteInput(frame: pkt.frame, input: pkt.input)
            } else {
                remain01.append(pkt)
            }
        }
        p0ToP1 = remain01

        // 2. Advance peers if below totalFrames
        if oneWayFrames == 0 {
            let can0 = p0.currentFrame < totalFrames && p0.canAdvanceFrame
            let can1 = p1.currentFrame < totalFrames && p1.canAdvanceFrame
            let raw0 = can0 ? scriptedFighterInput(player: 0, frame: p0.currentFrame) : nil
            let raw1 = can1 ? scriptedFighterInput(player: 1, frame: p1.currentFrame) : nil
            if let r0 = raw0 {
                _ = p1.receiveRemoteInput(frame: p0.currentFrame + inputDelay, input: r0)
            }
            if let r1 = raw1 {
                _ = p0.receiveRemoteInput(frame: p1.currentFrame + inputDelay, input: r1)
            }
            if let r0 = raw0, p0.advanceFrame(localRawInput: r0) != nil {
                p0RawInputs.append(r0)
            }
            if let r1 = raw1, p1.advanceFrame(localRawInput: r1) != nil {
                p1RawInputs.append(r1)
            }
        } else {
            if p0.currentFrame < totalFrames {
                let raw0 = scriptedFighterInput(player: 0, frame: p0.currentFrame)
                if let sent = p0.advanceFrame(localRawInput: raw0) {
                    p0RawInputs.append(raw0)
                    p0ToP1.append((tick + oneWayFrames, sent.frame, sent.input))
                }
            }
            if p1.currentFrame < totalFrames {
                let raw1 = scriptedFighterInput(player: 1, frame: p1.currentFrame)
                if let sent = p1.advanceFrame(localRawInput: raw1) {
                    p1RawInputs.append(raw1)
                    p1ToP0.append((tick + oneWayFrames, sent.frame, sent.input))
                }
            }
        }

        if recordTimeline && tick < totalFrames + oneWayFrames + 2 {
            timeline.append(FrameTimelineSample(
                tick: tick,
                localFrame: p0.currentFrame,
                confirmedFrame: p0.confirmedFrame,
                rollbackDepth: rbDepthThisTick,
                rollbackToFrame: rbToThisTick
            ))
        }
        tick += 1
    }

    // Ground-truth offline simulation using the exact delayed input schedule
    var truth = GameState.initial
    for f in 0..<totalFrames {
        let in0 = f < inputDelay ? FrameInput.neutral : p0RawInputs[f - inputDelay]
        let in1 = f < inputDelay ? FrameInput.neutral : p1RawInputs[f - inputDelay]
        truth = stepGameState(truth, p0Input: in0, p1Input: in1)
    }

    return TwoPeerRunSummary(
        rttMs: rttMs,
        inputDelay: inputDelay,
        totalFrames: totalFrames,
        peer0Checksum: p0.currentState.checksum(),
        peer1Checksum: p1.currentState.checksum(),
        groundTruthChecksum: truth.checksum(),
        peer0Rollbacks: p0.rollbackCount,
        peer0ResimFrames: p0.totalResimFrames,
        peer0MaxDepth: p0.maxRollbackDepth,
        peer0MaxVisualSnap: p0.maxVisualSnapUnits,
        peer0Stalls: p0.stallCount,
        timeline: timeline
    )
}
