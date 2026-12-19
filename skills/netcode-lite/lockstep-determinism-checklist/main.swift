import Foundation

private var checksPassed = 0
private var checksFailed = 0

private func check(_ condition: Bool, _ label: String) {
    if condition {
        checksPassed += 1
        print("  [PASS] \(label)")
    } else {
        checksFailed += 1
        print("  [FAIL] \(label)")
    }
}

private func makeInitialEntities() -> [DeterministicEntity] {
    [
        DeterministicEntity(id: 101, ownerPeer: 0, x: Fixed16(int: -5), y: Fixed16(int: 0), vx: .zero, vy: .zero, hp: 100, attackCooldown: 0),
        DeterministicEntity(id: 205, ownerPeer: 1, x: Fixed16(int: 5), y: Fixed16(int: 0), vx: .zero, vy: .zero, hp: 100, attackCooldown: 0),
        DeterministicEntity(id: 150, ownerPeer: 0, x: Fixed16(int: -2), y: Fixed16(int: 3), vx: .zero, vy: .zero, hp: 80, attackCooldown: 0),
        DeterministicEntity(id: 309, ownerPeer: 1, x: Fixed16(int: 2), y: Fixed16(int: -3), vx: .zero, vy: .zero, hp: 80, attackCooldown: 0),
    ]
}

private func makeSim(seed: UInt64 = 0xC0DE_51A7, inputDelay: UInt64 = 3, reverseInsert: Bool = false) -> LockstepSimulation {
    var sim = LockstepSimulation(matchSeed: seed, peerCount: 2, inputDelay: inputDelay)
    let list = reverseInsert ? Array(makeInitialEntities().reversed()) : makeInitialEntities()
    for e in list {
        sim.entities.upsert(e)
    }
    return sim
}

private func scriptedInput(peer: UInt8, tick: UInt64) -> (Int8, Int8, UInt8) {
    if peer == 0 {
        let mx: Int8 = (tick % 90) < 55 ? 1 : -1
        let my: Int8 = (tick % 60) < 30 ? 1 : -1
        let atk: UInt8 = (tick % 17 == 0) ? 1 : 0
        return (mx, my, atk)
    } else {
        let mx: Int8 = (tick % 80) < 50 ? -1 : 1
        let my: Int8 = (tick % 50) < 25 ? -1 : 1
        let atk: UInt8 = (tick % 19 == 0) ? 1 : 0
        return (mx, my, atk)
    }
}

print("=== Lockstep Determinism Checklist Tests ===")

// 1. Fixed16 exact rational arithmetic
do {
    let a = Fixed16(numerator: 7, denominator: 2)   // 3.5
    let b = Fixed16(numerator: -5, denominator: 4)  // -1.25
    let sum = a + b                                 // 2.25
    let diff = a - b                                // 4.75
    let prod = a * b                                // -4.375
    let quot = a / b                                // -2.8
    let ok = sum == Fixed16(numerator: 9, denominator: 4)
        && diff == Fixed16(numerator: 19, denominator: 4)
        && prod == Fixed16(numerator: -35, denominator: 8)
        && abs(quot.toDouble - (-2.8)) < 2e-5
    check(ok, "Fixed16 exact rational add/sub/mul/div")
}

// 2. Fixed16 overflow and divide-by-zero safety
do {
    let huge = Fixed16(int: 100_000)
    let bigProd = huge * huge // 1e10 fits in Q16.16 via 128-bit intermediate!
    let expectedBig = Fixed16(int: 10_000_000_000)
    let maxPos = Fixed16(raw: Int64.max)
    let satAdd = maxPos + Fixed16.one
    let satMul = maxPos * Fixed16(int: 2)
    let divZero = Fixed16(int: 5) / Fixed16.zero
    let negDivZero = Fixed16(int: -5) / Fixed16.zero
    let ok = bigProd == expectedBig
        && satAdd.raw == Int64.max
        && satMul.raw == Int64.max
        && divZero.raw == Int64.max
        && negDivZero.raw == Int64.min
    check(ok, "Fixed16 128-bit intermediate and saturating overflow/div-by-zero safety")
}

