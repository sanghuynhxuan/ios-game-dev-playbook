import Foundation

var failures = 0
var checks = 0
func check(_ ok: Bool, _ name: String) {
    checks += 1
    if ok { print("ok   \(name)") } else { print("FAIL \(name)"); failures += 1 }
}

let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("savetest-\(getpid())")
try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: dir) }

func makeStore(_ name: String) -> SaveStore {
    SaveStore(url: dir.appendingPathComponent(name), migrator: exampleMigrator, fresh: exampleFresh)
}
func intAt(_ d: SaveDict, _ a: String, _ b: String) -> Int? { (d[a] as? SaveDict)?[b] as? Int }

check(exampleMigrator.isComplete, "migration chain has a step for every version")

// 1. v1 file on disk migrates to v3 on load
do {
    let s = makeStore("v1.sav")
    let v1: SaveDict = ["name": "Ada", "gold": 120, "level": 7]
    let body = try JSONSerialization.data(withJSONObject: v1, options: [.sortedKeys])
    var blob = Data("SAVE1 1 \(String(fnv1a64(body), radix: 16))\n".utf8); blob.append(body)
    try blob.write(to: s.url)
    let r = s.load()
    check(r.source == .primary && r.version == 1, "v1 file loads from primary, reports file version 1")
    check(intAt(r.data, "wallet", "gold") == 120, "v1 gold moved to wallet.gold")
    check(intAt(r.data, "progress", "level") == 7 && intAt(r.data, "progress", "xp") == 0, "v1 level became progress.level, xp=0")
    check(r.data["gold"] == nil && r.data["level"] == nil, "old keys removed")
    check((r.data["settings"] as? SaveDict)?["music"] as? Bool == true, "v2 default settings added")
}

// 2. round trip, no temp file left
let s = makeStore("main.sav")
var game = exampleFresh()
game["name"] = "Bo"; game["wallet"] = ["gold": 55]
try s.save(game)
check(!FileManager.default.fileExists(atPath: s.tmpURL.path), "no .tmp left after save (rename consumed it)")
let r2 = s.load()
check(r2.source == .primary && intAt(r2.data, "wallet", "gold") == 55, "round trip returns saved data")

// 3. second save keeps first as backup
game["wallet"] = ["gold": 99]
try s.save(game)
let bak = s.readFile(s.backupURL)
check(bak != nil && intAt(bak!.0, "wallet", "gold") == 55, "backup holds the previous save (gold 55)")

// 4. truncated primary falls back to backup
do {
    let blob = try Data(contentsOf: s.url)
    try blob.prefix(blob.count / 2).write(to: s.url)
    let r = s.load()
    check(r.source == .backup && intAt(r.data, "wallet", "gold") == 55, "truncated primary: recovered from backup")
}

// 5. one flipped byte is caught by the checksum
do {
    let s2 = makeStore("flip.sav")
    try s2.save(game)
    var blob = try Data(contentsOf: s2.url)
    blob[blob.count - 5] ^= 0x01
    try blob.write(to: s2.url)
    check(s2.readFile(s2.url) == nil, "bit flip rejected by checksum")
}

// 6. both files destroyed: fresh game, no crash
do {
    try Data("garbage".utf8).write(to: s.url)
    try Data().write(to: s.backupURL)
    let r = s.load()
    check(r.source == .fresh && intAt(r.data, "progress", "level") == 1, "both corrupt: fresh game")
}

// 7. future version is refused, not misread
do {
    let s3 = makeStore("future.sav")
    let body = try JSONSerialization.data(withJSONObject: ["x": 1], options: [.sortedKeys])
    var blob = Data("SAVE1 99 \(String(fnv1a64(body), radix: 16))\n".utf8); blob.append(body)
    try blob.write(to: s3.url)
    check(s3.load().source == .fresh, "version newer than app is refused")
}

// 8. stale tmp from a crash mid-write is ignored
do {
    let s4 = makeStore("crash.sav")
    try s4.save(game)
    try Data("SAVE1 3 0\n{half".utf8).write(to: s4.tmpURL)
    check(s4.load().source == .primary, "stale .tmp ignored on load")
}

// 9. serialization is deterministic
do {
    let a = try JSONSerialization.data(withJSONObject: game, options: [.sortedKeys])
    let b = try JSONSerialization.data(withJSONObject: game, options: [.sortedKeys])
    check(a == b, "sorted keys give byte-identical output")
}

// 10. a chain with a gap is detected
let broken = Migrator(current: 3, steps: [1: exampleMigrator.steps[1]!])
check(!broken.isComplete && broken.upgrade(["a": 1], from: 1) == nil, "missing step detected, upgrade refuses")

if failures == 0 { print("all checks PASS (\(checks))") } else { print("\(failures) FAILED"); exit(1) }
