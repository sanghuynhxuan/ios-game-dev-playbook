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

private func knockbackInput(tick: Int, time: Double) -> Double {
    if time < 2.0 { return 1.0 }
    return 0.0
}

private func lossyInput(tick: Int, time: Double) -> Double {
    if time < 1.2 { return 1.0 }
    if time < 2.2 { return -0.8 }
    return 0.0
}

private func dumpJSON() {
    let dt = 1.0 / 60.0
    // Left panel scenario: 120 ms RTT + server knockback bump at t = 1.0 s (tick 60)
    let bump = ServerImpulse(atTick: 60, deltaPos: -1.4, deltaVel: -12.0)
    let leftSim = runPredictionSimulation(
        ticks: 180,
        dt: dt,
        channelConfig: .rtt120Clean,
        seed: 202601,
        serverImpulse: bump,
        inputProvider: knockbackInput
    )

    // Right panel scenario: 120 ms RTT + 15% packet loss + 15 ms jitter
    let rightSim = runPredictionSimulation(
        ticks: 210,
        dt: dt,
        channelConfig: .rtt120Lossy,
        seed: 202602,
        serverImpulse: nil,
        inputProvider: lossyInput
    )

    func fmtArr(_ vals: [Double]) -> String {
        "[" + vals.map { String(format: "%.5f", $0) }.joined(separator: ",") + "]"
    }

    var out = "{\n"
    out += "  \"bumpTime\": 1.0,\n"
    out += "  \"left\": {\n"
    out += "    \"t\": \(fmtArr(leftSim.trace.map { $0.time })),\n"
    out += "    \"predicted\": \(fmtArr(leftSim.trace.map { $0.clientPredicted })),\n"
    out += "    \"server\": \(fmtArr(leftSim.trace.map { $0.serverAuth })),\n"
    out += "    \"visual\": \(fmtArr(leftSim.trace.map { $0.reconciledVisual })),\n"
    out += "    \"maxReconError\": \(String(format: "%.5f", leftSim.maxRawReconError))\n"
    out += "  },\n"
    out += "  \"right\": {\n"
    out += "    \"t\": \(fmtArr(rightSim.trace.map { $0.time })),\n"
    out += "    \"rawReconError\": \(fmtArr(rightSim.trace.map { $0.rawReconError })),\n"
    out += "    \"visualOffset\": \(fmtArr(rightSim.trace.map { $0.visualErrorOffset })),\n"
    out += "    \"finalDrift\": \(String(format: "%.6f", abs(rightSim.finalVisualPos - rightSim.finalServerPos))),\n"
    out += "    \"c2sDropped\": \(rightSim.c2sDropped),\n"
    out += "    \"s2cDropped\": \(rightSim.s2cDropped)\n"
    out += "  }\n"
    out += "}\n"
    print(out)
}

if CommandLine.arguments.contains("--dump") {
    dumpJSON()
    exit(0)
}

print("=== Client Prediction & Reconciliation Tests ===")

let dt = 1.0 / 60.0

// 1. Zero-latency match produces zero prediction error
do {
    let sim = runPredictionSimulation(
        ticks: 180,
        dt: dt,
        channelConfig: .zeroLatency,
        seed: 1001,
        inputProvider: lossyInput
    )
    var maxGap = 0.0
    for pt in sim.trace {
        maxGap = max(maxGap, abs(pt.clientPredicted - pt.serverAuth))
    }
    check(maxGap < 1e-12 && sim.maxRawReconError < 1e-12,
          "Zero-latency match produces zero prediction and reconciliation error")
}

// 2. 120 ms RTT client predicts ahead smoothly without stutter while moving
do {
    let sim = runPredictionSimulation(
        ticks: 180,
        dt: dt,
        channelConfig: .rtt120Clean,
        seed: 1002,
        inputProvider: knockbackInput
    )
    // At t = 0.8 s (tick 48), client is moving at maxSpeed = 8.0 and should lead server by ~0.06 * 8 = 0.48 units
    let sample = sim.trace[48]
    let lead = sample.clientPredicted - sample.serverAuth
    var monotonic = true
    for i in 1..<115 {
        if sim.trace[i].clientPredicted < sim.trace[i - 1].clientPredicted - 1e-9 {
            monotonic = false
        }
    }
    print(String(format: "    120 ms RTT steady lead at t=0.8s: %.3f units (expected ~0.480)", lead))
    check(lead > 0.35 && lead < 0.65 && monotonic,
          "120 ms RTT client predicts ahead smoothly without stutter")
}

