import Foundation

var checksPassed = 0

func check(_ cond: @autoclosure () -> Bool, _ msg: String) {
    if cond() {
        checksPassed += 1
    } else {
        fputs("FAIL: \(msg)\n", stderr)
        exit(1)
    }
}

func runDump() {
    let config = SpawnerConfig()
    var spawner = EndlessRunnerSpawner(seed: 20260401, config: config)
    let rows = spawner.generateStream(upToDistance: 1000.0)
    let botRes = simulateRunner(rows: rows, config: config, targetDistance: 1000.0, policy: .lookahead, recordTrace: true)

    // Strip window: first 240m for clear corridor visualization
    let stripMaxZ = 240.0
    var stripRows: [[String: Any]] = []
    for r in rows where r.z <= stripMaxZ {
        stripRows.append([
            "z": r.z,
            "cells": r.cells.map { $0.rawValue },
            "difficulty": r.difficulty.rawValue,
            "chunkId": r.chunkId,
        ])
    }

    var stripTrace: [[Double]] = []
    for pt in botRes.trace where pt.z <= stripMaxZ {
        stripTrace.append([pt.z, pt.lane, pt.speed])
    }

    // Speed & difficulty weight curve from 0..1000m every 25m
    var curve: [[String: Double]] = []
    var d = 0.0
    while d <= 1000.0 {
        let w = config.difficultyWeights(at: d)
        curve.append([
            "d": d,
            "speed": config.speed(at: d),
            "easy": w.easy,
            "medium": w.medium,
            "hard": w.hard,
        ])
        d += 25.0
    }

    let payload: [String: Any] = [
        "stripMaxZ": stripMaxZ,
        "stripRows": stripRows,
        "stripTrace": stripTrace,
        "curve": curve,
        "botDistance": botRes.distance,
        "botAlive": botRes.alive,
        "botCoins": botRes.coins,
        "botSwitches": botRes.laneSwitches,
        "totalRows": rows.count,
        "maxSpeed": config.maxSpeed,
        "baseSpeed": config.baseSpeed,
    ]
    if let data = try? JSONSerialization.data(withJSONObject: payload, options: []),
       let str = String(data: data, encoding: .utf8) {
        print(str)
    }
}

if CommandLine.arguments.contains("--dump") {
    runDump()
    exit(0)
}

let config = SpawnerConfig()

// 1. Generated stream never produces all-3-lanes-blocked rows
var spawner1 = EndlessRunnerSpawner(seed: 42, config: config)
let stream1 = spawner1.generateStream(upToDistance: 1000.0)
let allBlockedCount = stream1.filter { $0.barrierCount >= 3 }.count
check(stream1.count >= 120 && allBlockedCount == 0,
      "Stream must have >=120 rows and zero all-3-lanes-blocked rows (rows=\(stream1.count), blocked=\(allBlockedCount))")

// 2. Every row-to-row and chunk-to-chunk transition preserves reachability at current speed
do {
    var reachable: Set<Int> = [0, 1, 2]
    var prevZ = 0.0
    var allReachable = true
    for row in stream1 {
        let gap = row.z - prevZ
        let speed = config.speed(at: row.z)
        let maxShifts = Int(floor((gap / speed) / config.laneSwitchTime))
        var nextSet: Set<Int> = []
        for lane in 0..<3 where row.cells[lane] != .barrier {
            if reachable.contains(where: { abs($0 - lane) <= maxShifts }) {
                nextSet.insert(lane)
            }
        }
        if nextSet.isEmpty {
            allReachable = false
            break
        }
        reachable = nextSet
        prevZ = row.z
    }
    check(allReachable, "Every consecutive transition across 1000m must remain solvable at live speed")
}

// 3. Validator explicitly rejects impossible 2-lane jump at maxSpeed and accepts 1-lane shift
do {
    let impossible = TransitionValidator.isTransitionSolvable(
        exitLanes: [0],
        nextEntryRow: [.barrier, .barrier, .clear],  // requires shifting 0 -> 2 (2 shifts)
        gapMeters: config.transitionGap,             // 7.5m / 28m/s = 0.268s -> only 1 shift allowed
        speed: config.maxSpeed,
        laneSwitchTime: config.laneSwitchTime
    )
    let solvable = TransitionValidator.isTransitionSolvable(
        exitLanes: [0],
        nextEntryRow: [.barrier, .clear, .barrier],  // requires shifting 0 -> 1 (1 shift)
        gapMeters: config.transitionGap,
        speed: config.maxSpeed,
        laneSwitchTime: config.laneSwitchTime
    )
    check(!impossible && solvable,
          "Validator must reject 2-lane jump at maxSpeed (got \(impossible)) and accept 1-lane shift (got \(solvable))")
}

// 4. Difficulty weight shifts from easy-dominant at 0m to hard-dominant at 800m
do {
    let w0 = config.difficultyWeights(at: 0.0)
    let w800 = config.difficultyWeights(at: 800.0)
    check(w0.easy > 0.65 && w0.hard < 0.10 && w800.hard > 0.50 && w800.easy < 0.15,
          "Difficulty weights must shift from easy to hard with distance (w0=\(w0), w800=\(w800))")
}

