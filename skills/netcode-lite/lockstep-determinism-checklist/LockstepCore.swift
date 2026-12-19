import Foundation

// MARK: - Deterministic RNG (SplitMix64)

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

    public mutating func nextInt(in range: ClosedRange<Int32>) -> Int32 {
        let span = UInt64(Int64(range.upperBound) - Int64(range.lowerBound) + 1)
        let offset = nextUInt64() % span
        return Int32(Int64(range.lowerBound) + Int64(offset))
    }

    public static func tickSeed(matchSeed: UInt64, tick: UInt64) -> UInt64 {
        var mixer = SplitMix64(seed: matchSeed ^ (tick &* 0xD1B5_4A32_D192_ED03))
        return mixer.nextUInt64()
    }
}

// MARK: - Q16.16 Fixed-Point Arithmetic (Int64 backed, 128-bit intermediate)

public struct Fixed16: Equatable, Comparable, Hashable, CustomStringConvertible {
    public static let fractionalBits: Int = 16
    public static let oneRaw: Int64 = 1 << 16
    public static let zero = Fixed16(raw: 0)
    public static let one = Fixed16(raw: oneRaw)
    public static let half = Fixed16(raw: oneRaw >> 1)

    public var raw: Int64

    public init(raw: Int64) {
        self.raw = raw
    }

    public init(int value: Int64) {
        let maxInt = Int64.max >> Self.fractionalBits
        let minInt = Int64.min >> Self.fractionalBits
        if value > maxInt {
            self.raw = Int64.max
        } else if value < minInt {
            self.raw = Int64.min
        } else {
            self.raw = value << Self.fractionalBits
        }
    }

    public init(numerator: Int64, denominator: Int64) {
        self = Fixed16(int: numerator) / Fixed16(int: denominator)
    }

    public var toDouble: Double {
        Double(raw) / Double(Self.oneRaw)
    }

    public var description: String {
        String(format: "%.5f", toDouble)
    }

    public static func < (lhs: Fixed16, rhs: Fixed16) -> Bool {
        lhs.raw < rhs.raw
    }

    public static prefix func - (value: Fixed16) -> Fixed16 {
        if value.raw == Int64.min {
            return Fixed16(raw: Int64.max)
        }
        return Fixed16(raw: -value.raw)
    }

    public var absValue: Fixed16 {
        raw < 0 ? -self : self
    }

    public static func + (lhs: Fixed16, rhs: Fixed16) -> Fixed16 {
        let (sum, overflow) = lhs.raw.addingReportingOverflow(rhs.raw)
        if overflow {
            return Fixed16(raw: lhs.raw >= 0 ? Int64.max : Int64.min)
        }
        return Fixed16(raw: sum)
    }

    public static func - (lhs: Fixed16, rhs: Fixed16) -> Fixed16 {
        let (diff, overflow) = lhs.raw.subtractingReportingOverflow(rhs.raw)
        if overflow {
            return Fixed16(raw: lhs.raw >= 0 ? Int64.max : Int64.min)
        }
        return Fixed16(raw: diff)
    }

    private static func packSigned(magnitude: UInt64, negative: Bool) -> Fixed16 {
        if negative {
            let minMag: UInt64 = 0x8000_0000_0000_0000
            if magnitude >= minMag {
                return Fixed16(raw: Int64.min)
            }
            return Fixed16(raw: -Int64(magnitude))
        } else {
            let maxMag = UInt64(Int64.max)
            if magnitude >= maxMag {
                return Fixed16(raw: Int64.max)
            }
            return Fixed16(raw: Int64(magnitude))
        }
    }

    public static func * (lhs: Fixed16, rhs: Fixed16) -> Fixed16 {
        let negative = (lhs.raw < 0) != (rhs.raw < 0)
        let product = lhs.raw.magnitude.multipliedFullWidth(by: rhs.raw.magnitude)
        if (product.high >> Self.fractionalBits) != 0 {
            return Fixed16(raw: negative ? Int64.min : Int64.max)
        }
        let shifted = (product.high << (64 - Self.fractionalBits)) | (product.low >> Self.fractionalBits)
        return packSigned(magnitude: shifted, negative: negative)
    }

