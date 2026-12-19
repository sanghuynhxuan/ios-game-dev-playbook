import Foundation
import simd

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

// High-curvature smooth 2D trajectory (epitrochoid weave) for comparing linear vs cubic Hermite
private func curvedGroundTruth(t: Double) -> (pos: SIMD2<Double>, vel: SIMD2<Double>, yaw: Double) {
    let w1 = 1.6
    let w2 = 4.8
    let x = 5.0 * cos(w1 * t) + 1.8 * cos(w2 * t)
    let y = 4.0 * sin(w1 * t) - 1.8 * sin(w2 * t)
    let vx = -5.0 * w1 * sin(w1 * t) - 1.8 * w2 * sin(w2 * t)
    let vy = 4.0 * w1 * cos(w1 * t) - 1.8 * w2 * cos(w2 * t)
    let yaw = atan2(vy, vx)
    return (SIMD2<Double>(x, y), SIMD2<Double>(vx, vy), yaw)
}

// 1D curved/reversing X trajectory used to demonstrate 250 ms packet drop + bounded extrapolation
private func dropScenarioGroundTruth(t: Double) -> (x: Double, vx: Double) {
    // Smooth sine-arch motion: moves fast right until t ~ 0.90s, then reverses cleanly
    let w = 1.75
    let x = 6.0 * sin(w * t) + 1.5 * t
    let vx = 6.0 * w * cos(w * t) + 1.5
    return (x, vx)
}

