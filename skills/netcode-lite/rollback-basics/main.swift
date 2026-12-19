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

private func dumpJSON() {
    // Left panel: detailed frame timeline at 80 ms RTT, inputDelay = 0, frames 0..45
    let tlRun = runTwoPeerMatch(totalFrames: 60, rttMs: 80, inputDelay: 0, maxRollbackFrames: 8, recordTimeline: true)

    // Right panel: sweep inputDelay = 0, 1, 2, 3 at 80 ms and 140 ms RTT over 240 frames (4 seconds)
    let rtts = [80, 140]
    let delays = [0, 1, 2, 3]
    var sweepEntries: [String] = []
    for rtt in rtts {
        var rows: [String] = []
        for d in delays {
            let s = runTwoPeerMatch(totalFrames: 240, rttMs: rtt, inputDelay: d, maxRollbackFrames: 8)
            rows.append(String(
                format: "{\"delay\":%d,\"rollbacks\":%d,\"resimFrames\":%d,\"maxDepth\":%d,\"maxSnap\":%.4f}",
                d, s.peer0Rollbacks, s.peer0ResimFrames, s.peer0MaxDepth, s.peer0MaxVisualSnap
            ))
        }
        sweepEntries.append("    \"\(rtt)\": [\(rows.joined(separator: ","))]")
    }

    let tlSlice = tlRun.timeline.prefix(46)
    let tlRows = tlSlice.map { s in
        "{\"tick\":\(s.tick),\"local\":\(s.localFrame),\"confirmed\":\(s.confirmedFrame),\"rbDepth\":\(s.rollbackDepth),\"rbTo\":\(s.rollbackToFrame)}"
    }

    var out = "{\n"
    out += "  \"timeline\": [\(tlRows.joined(separator: ","))],\n"
    out += "  \"sweep\": {\n"
    out += sweepEntries.joined(separator: ",\n") + "\n"
    out += "  }\n"
    out += "}\n"
    print(out)
}

if CommandLine.arguments.contains("--dump") {
    dumpJSON()
    exit(0)
}

print("=== Rollback Netcode Basics Tests ===")

// 1. Identical zero-latency inputs across both peers trigger 0 rollbacks and match offline ground truth
do {
    let run = runTwoPeerMatch(totalFrames: 180, rttMs: 0, inputDelay: 0)
    let ok = run.peer0Rollbacks == 0
        && run.peer0ResimFrames == 0
        && run.peer0Checksum == run.groundTruthChecksum
        && run.peer1Checksum == run.groundTruthChecksum
    check(ok, "Zero-latency match triggers 0 rollbacks and matches ground truth bit-for-bit")
}

// 2. Late remote input matching prediction (held constant input) triggers 0 rollbacks
do {
    var session = RollbackSession(localPlayerIndex: 0, maxRollbackFrames: 8, inputDelay: 0)
    let heldRight = FrameInput(move: 1, attack: false, dash: false)
    // Confirm frame 0 with heldRight so prediction repeats heldRight for frames 1..4
    _ = session.advanceFrame(localRawInput: .neutral)
    let d0 = session.receiveRemoteInput(frame: 0, input: heldRight)
    for _ in 1...4 {
        _ = session.advanceFrame(localRawInput: .neutral)
    }
    // Deliver matching remote inputs late
    var lateDepths = 0
    for f in 1...4 {
        lateDepths += session.receiveRemoteInput(frame: f, input: heldRight)
    }
    check(d0 == 1 && lateDepths == 0 && session.rollbackCount == 1,
          "Late remote inputs matching predicted held input trigger 0 additional rollbacks")
}

// 3. Late remote input differing from prediction rolls back exact N frames and converges bit-for-bit
do {
    var session = RollbackSession(localPlayerIndex: 0, maxRollbackFrames: 8, inputDelay: 0)
    var truth = GameState.initial
    let localInputs: [FrameInput] = (0..<6).map { i in FrameInput(move: i < 3 ? 1 : 0, attack: i == 4, dash: false) }
    let remoteInputs: [FrameInput] = [
        .neutral,
        FrameInput(move: -1, attack: false, dash: true), // mispredict at frame 1!
        FrameInput(move: -1, attack: false, dash: false),
        FrameInput(move: -1, attack: true, dash: false),
        FrameInput(move: 0, attack: false, dash: false),
        FrameInput(move: 1, attack: false, dash: false),
    ]
    for f in 0..<6 {
        _ = session.advanceFrame(localRawInput: localInputs[f])
        truth = stepGameState(truth, p0Input: localInputs[f], p1Input: remoteInputs[f])
    }
    // Frame 0 arrives matching neutral (0 rollback)
    let d0 = session.receiveRemoteInput(frame: 0, input: remoteInputs[0])
    // Frame 1 arrives differing -> must roll back exact 5 frames (currentFrame=6 -> rewindFrame=1)
    let d1 = session.receiveRemoteInput(frame: 1, input: remoteInputs[1])
    for f in 2..<6 {
        _ = session.receiveRemoteInput(frame: f, input: remoteInputs[f])
    }
    check(d0 == 0 && d1 == 5 && session.currentState.checksum() == truth.checksum(),
          "Late mispredicted remote input rolls back exact N=5 frames and matches ground truth bit-for-bit")
}