// 3. Fixed16 sqrt accuracy within 1e-4
do {
    let testValues: [(Fixed16, Double)] = [
        (Fixed16.zero, 0.0),
        (Fixed16(numerator: 1, denominator: 4), 0.5),
        (Fixed16.half, sqrt(0.5)),
        (Fixed16(int: 2), sqrt(2.0)),
        (Fixed16(int: 10), sqrt(10.0)),
        (Fixed16(numerator: 123456, denominator: 1000), sqrt(123.456)),
        (Fixed16(int: 10000), 100.0),
    ]
    var maxErr = 0.0
    for (fx, exact) in testValues {
        let got = fx.sqrt().toDouble
        maxErr = max(maxErr, abs(got - exact))
    }
    print(String(format: "    measured max Fixed16.sqrt error = %.2e", maxErr))
    check(maxErr < 1e-4, "Fixed16.sqrt accurate within 1e-4 across 0..10000")
}

// 4. Unordered entity insertion yields strictly sorted EntityID order and identical checksum
do {
    let simForward = makeSim(reverseInsert: false)
    let simReverse = makeSim(reverseInsert: true)
    let idsForward = simForward.entities.entities.map { $0.id }
    let idsReverse = simReverse.entities.entities.map { $0.id }
    let strictlySorted = idsForward == [101, 150, 205, 309]
    let ok = strictlySorted && idsForward == idsReverse && simForward.computeChecksum() == simReverse.computeChecksum()
    check(ok, "Unordered entity insertion yields strictly sorted order and identical checksum")
}

// 5. Tick-seeded RNG determinism and tick independence
do {
    var r1 = SplitMix64(seed: SplitMix64.tickSeed(matchSeed: 42, tick: 77))
    var r2 = SplitMix64(seed: SplitMix64.tickSeed(matchSeed: 42, tick: 77))
    var r3 = SplitMix64(seed: SplitMix64.tickSeed(matchSeed: 42, tick: 78))
    let seq1 = (0..<5).map { _ in r1.nextUInt64() }
    let seq2 = (0..<5).map { _ in r2.nextUInt64() }
    let seq3 = (0..<5).map { _ in r3.nextUInt64() }
    check(seq1 == seq2 && seq1 != seq3, "Tick-seeded RNG is reproducible per tick and distinct across ticks")
}

// 6. Two independent peer simulations with identical delayed input streams match across 300 ticks
var refChecksums: [UInt64] = []
do {
    var peerA = makeSim(inputDelay: 3, reverseInsert: false)
    var peerB = makeSim(inputDelay: 3, reverseInsert: true)

    for t in 0..<UInt64(300) {
        let (ax, ay, aa) = scriptedInput(peer: 0, tick: t)
        let (bx, by, ba) = scriptedInput(peer: 1, tick: t)
        let pktA = peerA.inputBuffer.submitLocalInput(peerID: 0, currentTick: t, moveX: ax, moveY: ay, actionFlags: aa)
        let pktB = peerB.inputBuffer.submitLocalInput(peerID: 1, currentTick: t, moveX: bx, moveY: by, actionFlags: ba)
        peerA.inputBuffer.receiveCommand(pktB)
        peerB.inputBuffer.receiveCommand(pktA)
        _ = peerA.tryStep()
        _ = peerB.tryStep()
    }
    refChecksums = peerA.checksumHistory
    let diverge = DesyncDetector.firstDivergenceTick(peerA: peerA.checksumHistory, peerB: peerB.checksumHistory)
    print(String(format: "    300-tick final checksum = 0x%016llx", peerA.checksumHistory.last ?? 0))
    check(peerA.checksumHistory.count == 300 && peerB.checksumHistory.count == 300 && diverge == nil,
          "Two peers produce bit-identical checksums across 300 ticks")
}