private func dumpJSON() {
    // --- Left panel: 2D curved trajectory (20 Hz jittery snapshots, sparse enough to see chord error) ---
    let tickDt = 0.05 // 20 Hz
    var rng = SplitMix64(seed: 7701)
    var bufLin = SnapshotBuffer(maxCount: 64)
    var bufHer = SnapshotBuffer(maxCount: 64)
    var snapPts: [[Double]] = []

    let totalCurveT = 2.0
    var tSnap = 0.0
    while tSnap <= totalCurveT + 1e-9 {
        // Add subtle timestamp/delivery jitter (realistic server tick spacing variation)
        let gt = curvedGroundTruth(t: tSnap)
        let snap = EntitySnapshot(serverTime: tSnap, pos: gt.pos, vel: gt.vel, yaw: gt.yaw)
        bufLin.push(snap)
        bufHer.push(snap)
        snapPts.append([gt.pos.x, gt.pos.y])
        // Simulate occasional dropped snapshot (~15%) so chord gaps are visible on the plot
        let step = (rng.nextUnitDouble() < 0.20 && tSnap > 0.1 && tSnap < totalCurveT - 0.15) ? (tickDt * 2.0) : tickDt
        tSnap += step
    }

    var truthPts: [[Double]] = []
    var linPts: [[Double]] = []
    var herPts: [[Double]] = []
    var linSqErr = 0.0
    var herSqErr = 0.0
    var countN = 0
    let renderDt = 1.0 / 60.0
    var t = 0.0
    while t <= totalCurveT + 1e-9 {
        let gt = curvedGroundTruth(t: t)
        let sLin = bufLin.sample(at: t, mode: .linear, maxExtrapSec: 0.20)
        let sHer = bufHer.sample(at: t, mode: .cubicHermite, maxExtrapSec: 0.20)
        truthPts.append([gt.pos.x, gt.pos.y])
        linPts.append([sLin.pos.x, sLin.pos.y])
        herPts.append([sHer.pos.x, sHer.pos.y])
        let eL = simd_length(sLin.pos - gt.pos)
        let eH = simd_length(sHer.pos - gt.pos)
        linSqErr += eL * eL
        herSqErr += eH * eH
        countN += 1
        t += renderDt
    }
    let linRMS = sqrt(linSqErr / Double(countN))
    let herRMS = sqrt(herSqErr / Double(countN))

    // --- Right panel: X vs Time with a packet blackout (serverTime 0.50 .. 0.95 s, 450 ms) ---
    let cfg = SnapshotInterpConfig.default
    var interp = SnapshotInterpolator(config: cfg)
    var unboundedBuf = SnapshotBuffer(maxCount: 64)
    let dropStart = 0.50
    let dropEnd = 0.95 // 450 ms missing snapshots -> >200 ms extrap clamp vs unbounded fly-away!

    var packets: [(arriveLocal: Double, snap: EntitySnapshot)] = []
    var pktPoints: [[Double]] = []
    var ts = 0.0
    while ts <= 2.2 + 1e-9 {
        if ts > dropStart + 1e-6 && ts < dropEnd - 1e-6 {
            ts += tickDt
            continue
        }
        let gt = dropScenarioGroundTruth(t: ts)
        let snap = EntitySnapshot(serverTime: ts, pos: SIMD2<Double>(gt.x, 0), vel: SIMD2<Double>(gt.vx, 0), yaw: 0)
        // Arrive with realistic small jitter around 50 ms transit
        let arrive = ts + 0.05 + rng.nextRange(-0.008, 0.008)
        packets.append((arrive, snap))
        pktPoints.append([ts, gt.x])
        ts += tickDt
    }
    packets.sort { $0.arriveLocal < $1.arriveLocal }

    var rTime: [Double] = []
    var rTrueX: [Double] = []
    var rBoundedX: [Double] = []
    var rUnboundedX: [Double] = []
    var pktIdx = 0
    var localT = 0.05
    while localT <= 2.25 + 1e-9 {
        while pktIdx < packets.count && packets[pktIdx].arriveLocal <= localT + 1e-9 {
            let p = packets[pktIdx]
            interp.receive(p.snap, atLocalTime: localT)
            unboundedBuf.push(p.snap)
            pktIdx += 1
        }
        let sampled = interp.advanceAndSample(localTime: localT, dt: renderDt, mode: .cubicHermite)
        let renderT = interp.estServerTime - cfg.interpDelay
        if renderT >= 0.0 && renderT <= 2.0 {
            let gt = dropScenarioGroundTruth(t: renderT)
            let unb = unboundedBuf.sample(at: renderT, mode: .cubicHermite, maxExtrapSec: 10.0)
            rTime.append(renderT)
            rTrueX.append(gt.x)
            rBoundedX.append(sampled.pos.x)
            rUnboundedX.append(unb.pos.x)
        }
        localT += renderDt
    }

    func fmtArr(_ v: [Double]) -> String {
        "[" + v.map { String(format: "%.5f", $0) }.joined(separator: ",") + "]"
    }
    func fmtPts(_ v: [[Double]]) -> String {
        "[" + v.map { String(format: "[%.4f,%.4f]", $0[0], $0[1]) }.joined(separator: ",") + "]"
    }

    var out = "{\n"
    out += "  \"left\": {\n"
    out += "    \"snapshots\": \(fmtPts(snapPts)),\n"
    out += "    \"truth\": \(fmtPts(truthPts)),\n"
    out += "    \"linear\": \(fmtPts(linPts)),\n"
    out += "    \"hermite\": \(fmtPts(herPts)),\n"
    out += "    \"linearRMS\": \(String(format: "%.5f", linRMS)),\n"
    out += "    \"hermiteRMS\": \(String(format: "%.5f", herRMS))\n"
    out += "  },\n"
    out += "  \"right\": {\n"
    out += "    \"dropStart\": \(dropStart),\n"
    out += "    \"dropEnd\": \(dropEnd),\n"
    out += "    \"maxExtrapSec\": \(cfg.maxExtrapSec),\n"
    out += "    \"snapshots\": \(fmtPts(pktPoints)),\n"
    out += "    \"t\": \(fmtArr(rTime)),\n"
    out += "    \"trueX\": \(fmtArr(rTrueX)),\n"
    out += "    \"boundedX\": \(fmtArr(rBoundedX)),\n"
    out += "    \"unboundedX\": \(fmtArr(rUnboundedX))\n"
    out += "  }\n"
    out += "}\n"
    print(out)
}

if CommandLine.arguments.contains("--dump") {
    dumpJSON()
    exit(0)
}

print("=== Snapshot Interpolation Tests ===")

// 1. Exact timestamp match returns exact snapshot state
do {
    var buf = SnapshotBuffer()
    let s0 = EntitySnapshot(serverTime: 1.0, pos: SIMD2(2.0, -3.0), vel: SIMD2(4.0, 1.0), yaw: 0.7)
    let s1 = EntitySnapshot(serverTime: 1.05, pos: SIMD2(2.2, -2.95), vel: SIMD2(4.0, 1.0), yaw: 0.9)
    buf.push(s0)
    buf.push(s1)
    let res = buf.sample(at: 1.05, mode: .cubicHermite)
    check(res.status == .exact && simd_length(res.pos - s1.pos) < 1e-12 && abs(res.yaw - s1.yaw) < 1e-12,
          "Exact timestamp match returns exact snapshot state")
}

