import Foundation

var passed = 0
var failed = 0

func check(_ cond: Bool, _ msg: String) {
    if cond {
        passed += 1
    } else {
        failed += 1
        print("FAIL: \(msg)")
    }
}

/// Realistic 600-tick (10 s @ 60 Hz) platformer input trace with held runs, jumps, dashes, and attacks.
func makeRealisticInputs(totalTicks: Int = 600) -> [UInt16] {
    var out: [UInt16] = []
    out.reserveCapacity(totalTicks)
    for t in 0..<totalTicks {
        var m: UInt16 = InputFlags.none
        let phase = t % 150
        if phase < 55 {
            m |= InputFlags.right
        } else if phase < 75 {
            m |= InputFlags.right | InputFlags.jump
        } else if phase < 105 {
            m |= InputFlags.left
        } else if phase < 120 {
            m |= InputFlags.left | InputFlags.attack
        } else if phase < 125 {
            m |= InputFlags.right | InputFlags.dash
        } else {
            m |= InputFlags.none
        }
        out.append(m)
    }
    return out
}

func recordSample(ticks: Int = 600, kfInterval: UInt32 = 120) -> (ReplayRecording, SimState) {
    let inputs = makeRealisticInputs(totalTicks: ticks)
    var rec = ReplayRecorder(initialState: SimState(seed: 0x5EED2026), config: .standard, keyframeInterval: kfInterval)
    for m in inputs {
        rec.recordTick(input: m)
    }
    return (rec.finalize(), rec.currentState)
}

// 1. Recording 600 ticks and replaying produces bit-identical final state hash
do {
    let (recording, liveFinal) = recordSample(ticks: 600)
    let player = ReplayPlayer(recording: recording, config: .standard)
    let verdict = player.verifyIntegrity()
    check(
        verdict == .verified(finalHash: liveFinal.stateHash()) && recording.totalTicks == 600,
        "600-tick replay matches live final state hash bit-for-bit (\(String(liveFinal.stateHash(), radix: 16)))"
    )
}

// 2. RLE storage shrinks input log >5x compared to raw per-tick UInt16 array
do {
    let (recording, _) = recordSample(ticks: 600)
    print(String(format: "rle: ticks=%u runs=%d raw=%d B rle=%d B ratio=%.2fx",
                 recording.totalTicks, recording.runs.count, recording.rawInputBytes, recording.rleInputBytes, recording.compressionRatio))
    check(
        recording.compressionRatio > 5.0 && recording.rleInputBytes < recording.rawInputBytes / 5,
        "RLE compresses 600 ticks by >5x (ratio=\(String(format: "%.2fx", recording.compressionRatio)))"
    )
}

// 3. Binary encode -> decode round-trip preserves exact replay
do {
    let (recording, _) = recordSample(ticks: 600)
    let bin = recording.encodeBinary()
    let decoded = ReplayRecording.decodeBinary(bin)
    print("binary_size: \(bin.count) bytes for 600 ticks + \(recording.keyframes.count) keyframes")
    check(
        decoded == recording && bin.count < 512,
        "binary round-trip preserves exact ReplayRecording in \(bin.count) bytes"
    )
}

// 4. JSON encode -> decode round-trip preserves exact replay
do {
    let (recording, _) = recordSample(ticks: 600)
    let json = try! JSONEncoder().encode(recording)
    let decoded = try! JSONDecoder().decode(ReplayRecording.self, from: json)
    check(decoded == recording, "JSON encode/decode round-trip preserves exact ReplayRecording")
}

// 5. Seeking directly to tick 350 via nearest keyframe matches full tick-0-to-350 replay bit-for-bit
do {
    let (recording, _) = recordSample(ticks: 600, kfInterval: 120)
    // Reference: step manually from tick 0 to 350
    let inputs = makeRealisticInputs(totalTicks: 600)
    var ref = recording.initialState
    for t in 0..<350 {
        SimWorld.step(&ref, input: inputs[t], config: .standard)
    }

    var player = ReplayPlayer(recording: recording, config: .standard)
    let stepped = player.seek(to: 350)
    // Nearest keyframe is tick 240 -> should simulate exact 110 ticks instead of 350!
    check(
        player.currentState == ref && player.currentState.stateHash() == ref.stateHash() && stepped == 110,
        "seek(350) jumps from keyframe 240 in 110 ticks and matches full replay bit-for-bit (stepped=\(stepped))"
    )
}

// 6. Seeking backwards from tick 500 to tick 150 works accurately and bounded by keyframe interval
do {
    let (recording, _) = recordSample(ticks: 600, kfInterval: 120)
    let inputs = makeRealisticInputs(totalTicks: 600)
    var ref150 = recording.initialState
    for t in 0..<150 {
        SimWorld.step(&ref150, input: inputs[t], config: .standard)
    }

    var player = ReplayPlayer(recording: recording, config: .standard)
    _ = player.seek(to: 500)
    let backStepped = player.seek(to: 150) // jumps to keyframe 120 -> 30 ticks
    check(
        player.currentState == ref150 && backStepped == 30,
        "backward seek 500 -> 150 lands bit-identically in 30 simulated ticks (stepped=\(backStepped))"
    )
}