    public static func / (lhs: Fixed16, rhs: Fixed16) -> Fixed16 {
        if rhs.raw == 0 {
            if lhs.raw == 0 { return .zero }
            return Fixed16(raw: lhs.raw > 0 ? Int64.max : Int64.min)
        }
        let negative = (lhs.raw < 0) != (rhs.raw < 0)
        let num = lhs.raw.magnitude
        let den = rhs.raw.magnitude
        let high = num >> (64 - Self.fractionalBits)
        let low = num << Self.fractionalBits
        if high >= den {
            return Fixed16(raw: negative ? Int64.min : Int64.max)
        }
        let (quotient, _) = den.dividingFullWidth((high: high, low: low))
        return packSigned(magnitude: quotient, negative: negative)
    }

    /// Exact integer square root in Q16.16 (zero floating-point instructions).
    public func sqrt() -> Fixed16 {
        if raw <= 0 { return .zero }
        let v = UInt64(raw)
        let targetHigh = v >> (64 - Self.fractionalBits)
        let targetLow = v << Self.fractionalBits

        let bitLen = (64 - v.leadingZeroBitCount) + Self.fractionalBits
        var lo: UInt64 = 0
        var hi: UInt64 = 1 << ((bitLen + 1) / 2)

        while lo < hi {
            let mid = lo + ((hi - lo + 1) >> 1)
            let sq = mid.multipliedFullWidth(by: mid)
            let lessOrEqual = (sq.high < targetHigh) || (sq.high == targetHigh && sq.low <= targetLow)
            if lessOrEqual {
                lo = mid
            } else {
                hi = mid - 1
            }
        }
        return Fixed16(raw: Int64(lo))
    }

    public static func clamp(_ x: Fixed16, min lo: Fixed16, max hi: Fixed16) -> Fixed16 {
        if x < lo { return lo }
        if x > hi { return hi }
        return x
    }
}

// MARK: - 64-bit FNV-1a World-State Checksum

public struct FNV1a64 {
    public private(set) var hash: UInt64 = 14695981039346656037
    private static let prime: UInt64 = 1099511628211

    public init() {}

    public mutating func combine(byte: UInt8) {
        hash ^= UInt64(byte)
        hash &*= Self.prime
    }

    public mutating func combine(_ value: UInt64) {
        var v = value
        for _ in 0..<8 {
            combine(byte: UInt8(truncatingIfNeeded: v))
            v >>= 8
        }
    }

    public mutating func combine(_ value: Int64) {
        combine(UInt64(bitPattern: value))
    }

    public mutating func combine(_ value: UInt32) {
        var v = value
        for _ in 0..<4 {
            combine(byte: UInt8(truncatingIfNeeded: v))
            v >>= 8
        }
    }

    public mutating func combine(_ value: Int32) {
        combine(UInt32(bitPattern: value))
    }

    public mutating func combine(_ value: Fixed16) {
        combine(value.raw)
    }
}

// MARK: - Deterministic Entity Container (Strictly Sorted by Ascending EntityID)

public typealias EntityID = UInt32

public struct DeterministicEntity: Equatable {
    public var id: EntityID
    public var ownerPeer: UInt8
    public var x: Fixed16
    public var y: Fixed16
    public var vx: Fixed16
    public var vy: Fixed16
    public var hp: Int32
    public var attackCooldown: Int32
}

public struct DeterministicEntityTable: Equatable {
    private var storage: [DeterministicEntity] = []

    public init() {}

    public var count: Int { storage.count }
    public var entities: [DeterministicEntity] { storage }