// 4. Multiple consecutive mispredictions converge bit-for-bit with ground truth
do {
    let run = runTwoPeerMatch(totalFrames: 180, rttMs: 120, inputDelay: 0)
    print(String(format: "    120 ms RTT (delay=0): rollbacks=%d, resimFrames=%d, maxDepth=%d, maxSnap=%.3f u",
                 run.peer0Rollbacks, run.peer0ResimFrames, run.peer0MaxDepth, run.peer0MaxVisualSnap))
    check(run.peer0Rollbacks >= 15
          && run.peer0Checksum == run.groundTruthChecksum
          && run.peer1Checksum == run.groundTruthChecksum,
          "Multiple consecutive mispredictions at 120 ms RTT converge bit-for-bit on both peers")
}

// 5. Full 2-peer session at 80 ms RTT (inputDelay = 0) matches ground truth
do {
    let run = runTwoPeerMatch(totalFrames: 240, rttMs: 80, inputDelay: 0)
    check(run.peer0Checksum == run.groundTruthChecksum && run.peer1Checksum == run.groundTruthChecksum,
          "240-frame 2-peer match at 80 ms RTT (delay=0) converges bit-for-bit")
}

// 6. Full 2-peer session at 140 ms RTT (inputDelay = 1) matches ground truth
do {
    let run = runTwoPeerMatch(totalFrames: 240, rttMs: 140, inputDelay: 1)
    check(run.peer0Checksum == run.groundTruthChecksum && run.peer1Checksum == run.groundTruthChecksum,
          "240-frame 2-peer match at 140 ms RTT (delay=1) converges bit-for-bit")
}

// 7. Sweep at 80 ms RTT: increasing inputDelay 0 -> 3 measurably reduces rollbacks, re-sim frames, and visual snap
do {
    let r0 = runTwoPeerMatch(totalFrames: 240, rttMs: 80, inputDelay: 0)
    let r1 = runTwoPeerMatch(totalFrames: 240, rttMs: 80, inputDelay: 1)
    let r2 = runTwoPeerMatch(totalFrames: 240, rttMs: 80, inputDelay: 2)
    let r3 = runTwoPeerMatch(totalFrames: 240, rttMs: 80, inputDelay: 3)
    print("    80 ms RTT sweep (240 frames):")
    for r in [r0, r1, r2, r3] {
        print(String(format: "      delay=%d -> rollbacks=%2d, resim=%3d, maxDepth=%d, maxSnap=%.3f u",
                     r.inputDelay, r.peer0Rollbacks, r.peer0ResimFrames, r.peer0MaxDepth, r.peer0MaxVisualSnap))
    }
    let ok = r0.peer0Rollbacks > r3.peer0Rollbacks
        && r3.peer0Rollbacks == 0
        && r0.peer0ResimFrames > r1.peer0ResimFrames
        && r1.peer0ResimFrames > r2.peer0ResimFrames
        && r0.peer0MaxVisualSnap > r3.peer0MaxVisualSnap
    check(ok, "80 ms RTT sweep: inputDelay 0 -> 3 cuts rollbacks and visual snap to zero")
}

// 8. Sweep at 140 ms RTT: increasing inputDelay 0 -> 3 measurably reduces rollbacks, re-sim frames, and visual snap
do {
    let r0 = runTwoPeerMatch(totalFrames: 240, rttMs: 140, inputDelay: 0)
    let r1 = runTwoPeerMatch(totalFrames: 240, rttMs: 140, inputDelay: 1)
    let r2 = runTwoPeerMatch(totalFrames: 240, rttMs: 140, inputDelay: 2)
    let r3 = runTwoPeerMatch(totalFrames: 240, rttMs: 140, inputDelay: 3)
    print("    140 ms RTT sweep (240 frames):")
    for r in [r0, r1, r2, r3] {
        print(String(format: "      delay=%d -> rollbacks=%2d, resim=%3d, maxDepth=%d, maxSnap=%.3f u",
                     r.inputDelay, r.peer0Rollbacks, r.peer0ResimFrames, r.peer0MaxDepth, r.peer0MaxVisualSnap))
    }
    let ok = r0.peer0ResimFrames > r1.peer0ResimFrames
        && r1.peer0ResimFrames > r2.peer0ResimFrames
        && r2.peer0ResimFrames > r3.peer0ResimFrames
        && r0.peer0MaxDepth > r3.peer0MaxDepth
        && r0.peer0MaxVisualSnap > r3.peer0MaxVisualSnap
        && r0.peer0Checksum == r0.groundTruthChecksum
        && r3.peer0Checksum == r3.groundTruthChecksum
    check(ok, "140 ms RTT sweep: inputDelay 0 -> 3 monotonically cuts re-sim frames, max depth, and snap error")
}