// 3. Matching physics between client and server yields near-zero reconciliation error under 120 ms RTT
do {
    let sim = runPredictionSimulation(
        ticks: 180,
        dt: dt,
        channelConfig: .rtt120Clean,
        seed: 1003,
        inputProvider: lossyInput
    )
    print(String(format: "    120 ms RTT clean max reconciliation error = %.2e", sim.maxRawReconError))
    check(sim.maxRawReconError < 1e-9 && abs(sim.finalClientPos - sim.finalServerPos) < 1e-9,
          "Matching physics yields near-zero reconciliation error under 120 ms RTT")
}

// 4. Server-side knockback impulse snaps authoritative state and replays unacked inputs accurately
do {
    let bump = ServerImpulse(atTick: 60, deltaPos: -1.4, deltaVel: -12.0)
    let sim = runPredictionSimulation(
        ticks: 180,
        dt: dt,
        channelConfig: .rtt120Clean,
        seed: 202601,
        serverImpulse: bump,
        inputProvider: knockbackInput
    )
    let finalAuthErr = abs(sim.finalClientPos - sim.finalServerPos)
    let finalVisErr = abs(sim.finalVisualPos - sim.finalServerPos)
    print(String(format: "    knockback maxRecon=%.3f, finalAuthErr=%.2e, finalVisErr=%.2e",
                 sim.maxRawReconError, finalAuthErr, finalVisErr))
    check(sim.maxRawReconError > 1.0 && finalAuthErr < 1e-6 && finalVisErr < 1e-3,
          "Server-side impulse correction replays unacked inputs and converges accurately")
}

// 5. Visual error smoothing decays monotonically without sudden teleport pop after knockback
do {
    let bump = ServerImpulse(atTick: 60, deltaPos: -1.4, deltaVel: -12.0)
    let sim = runPredictionSimulation(
        ticks: 180,
        dt: dt,
        channelConfig: .rtt120Clean,
        seed: 202601,
        serverImpulse: bump,
        inputProvider: knockbackInput
    )
    // Find tick where knockback reconciliation hits
    let hitIdx = sim.trace.firstIndex { $0.rawReconError > 1.0 } ?? 0
    var maxVisualStep = 0.0
    for i in max(1, hitIdx)..<min(sim.trace.count, hitIdx + 40) {
        let step = abs(sim.trace[i].reconciledVisual - sim.trace[i - 1].reconciledVisual)
        maxVisualStep = max(maxVisualStep, step)
    }
    var decaysMonotonically = true
    for i in (hitIdx + 1)..<min(sim.trace.count, hitIdx + 30) {
        if sim.trace[i].visualErrorOffset > sim.trace[i - 1].visualErrorOffset + 1e-9 {
            decaysMonotonically = false
        }
    }
    print(String(format: "    knockback rawSnap=%.3f vs maxSingleFrameVisualStep=%.3f",
                 sim.maxRawReconError, maxVisualStep))
    check(hitIdx > 60 && maxVisualStep < sim.maxRawReconError * 0.35 && decaysMonotonically,
          "Visual error smoothing decays monotonically without sudden teleport pop")
}

// 6. 120 ms RTT + 15% packet loss + 15 ms jitter still converges within 1e-3 once inputs stop
do {
    let sim = runPredictionSimulation(
        ticks: 210,
        dt: dt,
        channelConfig: .rtt120Lossy,
        seed: 202602,
        inputProvider: lossyInput
    )
    let finalAuthErr = abs(sim.finalClientPos - sim.finalServerPos)
    let finalVisErr = abs(sim.finalVisualPos - sim.finalServerPos)
    print(String(format: "    15%% lossy: dropped c2s=%d s2c=%d, maxRecon=%.3f, finalAuthErr=%.2e, finalVisErr=%.2e",
                 sim.c2sDropped, sim.s2cDropped, sim.maxRawReconError, finalAuthErr, finalVisErr))
    check(sim.c2sDropped > 10 && sim.s2cDropped > 10 && finalAuthErr < 1e-4 && finalVisErr < 1e-3,
          "120 ms RTT + 15% packet loss + jitter converges within 1e-3 once inputs stop")
}

// 7. Stale out-of-order server snapshot with older lastProcessedSeq is ignored
do {
    var client = PredictedClient(params: .default)
    for _ in 0..<10 {
        _ = client.sampleAndPredict(moveInput: 1.0, dt: dt)
    }
    let freshSnap = ServerSnapshot(serverTick: 10, lastProcessedSeq: 8, state: PlayerState(pos: 1.5, vel: 4.0), serverTime: 0.16)
    let r1 = client.reconcile(snapshot: freshSnap)
    let stateAfterFresh = client.predictedState
    let staleSnap = ServerSnapshot(serverTick: 5, lastProcessedSeq: 5, state: PlayerState(pos: -9.0, vel: -5.0), serverTime: 0.08)
    let r2 = client.reconcile(snapshot: staleSnap)
    let ok = (r1 != nil) && (r2 == nil) && (client.predictedState == stateAfterFresh) && (client.staleSnapshotsIgnored == 1)
    check(ok, "Stale out-of-order server snapshot with older lastProcessedSeq is ignored")
}