// 7. Injecting a 1-LSB perturbation on tick 140 triggers exact desync detection on tick 140
do {
    var peerA = makeSim(inputDelay: 3)
    var peerB = makeSim(inputDelay: 3)
    for t in 0..<UInt64(300) {
        if t == 140 {
            _ = peerB.entities.mutateEntity(id: 101) { $0.x.raw += 1 } // 1 LSB = 1/65536 unit!
        }
        let (ax, ay, aa) = scriptedInput(peer: 0, tick: t)
        let (bx, by, ba) = scriptedInput(peer: 1, tick: t)
        let pktA = peerA.inputBuffer.submitLocalInput(peerID: 0, currentTick: t, moveX: ax, moveY: ay, actionFlags: aa)
        let pktB = peerB.inputBuffer.submitLocalInput(peerID: 1, currentTick: t, moveX: bx, moveY: by, actionFlags: ba)
        peerA.inputBuffer.receiveCommand(pktB)
        peerB.inputBuffer.receiveCommand(pktA)
        _ = peerA.tryStep()
        _ = peerB.tryStep()
    }
    let diverge = DesyncDetector.firstDivergenceTick(peerA: peerA.checksumHistory, peerB: peerB.checksumHistory)
    let matchedBefore = peerA.checksumHistory[0..<140] == peerB.checksumHistory[0..<140]
    check(matchedBefore && diverge == 140, "1-LSB perturbation on tick 140 triggers exact desync detection at tick 140")
}

// 8. Input buffer stalls tick cleanly when remote peer's command has not arrived yet
do {
    var peerA = makeSim(inputDelay: 3)
    // Ticks 0, 1, 2 execute using pre-seeded neutral commands.
    for t in 0..<UInt64(3) {
        let (ax, ay, aa) = scriptedInput(peer: 0, tick: t)
        _ = peerA.inputBuffer.submitLocalInput(peerID: 0, currentTick: t, moveX: ax, moveY: ay, actionFlags: aa)
        _ = peerA.tryStep()
    }
    // Tick 3 now needs peer 1's command for tick 3 (submitted at tick 0), which has not arrived.
    let preState = peerA.entities
    let preTick = peerA.tick
    let stall1 = peerA.tryStep()
    let stall2 = peerA.tryStep()
    let ok = (preTick == 3) && (stall1 == nil) && (stall2 == nil) && (peerA.tick == 3) && (peerA.stallCount == 2) && (peerA.entities == preState)
    check(ok, "Input buffer stalls cleanly without advancing tick or mutating state when remote input is missing")
}

// 9. Advancing once delayed remote input arrives resumes without drift across 300 ticks
do {
    var peerA = makeSim(inputDelay: 3)
    var pendingForA: [(deliverAtFrame: Int, cmd: PeerCommand)] = []
    var frame = 0
    while peerA.tick < 300 {
        let cur = peerA.tick
        if cur < 300 && !peerA.inputBuffer.hasAllCommands(forTick: cur + 3) {
            let (ax, ay, aa) = scriptedInput(peer: 0, tick: cur)
            _ = peerA.inputBuffer.submitLocalInput(peerID: 0, currentTick: cur, moveX: ax, moveY: ay, actionFlags: aa)
            let (bx, by, ba) = scriptedInput(peer: 1, tick: cur)
            let pktB = PeerCommand(peerID: 1, targetTick: cur + 3, moveX: bx, moveY: by, actionFlags: ba)
            // Inject intermittent 4-frame network burst stalls every 50 ticks
            let delay = (cur % 50 == 10) ? 4 : 0
            pendingForA.append((frame + delay, pktB))
        }
        for i in (0..<pendingForA.count).reversed() {
            if pendingForA[i].deliverAtFrame <= frame {
                peerA.inputBuffer.receiveCommand(pendingForA[i].cmd)
                pendingForA.remove(at: i)
            }
        }
        _ = peerA.tryStep()
        frame += 1
    }
    let diverge = DesyncDetector.firstDivergenceTick(peerA: peerA.checksumHistory, peerB: refChecksums)
    print("    stalled recovery run: stallCount = \(peerA.stallCount), divergence = \(String(describing: diverge))")
    check(peerA.stallCount > 0 && peerA.checksumHistory.count == 300 && diverge == nil,
          "Resuming after network stalls produces bit-identical checksums across all 300 ticks")
}