// 5. Actual spawned chunk difficulties shift toward harder chunks in late distance (over 8 seeds)
do {
    var earlyHard = 0
    var earlyTotal = 0
    var lateHard = 0
    var lateTotal = 0
    for s in 1...8 {
        var sp = EndlessRunnerSpawner(seed: UInt64(1000 + s), config: config)
        let rows = sp.generateStream(upToDistance: 1000.0)
        for r in rows {
            if r.z < 200.0 {
                earlyTotal += 1
                if r.difficulty == .hard { earlyHard += 1 }
            } else if r.z > 700.0 {
                lateTotal += 1
                if r.difficulty == .hard { lateHard += 1 }
            }
        }
    }
    let earlyFrac = Double(earlyHard) / Double(max(1, earlyTotal))
    let lateFrac = Double(lateHard) / Double(max(1, lateTotal))
    check(lateFrac > earlyFrac + 0.25,
          "Hard chunk fraction must increase significantly with distance (early=\(earlyFrac), late=\(lateFrac))")
}

// 6. Speed ramps monotonically and clamps strictly at maxSpeed
do {
    let v0 = config.speed(at: 0.0)
    let v400 = config.speed(at: 400.0)
    let v800 = config.speed(at: 800.0)
    let v1500 = config.speed(at: 1500.0)
    check(abs(v0 - config.baseSpeed) < 1e-9 &&
          v400 > v0 && v400 < v800 &&
          abs(v800 - config.maxSpeed) < 1e-9 &&
          abs(v1500 - config.maxSpeed) < 1e-9,
          "Speed must ramp smoothly and clamp at maxSpeed (v0=\(v0), v400=\(v400), v800=\(v800), v1500=\(v1500))")
}

// 7. Obstacle density stays bounded across 1000m
let totalCells = stream1.count * 3
let barrierCells = stream1.reduce(0) { $0 + $1.barrierCount }
let barrierDensity = Double(barrierCells) / Double(max(1, totalCells))
check(barrierDensity >= 0.25 && barrierDensity <= 0.62,
      "Barrier cell density must stay bounded (got \(barrierDensity))")

// 8 & 9. Lookahead bot survives >= 1000m across 10 seeds and collects coins
var lookaheadDistances: [Double] = []
var lookaheadCoins: [Int] = []
var lookaheadSwitches: [Int] = []
for i in 0..<10 {
    var sp = EndlessRunnerSpawner(seed: UInt64(5000 + i * 37), config: config)
    let rows = sp.generateStream(upToDistance: 1050.0)
    let res = simulateRunner(rows: rows, config: config, targetDistance: 1000.0, policy: .lookahead)
    lookaheadDistances.append(res.distance)
    lookaheadCoins.append(res.coins)
    lookaheadSwitches.append(res.laneSwitches)
}
let minLookaheadDist = lookaheadDistances.min() ?? 0.0
let avgCoins = Double(lookaheadCoins.reduce(0, +)) / Double(lookaheadCoins.count)
let avgSwitches = Double(lookaheadSwitches.reduce(0, +)) / Double(lookaheadSwitches.count)
check(minLookaheadDist >= 1000.0,
      "Lookahead bot must survive full 1000m across all 10 seeds (min=\(minLookaheadDist))")
check(avgCoins >= 25.0,
      "Lookahead bot should collect coins along the run (avgCoins=\(avgCoins))")

// 10. Reckless zero-steering bot dies quickly across the same 10 seeds
var recklessDistances: [Double] = []
for i in 0..<10 {
    var sp = EndlessRunnerSpawner(seed: UInt64(5000 + i * 37), config: config)
    let rows = sp.generateStream(upToDistance: 1050.0)
    let res = simulateRunner(rows: rows, config: config, targetDistance: 1000.0, policy: .recklessZeroSteer)
    recklessDistances.append(res.distance)
}
let avgRecklessDist = recklessDistances.reduce(0.0, +) / Double(recklessDistances.count)
let maxRecklessDist = recklessDistances.max() ?? 0.0
check(avgRecklessDist < 120.0 && maxRecklessDist < 250.0,
      "Reckless zero-steering bot must die quickly (avg=\(avgRecklessDist)m, max=\(maxRecklessDist)m)")

// 11. Determinism across identical seeds
do {
    var spA = EndlessRunnerSpawner(seed: 987654, config: config)
    var spB = EndlessRunnerSpawner(seed: 987654, config: config)
    let rA = spA.generateStream(upToDistance: 1000.0)
    let rB = spB.generateStream(upToDistance: 1000.0)
    check(rA == rB, "Identical seeds must produce bit-identical row streams")
}

// 12. Distinct seeds produce distinct corridors
do {
    var spA = EndlessRunnerSpawner(seed: 11111, config: config)
    var spB = EndlessRunnerSpawner(seed: 22222, config: config)
    let rA = spA.generateStream(upToDistance: 400.0)
    let rB = spB.generateStream(upToDistance: 400.0)
    check(rA != rB, "Different seeds must produce distinct corridor layouts")
}

print(String(format: "10-seed 1000m test: lookahead min=%.0fm avgCoins=%.1f avgSwitches=%.1f | reckless avg=%.1fm | barrierDensity=%.3f",
             minLookaheadDist, avgCoins, avgSwitches, avgRecklessDist, barrierDensity))
print("Passed \(checksPassed) checks - all checks PASS")