// 7. Corrupted input triggers desync mismatch on the exact next keyframe
do {
    let (recording, _) = recordSample(ticks: 600, kfInterval: 120)
    var badRuns = recording.runs
    // Corrupt the run covering tick ~160 (run index 6 is inside tick 150..205) -> first mismatch at keyframe 240!
    let targetIdx = min(badRuns.count - 1, 6)
    badRuns[targetIdx] = RLEInputRun(mask: badRuns[targetIdx].mask ^ InputFlags.jump, count: badRuns[targetIdx].count)
    let tampered = ReplayRecording(
        simVersion: recording.simVersion,
        initialState: recording.initialState,
        totalTicks: recording.totalTicks,
        keyframeInterval: recording.keyframeInterval,
        runs: badRuns,
        keyframes: recording.keyframes,
        finalStateHash: recording.finalStateHash
    )
    let verdict = ReplayPlayer(recording: tampered, config: .standard).verifyIntegrity()
    var caughtAt240 = false
    if case .desync(let tick, _, _) = verdict, tick == 240 {
        caughtAt240 = true
    }
    check(caughtAt240, "corrupted input around tick 160 flags exact desync at keyframe 240 (got \(verdict))")
}

// 8. Altered physics constant triggers desync on first keyframe (tick 120); version drift flagged cleanly
do {
    let (recording, _) = recordSample(ticks: 600, kfInterval: 120)
    let driftedPhysics = SimConfig(
        simVersion: 1,
        moveAccelMilli: 121, // 1 mm/tick^2 horizontal acceleration drift
        maxSpeedMilli: 600,
        frictionMilli: 60,
        gravityMilli: -95,
        jumpVelMilli: 1100,
        dashVelMilli: 1200,
        dashCooldownTicks: 45
    )
    let physicsVerdict = ReplayPlayer(recording: recording, config: driftedPhysics).verifyIntegrity()
    var caughtAt120 = false
    if case .desync(let tick, _, _) = physicsVerdict, tick == 120 {
        caughtAt120 = true
    }

    let bumpedVersion = SimConfig(
        simVersion: 2,
        moveAccelMilli: 120,
        maxSpeedMilli: 600,
        frictionMilli: 60,
        gravityMilli: -95,
        jumpVelMilli: 1100,
        dashVelMilli: 1200,
        dashCooldownTicks: 45
    )
    let versionVerdict = ReplayPlayer(recording: recording, config: bumpedVersion).verifyIntegrity()
    check(
        caughtAt120 && versionVerdict == .versionMismatch(recorded: 1, runtime: 2),
        "altered physics flags desync at tick 120 and bumped simVersion flags versionMismatch"
    )
}

// 9. Empty replay (0 ticks) encodes, decodes, seeks, and verifies safely
do {
    let rec = ReplayRecorder(initialState: SimState(seed: 99), config: .standard, keyframeInterval: 120)
    let empty = rec.finalize()
    let bin = empty.encodeBinary()
    let decoded = ReplayRecording.decodeBinary(bin)
    var player = ReplayPlayer(recording: empty, config: .standard)
    let stepped = player.seek(to: 50) // clamped to 0
    let verdict = player.verifyIntegrity()
    check(
        decoded == empty && stepped == 0 && player.currentState == empty.initialState && verdict == .verified(finalHash: empty.finalStateHash),
        "empty 0-tick replay round-trips, seeks, and verifies cleanly"
    )
}

// 10. Truncated/corrupt binary blob safely returns nil instead of crashing
do {
    let (recording, _) = recordSample(ticks: 120)
    let bin = recording.encodeBinary()
    let truncated = bin.prefix(12)
    let badMagic = Data([0x00, 0x00, 0x00, 0x00]) + bin.dropFirst(4)
    check(
        ReplayRecording.decodeBinary(Data(truncated)) == nil && ReplayRecording.decodeBinary(badMagic) == nil,
        "binary decoder rejects truncated data and bad magic header safely"
    )
}

// 11. Determinism across independent recordings
do {
    let (r1, _) = recordSample(ticks: 600)
    let (r2, _) = recordSample(ticks: 600)
    check(
        r1 == r2 && r1.encodeBinary() == r2.encodeBinary(),
        "independent recordings produce bit-identical ReplayRecording and binary payloads"
    )
}

// Benchmark for README
do {
    let (recording, _) = recordSample(ticks: 600, kfInterval: 120)
    var player = ReplayPlayer(recording: recording, config: .standard)
    let start = DispatchTime.now().uptimeNanoseconds
    var hashSink: UInt64 = 0
    for i in 0..<2000 {
        let target = UInt32((i * 73) % 601)
        _ = player.seek(to: target)
        hashSink ^= player.currentState.stateHash()
    }
    let elapsedUs = Double(DispatchTime.now().uptimeNanoseconds - start) / 1000.0
    print(String(format: "bench: 2000 random seeks over 600-tick replay = %.1f us (%.2f us/seek, sink=%llx)", elapsedUs, elapsedUs / 2000.0, hashSink))
}

if failed > 0 {
    print("\(passed) passed, \(failed) FAILED")
    exit(1)
}
print("\(passed)/\(passed) checks: all checks PASS")