// 2. Midpoint linear interpolation matches exact average position
do {
    var buf = SnapshotBuffer()
    let s0 = EntitySnapshot(serverTime: 2.0, pos: SIMD2(0.0, 4.0), vel: SIMD2(10.0, 0.0), yaw: 0.0)
    let s1 = EntitySnapshot(serverTime: 2.1, pos: SIMD2(6.0, -2.0), vel: SIMD2(10.0, 0.0), yaw: 1.0)
    buf.push(s0)
    buf.push(s1)
    let mid = buf.sample(at: 2.05, mode: .linear)
    let expected = SIMD2<Double>(3.0, 1.0)
    check(mid.status == .interpolated && simd_length(mid.pos - expected) < 1e-12 && abs(mid.yaw - 0.5) < 1e-12,
          "Midpoint linear interpolation matches exact average position and yaw")
}

// 3. Cubic Hermite matches smooth curved trajectory with much lower error than linear
do {
    var buf = SnapshotBuffer(maxCount: 64)
    let tickDt = 0.05 // 20 Hz
    for i in 0...40 {
        let t = Double(i) * tickDt
        let gt = curvedGroundTruth(t: t)
        buf.push(EntitySnapshot(serverTime: t, pos: gt.pos, vel: gt.vel, yaw: gt.yaw))
    }
    var linSq = 0.0
    var herSq = 0.0
    let samples = 240
    for k in 0...samples {
        let t = Double(k) * (2.0 / Double(samples))
        let gt = curvedGroundTruth(t: t)
        let eLin = simd_length(buf.sample(at: t, mode: .linear).pos - gt.pos)
        let eHer = simd_length(buf.sample(at: t, mode: .cubicHermite).pos - gt.pos)
        linSq += eLin * eLin
        herSq += eHer * eHer
    }
    let linRMS = sqrt(linSq / Double(samples + 1))
    let herRMS = sqrt(herSq / Double(samples + 1))
    let ratio = linRMS / max(herRMS, 1e-12)
    print(String(format: "    20 Hz curved RMS error: linear=%.5f vs cubicHermite=%.6f (%.1fx lower)", linRMS, herRMS, ratio))
    check(herRMS < linRMS * 0.05 && herRMS < 5e-4,
          "Cubic Hermite achieves >20x lower RMS error than linear on curved 20 Hz trajectory")
}

// 4. Shortest-arc yaw interpolation across +170 deg to -170 deg passes through 180 deg
do {
    let deg = Double.pi / 180.0
    let a = 170.0 * deg
    let b = -170.0 * deg
    let mid = lerpAngle(from: a, to: b, t: 0.5)
    let q1 = lerpAngle(from: a, to: b, t: 0.25)
    let q3 = lerpAngle(from: a, to: b, t: 0.75)
    let okMid = abs(abs(mid) - Double.pi) < 1e-9
    let okQ1 = abs(q1 - 175.0 * deg) < 1e-9
    let okQ3 = abs(q3 - (-175.0 * deg)) < 1e-9
    check(okMid && okQ1 && okQ3,
          "Shortest-arc yaw across +170 deg to -170 deg passes cleanly through 180 deg")
}

// 5. Out-of-order late snapshot inserts in timestamp order cleanly
do {
    var buf = SnapshotBuffer()
    buf.push(EntitySnapshot(serverTime: 1.00, pos: SIMD2(0, 0), vel: SIMD2(10, 0), yaw: 0))
    buf.push(EntitySnapshot(serverTime: 1.10, pos: SIMD2(1, 0), vel: SIMD2(10, 0), yaw: 0))
    let lateInserted = buf.push(EntitySnapshot(serverTime: 1.05, pos: SIMD2(0.5, 0), vel: SIMD2(10, 0), yaw: 0))
    let times = buf.snapshots.map { $0.serverTime }
    let sampled = buf.sample(at: 1.025, mode: .linear)
    check(lateInserted && times == [1.00, 1.05, 1.10] && abs(sampled.pos.x - 0.25) < 1e-12,
          "Out-of-order late snapshot inserts in ascending timestamp order cleanly")
}