// 8. Input ring buffer drops acked inputs so memory stays strictly bounded over 600 ticks
do {
    let sim = runPredictionSimulation(
        ticks: 600,
        dt: dt,
        channelConfig: .rtt120Lossy,
        seed: 4444,
        inputProvider: { t, _ in (t % 120) < 60 ? 1.0 : -1.0 }
    )
    print("    600-tick lossy run max unacked ring size = \(sim.maxUnackedCount)")
    check(sim.maxUnackedCount <= 20 && (sim.trace.last?.unackedCount ?? 999) <= 15,
          "Input ring buffer drops acked inputs and keeps memory strictly bounded")
}

// 9. Ring buffer hard capacity prevents unbounded memory growth during total network blackout
do {
    var client = PredictedClient(params: .default, ringCapacity: 64)
    for _ in 0..<500 {
        _ = client.sampleAndPredict(moveInput: 1.0, dt: dt)
    }
    check(client.unackedInputs.count == 64 && client.unackedInputs.items.first?.seq == 437 && client.unackedInputs.items.last?.seq == 500,
          "Ring buffer hard cap keeps newest inputs during total network blackout")
}

// 10. Server impulse while stationary (unchanged lastProcessedSeq, newer serverTick) still reconciles
do {
    var client = PredictedClient(params: .default)
    let snap1 = ServerSnapshot(serverTick: 10, lastProcessedSeq: 0, state: PlayerState(pos: 0.0, vel: 0.0), serverTime: 0.16)
    let snap2 = ServerSnapshot(serverTick: 11, lastProcessedSeq: 0, state: PlayerState(pos: -2.0, vel: -4.0), serverTime: 0.18)
    _ = client.reconcile(snapshot: snap1)
    let err = client.reconcile(snapshot: snap2)
    check((err ?? 0) > 1.9 && abs(client.predictedState.pos - (-2.0)) < 1e-9,
          "Stationary server impulse with newer serverTick reconciles accurately")
}

// 11. Replay physics parity matches incremental stepping bit-for-bit
do {
    var incremental = PlayerState.zero
    var cmds: [InputCmd] = []
    for i in 1...40 {
        let inp = i <= 20 ? 1.0 : -0.5
        cmds.append(InputCmd(seq: UInt32(i), moveInput: inp, dt: dt))
        incremental = stepPlayerPhysics(incremental, moveInput: inp, dt: dt, params: .default)
    }
    var replayed = PlayerState.zero
    for cmd in cmds {
        replayed = stepPlayerPhysics(replayed, moveInput: cmd.moveInput, dt: cmd.dt, params: .default)
    }
    check(incremental == replayed, "Input replay produces bit-identical physics state")
}

// 12. Determinism and reconciliation throughput benchmark
do {
    let runA = runPredictionSimulation(ticks: 210, dt: dt, channelConfig: .rtt120Lossy, seed: 9999, inputProvider: lossyInput)
    let runB = runPredictionSimulation(ticks: 210, dt: dt, channelConfig: .rtt120Lossy, seed: 9999, inputProvider: lossyInput)
    let deterministic = runA.finalClientPos == runB.finalClientPos
        && runA.finalServerPos == runB.finalServerPos
        && runA.finalVisualPos == runB.finalVisualPos

    // Benchmark 20,000 reconciliations each replaying 8 unacked inputs (typical 120 ms RTT window)
    var benchClient = PredictedClient(params: .default)
    for _ in 0..<8 { _ = benchClient.sampleAndPredict(moveInput: 1.0, dt: dt) }
    var acc = 0.0
    let iters = 20_000
    let t0 = DispatchTime.now().uptimeNanoseconds
    for i in 0..<iters {
        let snap = ServerSnapshot(serverTick: i + 1, lastProcessedSeq: 0, state: PlayerState(pos: Double(i) * 1e-4, vel: 4.0), serverTime: 0.0)
        acc += benchClient.reconcile(snapshot: snap) ?? 0.0
    }
    let t1 = DispatchTime.now().uptimeNanoseconds
    let nsPerRecon = Double(t1 - t0) / Double(iters)
    print(String(format: "    reconcile throughput (8-input replay): %.1f ns/reconcile (acc=%.2f)", nsPerRecon, acc))
    check(deterministic && acc >= 0.0, "Prediction + reconciliation is deterministic across seeded runs")
}

print("Passed \(checksPassed)/\(checksPassed + checksFailed) checks")
if checksFailed > 0 {
    exit(1)
}
print("all checks PASS")