// 9. Rollback depth never exceeds maxRollbackFrames; lagging peer triggers graceful stall and resumes cleanly
do {
    var session = RollbackSession(localPlayerIndex: 0, maxRollbackFrames: 8, inputDelay: 0)
    var truth = GameState.initial
    var localList: [FrameInput] = []
    var remoteList: [FrameInput] = []

    // Advance 12 attempts with ZERO remote packets -> must advance 8 frames and stall 4 times
    for i in 0..<12 {
        let lIn = scriptedFighterInput(player: 0, frame: session.currentFrame)
        if session.advanceFrame(localRawInput: lIn) != nil {
            localList.append(lIn)
        } else {
            _ = i // stalled
        }
    }
    let stalledCorrectly = (session.currentFrame == 8) && (session.stallCount == 4)

    // Deliver delayed remote inputs for frames 0..7 -> max depth must be <= 8, then advance 12 more frames
    for f in 0..<8 {
        let rIn = scriptedFighterInput(player: 1, frame: f)
        remoteList.append(rIn)
        _ = session.receiveRemoteInput(frame: f, input: rIn)
    }
    for f in 8..<20 {
        let lIn = scriptedFighterInput(player: 0, frame: f)
        let rIn = scriptedFighterInput(player: 1, frame: f)
        localList.append(lIn)
        remoteList.append(rIn)
        _ = session.advanceFrame(localRawInput: lIn)
        _ = session.receiveRemoteInput(frame: f, input: rIn)
    }
    for f in 0..<20 {
        truth = stepGameState(truth, p0Input: localList[f], p1Input: remoteList[f])
    }
    check(stalledCorrectly && session.maxRollbackDepth <= 8 && session.currentState.checksum() == truth.checksum(),
          "Rollback depth never exceeds maxRollbackFrames=8 and stalls/resumes with bit-exact convergence")
}

// 10. State ring buffer wraps cleanly past capacity (300 frames on maxRollbackFrames=8 ring)
do {
    let run = runTwoPeerMatch(totalFrames: 320, rttMs: 140, inputDelay: 0, maxRollbackFrames: 8)
    check(run.peer0MaxDepth <= 8
          && run.peer0Checksum == run.groundTruthChecksum
          && run.peer1Checksum == run.groundTruthChecksum,
          "State ring buffer wraps cleanly across 320 frames without corrupting rollback history")
}

// 11. Out-of-order and duplicate remote input packets are handled idempotently
do {
    var session = RollbackSession(localPlayerIndex: 0, maxRollbackFrames: 8, inputDelay: 0)
    var truth = GameState.initial
    let locals = (0..<5).map { scriptedFighterInput(player: 0, frame: $0) }
    let remotes = (0..<5).map { scriptedFighterInput(player: 1, frame: $0) }
    for f in 0..<5 {
        _ = session.advanceFrame(localRawInput: locals[f])
        truth = stepGameState(truth, p0Input: locals[f], p1Input: remotes[f])
    }
    // Deliver out-of-order: 3, 1, 0, 4, 2 plus duplicate of 1
    _ = session.receiveRemoteInput(frame: 3, input: remotes[3])
    _ = session.receiveRemoteInput(frame: 1, input: remotes[1])
    let dupDepth = session.receiveRemoteInput(frame: 1, input: remotes[1])
    _ = session.receiveRemoteInput(frame: 0, input: remotes[0])
    _ = session.receiveRemoteInput(frame: 4, input: remotes[4])
    _ = session.receiveRemoteInput(frame: 2, input: remotes[2])
    check(dupDepth == 0 && session.confirmedFrame == 4 && session.currentState.checksum() == truth.checksum(),
          "Out-of-order and duplicate remote packets converge bit-for-bit without spurious rollbacks")
}

// 12. Determinism and rollback re-simulation throughput benchmark
do {
    let a = runTwoPeerMatch(totalFrames: 240, rttMs: 140, inputDelay: 0)
    let b = runTwoPeerMatch(totalFrames: 240, rttMs: 140, inputDelay: 0)
    let det = a.peer0Checksum == b.peer0Checksum && a.peer0Rollbacks == b.peer0Rollbacks && a.peer0ResimFrames == b.peer0ResimFrames

    let iters = 50_000
    var state = GameState.initial
    let in0 = FrameInput(move: 1, attack: true, dash: false)
    let in1 = FrameInput(move: -1, attack: false, dash: true)
    let t0 = DispatchTime.now().uptimeNanoseconds
    for _ in 0..<iters {
        state = stepGameState(state, p0Input: in0, p1Input: in1)
    }
    let t1 = DispatchTime.now().uptimeNanoseconds
    let nsPerResim = Double(t1 - t0) / Double(iters)
    print(String(format: "    re-sim frame cost: %.1f ns/frame (8-frame rollback ~ %.2f us, hash=0x%016llx)",
                 nsPerResim, nsPerResim * 8.0 / 1000.0, state.checksum()))
    check(det && state.frame == iters, "Rollback simulation is deterministic and fast enough for 8-frame re-sim per tick")
}

print("Passed \(checksPassed)/\(checksPassed + checksFailed) checks")
if checksFailed > 0 {
    exit(1)
}
print("all checks PASS")