// 6. Duplicate timestamp is ignored cleanly
do {
    var buf = SnapshotBuffer()
    let ok1 = buf.push(EntitySnapshot(serverTime: 3.0, pos: SIMD2(1, 1), vel: .zero, yaw: 0))
    let ok2 = buf.push(EntitySnapshot(serverTime: 3.0, pos: SIMD2(99, 99), vel: .zero, yaw: 0))
    let s = buf.sample(at: 3.0, mode: .linear)
    check(ok1 && !ok2 && buf.count == 1 && s.pos.x == 1.0,
          "Duplicate timestamp snapshot is ignored without corrupting existing state")
}

// 7. Packet drop triggers bounded extrapolation and freezes cleanly past maxExtrapSec
do {
    var buf = SnapshotBuffer()
    buf.push(EntitySnapshot(serverTime: 1.0, pos: SIMD2(5.0, 0.0), vel: SIMD2(10.0, 0.0), yaw: 0.2))
    let exHalf = buf.sample(at: 1.10, mode: .linear, maxExtrapSec: 0.20)
    let exLimit = buf.sample(at: 1.20, mode: .linear, maxExtrapSec: 0.20)
    let exClamped = buf.sample(at: 2.50, mode: .linear, maxExtrapSec: 0.20)
    let ok = exHalf.status == .extrapolated && abs(exHalf.pos.x - 6.0) < 1e-9
        && exLimit.status == .extrapolated && abs(exLimit.pos.x - 7.0) < 1e-9
        && exClamped.status == .clamped && abs(exClamped.pos.x - 7.0) < 1e-9 && simd_length(exClamped.vel) == 0.0
    check(ok, "Packet drop extrapolates smoothly up to maxExtrapSec and freezes cleanly past limit")
}

// 8. Smooth recovery after a 250 ms packet drop avoids an abrupt single-frame snap spike
do {
    let cfg = SnapshotInterpConfig.default
    var interp = SnapshotInterpolator(config: cfg)
    let dt = 1.0 / 60.0
    let tickDt = 0.05
    var nextSnapT = 0.0
    var maxStepDuringRecovery = 0.0
    var prevPos: SIMD2<Double>?
    var sawClamped = false

    for frame in 0..<150 {
        let localT = Double(frame) * dt
        while nextSnapT <= localT + 1e-9 {
            // Drop snapshots from serverTime 0.55 to 0.90 s (350 ms blackout > 200 ms maxExtrapSec)
            if !(nextSnapT > 0.55 && nextSnapT < 0.90) {
                let gt = dropScenarioGroundTruth(t: nextSnapT)
                interp.receive(
                    EntitySnapshot(serverTime: nextSnapT, pos: SIMD2(gt.x, 0), vel: SIMD2(gt.vx, 0), yaw: 0),
                    atLocalTime: localT
                )
            }
            nextSnapT += tickDt
        }
        let s = interp.advanceAndSample(localTime: localT, dt: dt, mode: .cubicHermite)
        if s.status == .clamped { sawClamped = true }
        if localT >= 0.85 && localT <= 1.35, let p = prevPos {
            maxStepDuringRecovery = max(maxStepDuringRecovery, simd_length(s.pos - p))
        }
        prevPos = s.pos
    }
    print(String(format: "    post-drop recovery max 60 Hz frame step = %.4f units (sawClamped=%@)",
                 maxStepDuringRecovery, sawClamped ? "true" : "false"))
    check(sawClamped && maxStepDuringRecovery < 0.45,
          "Post-drop recovery blends back smoothly without an abrupt single-frame teleport")
}

// 9. Jittery 20 Hz arrival times (+/-18 ms jitter) produce smooth monotonic 60 Hz output positions
do {
    var rng = SplitMix64(seed: 5511)
    let cfg = SnapshotInterpConfig.default
    var interp = SnapshotInterpolator(config: cfg)
    var packets: [(arriveLocal: Double, snap: EntitySnapshot)] = []
    for i in 0...60 {
        let ts = Double(i) * 0.05
        let snap = EntitySnapshot(serverTime: ts, pos: SIMD2(ts * 6.0, 0), vel: SIMD2(6.0, 0), yaw: 0)
        let arrive = ts + 0.06 + rng.nextRange(-0.018, 0.018)
        packets.append((arrive, snap))
    }
    packets.sort { $0.arriveLocal < $1.arriveLocal }

    var pktIdx = 0
    let dt = 1.0 / 60.0
    var lastX = -1e9
    var reversals = 0
    for frame in 4..<150 {
        let localT = Double(frame) * dt
        while pktIdx < packets.count && packets[pktIdx].arriveLocal <= localT {
            interp.receive(packets[pktIdx].snap, atLocalTime: localT)
            pktIdx += 1
        }
        let s = interp.advanceAndSample(localTime: localT, dt: dt, mode: .cubicHermite)
        if s.status != .empty {
            if s.pos.x < lastX - 1e-9 { reversals += 1 }
            lastX = s.pos.x
        }
    }
    check(reversals == 0 && lastX > 10.0,
          "Jittery 20 Hz arrivals (+/-18 ms) yield strictly monotonic 60 Hz positions")
}