    private func lowerBound(for id: EntityID) -> Int {
        var lo = 0
        var hi = storage.count
        while lo < hi {
            let mid = lo + ((hi - lo) >> 1)
            if storage[mid].id < id {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        return lo
    }

    public mutating func upsert(_ entity: DeterministicEntity) {
        let idx = lowerBound(for: entity.id)
        if idx < storage.count && storage[idx].id == entity.id {
            storage[idx] = entity
        } else {
            storage.insert(entity, at: idx)
        }
    }

    public mutating func remove(id: EntityID) -> Bool {
        let idx = lowerBound(for: id)
        if idx < storage.count && storage[idx].id == id {
            storage.remove(at: idx)
            return true
        }
        return false
    }

    public func index(of id: EntityID) -> Int? {
        let idx = lowerBound(for: id)
        return (idx < storage.count && storage[idx].id == id) ? idx : nil
    }

    public subscript(index: Int) -> DeterministicEntity {
        get { storage[index] }
        set { storage[index] = newValue }
    }

    public mutating func mutateEntity(id: EntityID, _ body: (inout DeterministicEntity) -> Void) -> Bool {
        guard let idx = index(of: id) else { return false }
        body(&storage[idx])
        return true
    }
}

// MARK: - Lockstep Input-Delay Command Buffer

public struct PeerCommand: Equatable {
    public var peerID: UInt8
    public var targetTick: UInt64
    public var moveX: Int8
    public var moveY: Int8
    public var actionFlags: UInt8

    public static func neutral(peerID: UInt8, tick: UInt64) -> PeerCommand {
        PeerCommand(peerID: peerID, targetTick: tick, moveX: 0, moveY: 0, actionFlags: 0)
    }
}

public struct LockstepInputBuffer {
    public let peerCount: Int
    public let inputDelay: UInt64
    private var slots: [UInt64: [PeerCommand?]] = [:]

    public init(peerCount: Int, inputDelay: UInt64) {
        self.peerCount = peerCount
        self.inputDelay = inputDelay
        // Pre-fill ticks 0 ..< inputDelay with neutral commands so both peers start smoothly.
        for t in 0..<inputDelay {
            var row: [PeerCommand?] = []
            row.reserveCapacity(peerCount)
            for p in 0..<peerCount {
                row.append(.neutral(peerID: UInt8(p), tick: t))
            }
            slots[t] = row
        }
    }

    @discardableResult
    public mutating func submitLocalInput(
        peerID: UInt8,
        currentTick: UInt64,
        moveX: Int8,
        moveY: Int8,
        actionFlags: UInt8
    ) -> PeerCommand {
        let cmd = PeerCommand(
            peerID: peerID,
            targetTick: currentTick + inputDelay,
            moveX: max(-1, min(1, moveX)),
            moveY: max(-1, min(1, moveY)),
            actionFlags: actionFlags
        )
        receiveCommand(cmd)
        return cmd
    }

    public mutating func receiveCommand(_ cmd: PeerCommand) {
        let p = Int(cmd.peerID)
        guard p >= 0 && p < peerCount else { return }
        var row = slots[cmd.targetTick] ?? Array(repeating: nil, count: peerCount)
        if row[p] == nil {
            row[p] = cmd
            slots[cmd.targetTick] = row
        }
    }

    public func hasAllCommands(forTick tick: UInt64) -> Bool {
        guard let row = slots[tick] else { return false }
        for item in row {
            if item == nil { return false }
        }
        return true
    }

    public mutating func consumeCommands(forTick tick: UInt64) -> [PeerCommand]? {
        guard hasAllCommands(forTick: tick), let row = slots.removeValue(forKey: tick) else {
            return nil
        }
        // Strictly ordered by peerID 0 ..< peerCount.
        return row.compactMap { $0 }
    }
}

// MARK: - Lockstep Simulation Core & Desync Detector

public struct LockstepSimulation {
    public let matchSeed: UInt64
    public let tickDt: Fixed16
    public private(set) var tick: UInt64 = 0
    public private(set) var stallCount: Int = 0
    public var entities: DeterministicEntityTable
    public var inputBuffer: LockstepInputBuffer
    public private(set) var checksumHistory: [UInt64] = []

    // Deterministic gameplay constants (Q16.16)
    private let accel = Fixed16(int: 28)
    private let damping = Fixed16(numerator: 85, denominator: 100) // 0.85 per tick-scaled drag
    private let maxSpeed = Fixed16(int: 8)
    private let arenaHalfSize = Fixed16(int: 20)
    private let attackRange = Fixed16(int: 4)
    private let invSqrt2 = Fixed16(raw: 46341) // floor(65536 / sqrt(2))

    public init(matchSeed: UInt64, peerCount: Int, inputDelay: UInt64) {
        self.matchSeed = matchSeed
        self.tickDt = Fixed16(numerator: 1, denominator: 60)
        self.entities = DeterministicEntityTable()
        self.inputBuffer = LockstepInputBuffer(peerCount: peerCount, inputDelay: inputDelay)
    }

    public func computeChecksum() -> UInt64 {
        var hasher = FNV1a64()
        hasher.combine(tick)
        hasher.combine(UInt32(entities.count))
        for e in entities.entities {
            hasher.combine(e.id)
            hasher.combine(byte: e.ownerPeer)
            hasher.combine(e.x)
            hasher.combine(e.y)
            hasher.combine(e.vx)
            hasher.combine(e.vy)
            hasher.combine(e.hp)
            hasher.combine(e.attackCooldown)
        }
        return hasher.hash
    }

    /// Attempts to advance one lockstep tick. Returns nil (clean stall) if remote input is missing.
    @discardableResult
    public mutating func tryStep() -> UInt64? {
        guard let commands = inputBuffer.consumeCommands(forTick: tick) else {
            stallCount += 1
            return nil
        }

        var rng = SplitMix64(seed: SplitMix64.tickSeed(matchSeed: matchSeed, tick: tick))

        // Phase 1: apply movement inputs and integrate in strict ascending EntityID order.
        for i in 0..<entities.count {
            var e = entities[i]
            let peerIdx = Int(e.ownerPeer)
            if peerIdx >= 0 && peerIdx < commands.count {
                let cmd = commands[peerIdx]
                var dx = Fixed16(int: Int64(cmd.moveX))
                var dy = Fixed16(int: Int64(cmd.moveY))
                if cmd.moveX != 0 && cmd.moveY != 0 {
                    dx = dx * invSqrt2
                    dy = dy * invSqrt2
                }
                e.vx = (e.vx + dx * accel * tickDt) * damping
                e.vy = (e.vy + dy * accel * tickDt) * damping

                // Clamp velocity vector magnitude using exact Fixed16.sqrt
                let speedSq = e.vx * e.vx + e.vy * e.vy
                let maxSq = maxSpeed * maxSpeed
                if speedSq > maxSq {
                    let speed = speedSq.sqrt()
                    if speed.raw > 0 {
                        let scale = maxSpeed / speed
                        e.vx = e.vx * scale
                        e.vy = e.vy * scale
                    }
                }
            }

            e.x = Fixed16.clamp(e.x + e.vx * tickDt, min: -arenaHalfSize, max: arenaHalfSize)
            e.y = Fixed16.clamp(e.y + e.vy * tickDt, min: -arenaHalfSize, max: arenaHalfSize)
            if e.attackCooldown > 0 {
                e.attackCooldown -= 1
            }
            entities[i] = e
        }

        // Phase 2: resolve deterministic attacks in strict ascending EntityID order.
        for i in 0..<entities.count {
            let attacker = entities[i]
            let peerIdx = Int(attacker.ownerPeer)
            guard peerIdx >= 0 && peerIdx < commands.count else { continue }
            let cmd = commands[peerIdx]
            if (cmd.actionFlags & 1) != 0 && attacker.attackCooldown == 0 && attacker.hp > 0 {
                entities[i].attackCooldown = 15
                for j in 0..<entities.count where i != j {
                    var target = entities[j]
                    if target.ownerPeer == attacker.ownerPeer || target.hp <= 0 { continue }
                    let dx = target.x - attacker.x
                    let dy = target.y - attacker.y
                    let dist = (dx * dx + dy * dy).sqrt()
                    if dist <= attackRange {
                        let roll = rng.nextInt(in: 8...12)
                        target.hp = max(0, target.hp - roll)
                        if dist.raw > 0 {
                            let push = Fixed16(int: 3) / dist
                            target.vx = target.vx + dx * push
                            target.vy = target.vy + dy * push
                        }
                        entities[j] = target
                    }
                }
            }
        }

        let checksum = computeChecksum()
        checksumHistory.append(checksum)
        tick += 1
        return checksum
    }
}

public enum DesyncDetector {
    public static func firstDivergenceTick(peerA: [UInt64], peerB: [UInt64]) -> UInt64? {
        let count = min(peerA.count, peerB.count)
        for i in 0..<count {
            if peerA[i] != peerB[i] {
                return UInt64(i)
            }
        }
        return nil
    }
}
