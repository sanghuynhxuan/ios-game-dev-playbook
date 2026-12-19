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
    let map = makeShowcaseCourse()
    var sim = PlatformerSimulation(map: map)
    var bot = PlatformerBot()
    let dt = 1.0 / 60.0
    var trace: [[Double]] = [[sim.player.x, sim.player.y, sim.player.grounded ? 1.0 : 0.0]]
    var jumpPoints: [[Double]] = []
    var prevJumps = 0

    for _ in 0..<1200 {
        let input = bot.decide(sim: sim)
        sim.step(input: input, dt: dt)
        trace.append([sim.player.x, sim.player.y, sim.player.grounded ? 1.0 : 0.0])
        if sim.jumpCount > prevJumps {
            jumpPoints.append([sim.player.x, sim.player.y])
            prevJumps = sim.jumpCount
        }
        if sim.status == .completed {
            break
        }
    }

    var tileStrings: [String] = []
    for ty in stride(from: map.height - 1, through: 0, by: -1) {
        var row = ""
        for tx in 0..<map.width {
            switch map.tileAt(tx, ty) {
            case .empty: row.append(".")
            case .solid: row.append("#")
            case .oneWay: row.append("=")
            case .spike: row.append("^")
            case .coin: row.append("C")
            case .goal: row.append("G")
            case .checkpoint(let cid): row.append("\(cid)")
            }
        }
        tileStrings.append(row)
    }

    let payload: [String: Any] = [
        "width": map.width,
        "height": map.height,
        "spawn": [map.spawnX, map.spawnY],
        "rows": tileStrings,
        "trace": trace,
        "jumps": jumpPoints,
        "completed": sim.status == .completed,
        "coins": sim.coinsCollectedCount,
        "checkpoint": sim.currentCheckpointId,
        "deaths": sim.deaths,
        "time": sim.totalTime,
        "jumpCount": sim.jumpCount,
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

let dt = 1.0 / 60.0

// 1. Gravity and floor landing
do {
    let map = TileMap(asciiRows: [
        "........",
        "..S.....",
        "........",
        "........",
        "########",
    ])
    var sim = PlatformerSimulation(map: map)
    let startY = sim.player.y
    for _ in 0..<60 {
        sim.step(input: PlayerInput(), dt: dt)
    }
    check(startY == 3.0 && abs(sim.player.y - 1.0) < 1e-6 && sim.player.grounded,
          "Gravity should pull airborne player down and land cleanly on floor at y=1.0 (got y=\(sim.player.y))")
}

// 2. One-way platform: jump through from below and land cleanly from above
do {
    let map2 = TileMap(asciiRows: [
        "........",
        "........",
        "........",
        "..====..",
        "..S.....",
        "########",
    ])
    var sim2 = PlatformerSimulation(map: map2)
    sim2.step(input: PlayerInput(), dt: dt)
    var peakY = sim2.player.y
    for f in 0..<60 {
        sim2.step(input: PlayerInput(moveX: 0, jumpPressed: f == 0), dt: dt)
        peakY = max(peakY, sim2.player.y)
    }
    check(peakY > 3.1 && abs(sim2.player.y - 3.0) < 1e-6 && sim2.player.grounded && sim2.player.onOneWay,
          "Player should jump up through one-way at y=3.0 and land on top (peak=\(peakY), final y=\(sim2.player.y), onOneWay=\(sim2.player.onOneWay))")

    // 3. One-way drop-through passes cleanly back down to solid floor
    sim2.step(input: PlayerInput(moveX: 0, jumpPressed: false, dropThrough: true), dt: dt)
    for _ in 0..<45 {
        sim2.step(input: PlayerInput(), dt: dt)
    }
    check(abs(sim2.player.y - 1.0) < 1e-6 && sim2.player.grounded && !sim2.player.onOneWay,
          "Drop-through input should fall through one-way platform back to solid floor (got y=\(sim2.player.y))")
}

// 4. Coyote time allows late jump after walking off ledge
do {
    let map = TileMap(asciiRows: [
        "............",
        "............",
        "..S.........",
        "####........",
        "............",
        "............",
    ])
    var sim = PlatformerSimulation(map: map)
    var framesSinceLedge = 0
    var walkedOff = false
    var jumped = false
    for _ in 0..<90 {
        if !sim.player.grounded && !walkedOff && sim.player.x > 3.8 {
            walkedOff = true
        }
        var press = false
        if walkedOff {
            framesSinceLedge += 1
            if framesSinceLedge == 3 {
                press = true
            }
        }
        let prevJumps = sim.jumpCount
        sim.step(input: PlayerInput(moveX: 1.0, jumpPressed: press), dt: dt)
        if sim.jumpCount > prevJumps { jumped = true }
    }
    check(walkedOff && jumped, "Coyote time should allow a jump 3 frames after walking off a ledge")
}

// 5 & 6 & 7. Coin collection, checkpoint persistence, hazard respawn at checkpoint, and no checkpoint regression
do {
    let map = TileMap(asciiRows: [
        "................",
        "................",
        ".S.C.1..2..^..G.",
        "################",
    ])
    var sim = PlatformerSimulation(map: map)
    // Walk right past coin (x=3.5), checkpoint 1 (x=5.5), checkpoint 2 (x=8.5)
    for _ in 0..<85 {
        sim.step(input: PlayerInput(moveX: 1.0), dt: dt)
    }
    check(sim.coinsCollectedCount == 1, "Coin should be collected exactly once (got \(sim.coinsCollectedCount))")
    check(sim.currentCheckpointId == 2, "Should advance to checkpoint 2 (got \(sim.currentCheckpointId))")

    // Walk back left over checkpoint 1 and verify checkpoint does NOT regress
    for _ in 0..<50 {
        sim.step(input: PlayerInput(moveX: -1.0), dt: dt)
    }
    check(sim.currentCheckpointId == 2 && abs(sim.respawnX - 8.5) < 1e-6,
          "Walking back over earlier checkpoint must not regress checkpoint id (got id=\(sim.currentCheckpointId), rx=\(sim.respawnX))")

    // Walk right into spike at x=11.5 -> must die and respawn at checkpoint 2 (not origin) with coin persisted
    for _ in 0..<95 {
        sim.step(input: PlayerInput(moveX: 1.0), dt: dt)
        if sim.deaths > 0 { break }
    }
    check(sim.deaths == 1 && abs(sim.player.x - 8.5) < 0.2 && abs(sim.player.x - map.spawnX) > 5.0,
          "Spike hazard must kill and respawn at last checkpoint x=8.5, not origin (deaths=\(sim.deaths), x=\(sim.player.x))")
    check(sim.coinsCollectedCount == 1 && sim.savedCoinsCount == 1,
          "Coin collected before checkpoint must persist across respawn")

    // Walk back over the already-collected coin tile: count must remain 1 (collected once)
    for _ in 0..<110 {
        sim.step(input: PlayerInput(moveX: -1.0), dt: dt)
    }
    check(sim.coinsCollectedCount == 1, "Collected coin must not be collectible a second time (got \(sim.coinsCollectedCount))")
}

// 8. Goal flag triggers level complete and freezes simulation
do {
    let map = TileMap(asciiRows: [
        "........",
        ".S...G..",
        "########",
    ])
    var sim = PlatformerSimulation(map: map)
    for _ in 0..<120 {
        sim.step(input: PlayerInput(moveX: 1.0), dt: dt)
    }
    let finishTime = sim.totalTime
    let finishX = sim.player.x
    sim.step(input: PlayerInput(moveX: 1.0), dt: dt)
    check(sim.status == .completed && sim.totalTime == finishTime && sim.player.x == finishX,
          "Goal should complete level and halt further state mutation")
}

// 9 & 10. Autonomous playtest bot finishes the multi-section showcase course cleanly and collects coins + checkpoints
var botFinishTime = 0.0
var botCoins = 0
var botJumps = 0
var botDeaths = 0
var botFinalX = 0.0
do {
    let map = makeShowcaseCourse()
    var sim = PlatformerSimulation(map: map)
    var bot = PlatformerBot()
    for _ in 0..<1200 {
        let input = bot.decide(sim: sim)
        sim.step(input: input, dt: dt)
        if sim.status == .completed { break }
    }
    botFinishTime = sim.totalTime
    botCoins = sim.coinsCollectedCount
    botJumps = sim.jumpCount
    botDeaths = sim.deaths
    botFinalX = sim.player.x
    check(sim.status == .completed,
          "Autonomous bot must finish showcase course (ended at x=\(sim.player.x), y=\(sim.player.y), deaths=\(sim.deaths))")
    check(sim.currentCheckpointId >= 1 && sim.coinsCollectedCount >= 2 && sim.deaths == 0,
          "Bot should trigger checkpoints and collect coins cleanly (cp=\(sim.currentCheckpointId), coins=\(sim.coinsCollectedCount), deaths=\(sim.deaths))")
}

// 11. Impossible 5-tile solid wall blocks progress (bot cannot reach goal)
do {
    let map = TileMap(asciiRows: [
        "......#.....",
        "......#.....",
        "......#.....",
        "......#.....",
        "......#.....",
        ".S....#...G.",
        "############",
    ])
    var sim = PlatformerSimulation(map: map)
    var bot = PlatformerBot()
    for _ in 0..<300 {
        let input = bot.decide(sim: sim)
        sim.step(input: input, dt: dt)
    }
    check(sim.status == .playing && sim.player.x < 6.0,
          "Impossible 6-tile solid wall must block bot progress (status=\(sim.status), x=\(sim.player.x))")
}

// 12. Determinism: identical run yields bit-exact final state and trajectory hash
do {
    let map = makeShowcaseCourse()
    var s1 = PlatformerSimulation(map: map)
    var b1 = PlatformerBot()
    var s2 = PlatformerSimulation(map: map)
    var b2 = PlatformerBot()
    for _ in 0..<1200 {
        s1.step(input: b1.decide(sim: s1), dt: dt)
        s2.step(input: b2.decide(sim: s2), dt: dt)
        if s1.status == .completed && s2.status == .completed { break }
    }
    check(s1.player.x == s2.player.x &&
          s1.player.y == s2.player.y &&
          s1.totalTime == s2.totalTime &&
          s1.jumpCount == s2.jumpCount &&
          s1.coinsCollectedCount == s2.coinsCollectedCount,
          "Two runs on identical course must be bit-for-bit deterministic")
}

print(String(format: "Showcase bot: time=%.2fs jumps=%d coins=%d deaths=%d finalX=%.2f",
             botFinishTime, botJumps, botCoins, botDeaths, botFinalX))
print("Passed \(checksPassed) checks - all checks PASS")
