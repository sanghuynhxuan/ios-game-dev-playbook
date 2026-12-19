# save-system

## What it is

A small save-file layer for iOS games: a versioned schema, a chain of migration functions (v1 to v2 to v3), an atomic write (temp file, fsync, rename), a checksum header, and a fallback to the previous save when the main file is damaged. Foundation only, no dependencies.

## When to use / when not

Use it when the player has progress that must survive app updates, crashes, low battery and a full disk. Any game with more than one session needs this.

Do not use it as a cloud sync layer (iCloud and Game Center have their own conflict rules, but you can still use this as the local format that gets uploaded). Do not store large binary assets here (levels, textures): store ids and rebuild. For tiny settings (volume, haptics on or off) `UserDefaults` is fine.

## How it works

File layout, one text header line then the JSON body:

```
SAVE1 3 9f2c4a11d0e87b65
{"name":"Bo","progress":{"level":7,"xp":0},...}
```

Fields: format tag, schema version, FNV-1a 64 hash of the body bytes (hex).

Write order (each step exists because of a specific failure):

| Step | Why |
|---|---|
| Write blob to `game.sav.tmp` | The real file is never half written |
| `synchronize()` the temp file | Data is on flash before we swap names |
| Copy current `game.sav` to `game.sav.bak` | One good older save always exists |
| `rename(tmp, game.sav)` | Atomic on one volume: readers see old or new |

Load order: primary, then backup, then a fresh game. A file is rejected when the header is malformed, the checksum differs (truncation, bit flip), the JSON does not parse, the version is newer than the app, or a migration step is missing.

Migration chain: `steps[n]` turns a version n dictionary into version n+1. Loading a v1 file runs step 1 then step 2. You never edit an old step after release, you only append a new one. Raising `current` without adding its step is caught by `Migrator.isComplete` (see the test).

Tuning table (all starting guesses, not measured):

| Choice | Starting value | Notes |
|---|---|---|
| Backups kept | 1 | Raise to 3 rotating if players report lost progress |
| Save trigger | on level end, on app background, every 60 s of play | Do not save every frame |
| Hash | FNV-1a 64 | Detects accidents, not tampering. Use HMAC if cheating matters |

## Code walk-through

The core of `SaveStore.save` and `load` in `SaveSystem.swift`:

```swift
let body = try JSONSerialization.data(withJSONObject: d, options: [.sortedKeys])
let header = "SAVE1 \(migrator.current) \(String(fnv1a64(body), radix: 16))\n"
var blob = Data(header.utf8); blob.append(body)
try blob.write(to: tmpURL)                       // 1. temp file
if let fh = try? FileHandle(forWritingTo: tmpURL) { try? fh.synchronize(); try? fh.close() }
if FileManager.default.fileExists(atPath: url.path) {   // 2. keep last good save
    try? FileManager.default.removeItem(at: backupURL)
    try? FileManager.default.copyItem(at: url, to: backupURL)
}
if rename(tmpURL.path, url.path) != 0 { throw ... }      // 3. atomic swap

func load() -> LoadResult {
    if let (d, v) = readFile(url)       { return .init(data: d, version: v, source: .primary) }
    if let (d, v) = readFile(backupURL) { return .init(data: d, version: v, source: .backup) }
    return .init(data: fresh(), version: migrator.current, source: .fresh)
}
```

A migration step is a plain function. Example v1 to v2 moves `gold` under `wallet` and adds default settings. Keep steps pure (no I/O, no clock, no random) so they are testable.

## Pitfalls

1. **Writing straight over the live file.** A crash mid-write leaves a half file and no save. Always temp plus rename.
2. **Editing an old migration step after release.** Players on v1 and v2 now diverge. Steps are append-only.
3. **Forgetting the default for a new field.** A v3 field read from a v2 save is nil. Put defaults inside the migration step, not scattered through gameplay code.
4. **Loading a future version.** A player downgrades the app and an old build "migrates" newer data into garbage. Refuse it and fall back.
5. **Using `Date()` or `Float` dictionary order in saved state.** Non-deterministic bytes break checksum tests. Use `.sortedKeys`.
6. **Saving on every state change.** Flash wear and frame hitches. Save at checkpoints, on `scenePhase == .background`, on a slow timer.
7. **Counting on `NSKeyedArchiver` of your live model classes.** Renaming a class breaks old saves. Save a dedicated schema dictionary or Codable struct.

## How we test it

`main.swift` runs 16 checks against a temp directory: migration chain completeness, a hand built v1 file loading as v3 with every field moved, round trip, no leftover temp file, backup contents, truncation (half the file cut) recovering from backup, a single flipped bit rejected, both files destroyed giving a fresh game, a future version refused, a stale half written `.tmp` ignored, deterministic bytes, and a chain with a gap refusing to upgrade.

```
swiftc -O SaveSystem.swift main.swift -o /tmp/save-system && /tmp/save-system
```

Expected last line: `all checks PASS (16)`.

## Try this

1. Add a v4 step that splits `name` into `profile.name` and `profile.createdAt` (pass the timestamp in, do not call `Date()` inside the step). Add a test that loads the v1 fixture and expects v4 shape.
2. Rotate three backups (`.bak1`, `.bak2`, `.bak3`) and load the newest one that validates. Write a test that corrupts the two newest.
3. Replace FNV with an HMAC (CryptoKit) keyed per install and measure how load time changes on a 1 MB save.