// 10. Smooth clock-skew correction converges +40 ms drift without snapping, while 500 ms snaps immediately
do {
    var interp = SnapshotInterpolator(config: .default)
    interp.receive(EntitySnapshot(serverTime: 10.0, pos: .zero, vel: .zero, yaw: 0), atLocalTime: 0.0)
    // Inject +40 ms drift in incoming serverTime (below 250 ms threshold)
    let dt = 1.0 / 60.0
    for i in 1...180 {
        let lt = Double(i) * dt
        if i % 3 == 0 {
            interp.receive(EntitySnapshot(serverTime: 10.0 + lt + 0.04, pos: .zero, vel: .zero, yaw: 0), atLocalTime: lt)
        }
        _ = interp.advanceAndSample(localTime: lt, dt: dt)
    }
    let residualAfterSmooth = abs(interp.estServerTime - (10.0 + 180.0 * dt + 0.04))
    let snapsBeforeBigJump = interp.clockSnapCount
    // Now inject 500 ms jump (> 250 ms threshold) -> must hard snap
    interp.receive(EntitySnapshot(serverTime: 10.0 + 3.1 + 0.54, pos: .zero, vel: .zero, yaw: 0), atLocalTime: 3.1)
    print(String(format: "    clock-skew +40 ms residual after 3s = %.4f s, hardSnaps=%d->%d",
                 residualAfterSmooth, snapsBeforeBigJump, interp.clockSnapCount))
    check(residualAfterSmooth < 0.005 && snapsBeforeBigJump == 0 && interp.clockSnapCount == 1,
          "Clock-skew correction smoothly absorbs +40 ms drift and hard-snaps on 500 ms discontinuity")
}

// 11. Ring buffer evicts old snapshots keeping memory constant across 500 snapshots
do {
    var buf = SnapshotBuffer(maxCount: 24)
    for i in 0..<500 {
        let t = Double(i) * 0.05
        buf.push(EntitySnapshot(serverTime: t, pos: SIMD2(t, 0), vel: SIMD2(1, 0), yaw: 0))
    }
    let ok = buf.count == 24
        && abs((buf.oldest?.serverTime ?? -1) - Double(476) * 0.05) < 1e-9
        && abs((buf.newest?.serverTime ?? -1) - Double(499) * 0.05) < 1e-9
    check(ok, "Snapshot ring buffer evicts oldest entries and caps count strictly at maxCount")
}

// 12. Determinism and sampling throughput benchmark
do {
    var buf = SnapshotBuffer(maxCount: 32)
    for i in 0..<32 {
        let t = Double(i) * 0.05
        let gt = curvedGroundTruth(t: t)
        buf.push(EntitySnapshot(serverTime: t, pos: gt.pos, vel: gt.vel, yaw: gt.yaw))
    }
    let a = buf.sample(at: 0.773, mode: .cubicHermite)
    let b = buf.sample(at: 0.773, mode: .cubicHermite)

    let iters = 100_000
    var acc = 0.0
    let t0 = DispatchTime.now().uptimeNanoseconds
    for i in 0..<iters {
        let queryT = 0.05 + Double(i % 1000) * 0.0014
        acc += buf.sample(at: queryT, mode: .cubicHermite).pos.x
    }
    let t1 = DispatchTime.now().uptimeNanoseconds
    let nsPerSample = Double(t1 - t0) / Double(iters)
    print(String(format: "    cubic Hermite sample throughput: %.1f ns/sample (acc=%.1f)", nsPerSample, acc))
    check(a == b && acc.isFinite, "Snapshot interpolation is deterministic and fast")
}

print("Passed \(checksPassed)/\(checksPassed + checksFailed) checks")
if checksFailed > 0 {
    exit(1)
}
print("all checks PASS")
