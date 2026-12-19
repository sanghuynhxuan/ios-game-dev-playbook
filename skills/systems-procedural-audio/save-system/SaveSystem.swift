import Foundation

// Versioned, atomic, self-checking save store. Foundation only.
// File format: one header line "SAVE1 <version> <fnv1a64 hex of body>\n" then the JSON body.

typealias SaveDict = [String: Any]

func fnv1a64(_ data: Data) -> UInt64 {
    var h: UInt64 = 0xcbf29ce484222325
    for b in data { h ^= UInt64(b); h = h &* 0x100000001b3 }
    return h
}

enum LoadSource { case primary, backup, fresh }

struct LoadResult {
    var data: SaveDict
    var version: Int
    var source: LoadSource
}

struct Migrator {
    let current: Int
    /// steps[n] upgrades a version-n dictionary to version n+1.
    let steps: [Int: (SaveDict) -> SaveDict]

    /// The chain must have a step for every version from 1 to current-1.
    var isComplete: Bool { (1..<max(current, 1)).allSatisfy { steps[$0] != nil } }

    func upgrade(_ d: SaveDict, from v: Int) -> SaveDict? {
        guard v >= 1, v <= current else { return nil }
        var out = d
        var ver = v
        while ver < current {
            guard let step = steps[ver] else { return nil }
            out = step(out)
            ver += 1
        }
        return out
    }
}

final class SaveStore {
    let url: URL
    var backupURL: URL { url.appendingPathExtension("bak") }
    var tmpURL: URL { url.appendingPathExtension("tmp") }
    let migrator: Migrator
    let fresh: () -> SaveDict

    init(url: URL, migrator: Migrator, fresh: @escaping () -> SaveDict) {
        self.url = url; self.migrator = migrator; self.fresh = fresh
    }

    // MARK: write

    func save(_ d: SaveDict) throws {
        let body = try JSONSerialization.data(withJSONObject: d, options: [.sortedKeys])
        let header = "SAVE1 \(migrator.current) \(String(fnv1a64(body), radix: 16))\n"
        var blob = Data(header.utf8)
        blob.append(body)
        // 1. write the new blob to a temp file and force it to disk
        try blob.write(to: tmpURL)
        if let fh = try? FileHandle(forWritingTo: tmpURL) { try? fh.synchronize(); try? fh.close() }
        // 2. keep the previous good save as a backup (copy, so primary stays valid until the swap)
        if FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.removeItem(at: backupURL)
            try? FileManager.default.copyItem(at: url, to: backupURL)
        }
        // 3. rename is atomic on the same volume: readers see old or new, never half
        if rename(tmpURL.path, url.path) != 0 {
            throw NSError(domain: "SaveStore", code: Int(errno))
        }
    }

    // MARK: read

    /// Returns nil if the file is unusable for any reason (missing, short, bad sum, future version, bad JSON).
    func readFile(_ u: URL) -> (SaveDict, Int)? {
        guard let blob = try? Data(contentsOf: u),
              let nl = blob.firstIndex(of: 0x0A) else { return nil }
        let header = String(decoding: blob[blob.startIndex..<nl], as: UTF8.self).split(separator: " ")
        guard header.count == 3, header[0] == "SAVE1",
              let ver = Int(header[1]), let sum = UInt64(header[2], radix: 16) else { return nil }
        let body = blob[(nl + 1)...]
        guard fnv1a64(Data(body)) == sum else { return nil }
        guard let obj = (try? JSONSerialization.jsonObject(with: Data(body))) as? SaveDict else { return nil }
        guard let up = migrator.upgrade(obj, from: ver) else { return nil }
        return (up, ver)
    }

    func load() -> LoadResult {
        if let (d, v) = readFile(url) { return LoadResult(data: d, version: v, source: .primary) }
        if let (d, v) = readFile(backupURL) { return LoadResult(data: d, version: v, source: .backup) }
        return LoadResult(data: fresh(), version: migrator.current, source: .fresh)
    }
}

// MARK: example schema chain (v1 -> v2 -> v3)

let exampleMigrator = Migrator(current: 3, steps: [
    // v1: {name, gold, level}  ->  v2: gold moves under wallet, settings added
    1: { d in
        var o = d
        o["wallet"] = ["gold": d["gold"] ?? 0]
        o.removeValue(forKey: "gold")
        o["settings"] = ["music": true, "haptics": true]
        return o
    },
    // v2 -> v3: level becomes a progress record with xp
    2: { d in
        var o = d
        o["progress"] = ["level": d["level"] ?? 1, "xp": 0]
        o.removeValue(forKey: "level")
        return o
    },
])

func exampleFresh() -> SaveDict {
    ["name": "Player", "wallet": ["gold": 0], "settings": ["music": true, "haptics": true],
     "progress": ["level": 1, "xp": 0]]
}