// 10. Duplicate and out-of-order command arrival does not corrupt buffered ticks
do {
    var sim = makeSim(inputDelay: 2)
    var packets: [PeerCommand] = []
    for t in 0..<UInt64(20) {
        let (ax, ay, aa) = scriptedInput(peer: 0, tick: t)
        let (bx, by, ba) = scriptedInput(peer: 1, tick: t)
        packets.append(sim.inputBuffer.submitLocalInput(peerID: 0, currentTick: t, moveX: ax, moveY: ay, actionFlags: aa))
        packets.append(PeerCommand(peerID: 1, targetTick: t + 2, moveX: bx, moveY: by, actionFlags: ba))
    }
    // Deliver remote packets in reverse order + send duplicates with tampered payload that must be ignored
    for pkt in packets.reversed() where pkt.peerID == 1 {
        sim.inputBuffer.receiveCommand(pkt)
        let bogusDup = PeerCommand(peerID: 1, targetTick: pkt.targetTick, moveX: 0, moveY: 0, actionFlags: 99)
        sim.inputBuffer.receiveCommand(bogusDup)
    }
    for _ in 0..<20 { _ = sim.tryStep() }

    var clean = makeSim(inputDelay: 2)
    for t in 0..<UInt64(20) {
        let (ax, ay, aa) = scriptedInput(peer: 0, tick: t)
        let (bx, by, ba) = scriptedInput(peer: 1, tick: t)
        _ = clean.inputBuffer.submitLocalInput(peerID: 0, currentTick: t, moveX: ax, moveY: ay, actionFlags: aa)
        clean.inputBuffer.receiveCommand(PeerCommand(peerID: 1, targetTick: t + 2, moveX: bx, moveY: by, actionFlags: ba))
        _ = clean.tryStep()
    }
    check(sim.checksumHistory == clean.checksumHistory, "Out-of-order and duplicate remote commands are handled deterministically")
}

// 11. Input-delay pre-seeding holds neutral motion for ticks 0..<inputDelay then applies tick-0 command
do {
    var sim = makeSim(inputDelay: 3)
    let startX = sim.entities[0].x
    var stayedStillBeforeDelay = true
    for t in 0..<UInt64(4) {
        _ = sim.inputBuffer.submitLocalInput(peerID: 0, currentTick: t, moveX: 1, moveY: 0, actionFlags: 0)
        sim.inputBuffer.receiveCommand(PeerCommand(peerID: 1, targetTick: t + 3, moveX: 0, moveY: 0, actionFlags: 0))
        _ = sim.tryStep()
        if t < 3 && sim.entities[0].x != startX {
            stayedStillBeforeDelay = false
        }
    }
    check(stayedStillBeforeDelay && sim.entities[0].x > startX && sim.tick == 4,
          "Input-delay neutral pre-seeding delays tick-0 input until tick == inputDelay")
}

// 12. Determinism and throughput benchmark (10,000 ticks)
do {
    let ticks: UInt64 = 10_000
    var s1 = makeSim(inputDelay: 2)
    var s2 = makeSim(inputDelay: 2)
    let t0 = DispatchTime.now().uptimeNanoseconds
    for t in 0..<ticks {
        let (ax, ay, aa) = scriptedInput(peer: 0, tick: t)
        let (bx, by, ba) = scriptedInput(peer: 1, tick: t)
        let pA = s1.inputBuffer.submitLocalInput(peerID: 0, currentTick: t, moveX: ax, moveY: ay, actionFlags: aa)
        let pB = PeerCommand(peerID: 1, targetTick: t + 2, moveX: bx, moveY: by, actionFlags: ba)
        s1.inputBuffer.receiveCommand(pB)
        _ = s1.tryStep()

        s2.inputBuffer.receiveCommand(pA)
        s2.inputBuffer.receiveCommand(pB)
        _ = s2.tryStep()
    }
    let t1 = DispatchTime.now().uptimeNanoseconds
    let nsPerTick = Double(t1 - t0) / Double(ticks * 2)
    print(String(format: "    throughput: %.1f ns/tick (4 entities, fixed-point + FNV-1a checksum)", nsPerTick))
    check(s1.checksumHistory.last == s2.checksumHistory.last && s1.checksumHistory.count == Int(ticks),
          "10,000-tick lockstep determinism and throughput benchmark")
}

print("Passed \(checksPassed)/\(checksPassed + checksFailed) checks")
if checksFailed > 0 {
    exit(1)
}
print("all checks PASS")
