import Foundation

struct PCG32: RandomNumberGenerator {
    private var state: UInt64 = 0, inc: UInt64 = 0
    init(seed: UInt64, stream: UInt64 = 54) { inc = (stream << 1) | 1; _ = nextU32(); state &+= seed; _ = nextU32() }
    mutating func nextU32() -> UInt32 {
        let old = state; state = old &* 6364136223846793005 &+ inc
        let x = UInt32(truncatingIfNeeded: ((old >> 18) ^ old) >> 27), r = UInt32(truncatingIfNeeded: old >> 59)
        return (x >> r) | (x << ((~r &+ 1) & 31))
    }
    mutating func next() -> UInt64 { (UInt64(nextU32()) << 32) | UInt64(nextU32()) }
    mutating func below(_ n: Int) -> Int { let b = UInt32(n), t = (0 &- b) % b; while true { let r = nextU32(); if r >= t { return Int(r % b) } } }
    mutating func int(_ r: ClosedRange<Int>) -> Int { r.lowerBound + below(r.count) }
}

struct Rect { var x: Int, y: Int, w: Int, h: Int
    var cx: Int { x + w / 2 }; var cy: Int { y + h / 2 }
    func intersects(_ o: Rect, pad: Int = 0) -> Bool {
        x - pad < o.x + o.w && o.x - pad < x + w && y - pad < o.y + o.h && o.y - pad < y + h
    }
}

enum Tile: UInt8 { case wall = 0, floor = 1, corridor = 2 }

struct Dungeon {
    var width: Int, height: Int
    var tiles: [Tile]
    var rooms: [Rect] = []
    subscript(x: Int, y: Int) -> Tile {
        get { tiles[y * width + x] }
        set { tiles[y * width + x] = newValue }
    }
    func walkable(_ x: Int, _ y: Int) -> Bool { x >= 0 && y >= 0 && x < width && y < height && self[x, y] != .wall }
}

final class Node {
    var rect: Rect
    var left: Node?, right: Node?
    var room: Rect?
    init(_ r: Rect) { rect = r }
}

struct BspParams {
    var width = 64, height = 40
    var minLeaf = 12          // a leaf smaller than this is never split further
    var minRoom = 4
    var margin = 1            // empty cells between a room and its leaf border
}

func generate(_ p: BspParams, seed: UInt64) -> Dungeon {
    var rng = PCG32(seed: seed)
    var d = Dungeon(width: p.width, height: p.height, tiles: Array(repeating: .wall, count: p.width * p.height))
    let root = Node(Rect(x: 0, y: 0, w: p.width, h: p.height))

    // 1. split. Prefer cutting the longer side so leaves stay roughly square.
    func split(_ n: Node) {
        let r = n.rect
        let canH = r.h >= p.minLeaf * 2, canV = r.w >= p.minLeaf * 2
        if !canH && !canV { return }
        let horizontal = canH && canV ? (r.h > r.w ? true : (r.w > r.h ? false : rng.below(2) == 0)) : canH
        if horizontal {
            let cut = rng.int(p.minLeaf...(r.h - p.minLeaf))
            n.left = Node(Rect(x: r.x, y: r.y, w: r.w, h: cut))
            n.right = Node(Rect(x: r.x, y: r.y + cut, w: r.w, h: r.h - cut))
        } else {
            let cut = rng.int(p.minLeaf...(r.w - p.minLeaf))
            n.left = Node(Rect(x: r.x, y: r.y, w: cut, h: r.h))
            n.right = Node(Rect(x: r.x + cut, y: r.y, w: r.w - cut, h: r.h))
        }
        split(n.left!); split(n.right!)
    }
    split(root)

    // 2. a room inside every leaf
    func carveRooms(_ n: Node) {
        if let l = n.left, let r = n.right { carveRooms(l); carveRooms(r); return }
        let r = n.rect
        let maxW = r.w - 2 * p.margin, maxH = r.h - 2 * p.margin
        let w = rng.int(min(p.minRoom, maxW)...maxW), h = rng.int(min(p.minRoom, maxH)...maxH)
        let x = r.x + p.margin + rng.below(maxW - w + 1), y = r.y + p.margin + rng.below(maxH - h + 1)
        n.room = Rect(x: x, y: y, w: w, h: h)
        for yy in y..<(y + h) { for xx in x..<(x + w) { d[xx, yy] = .floor } }
        d.rooms.append(n.room!)
    }
    carveRooms(root)

    // 3. connect: at each internal node, join one room from each child with an L shaped corridor.
    func anyRoom(_ n: Node) -> Rect {
        if let r = n.room { return r }
        return rng.below(2) == 0 ? anyRoom(n.left!) : anyRoom(n.right!)
    }
    func corridor(_ a: Rect, _ b: Rect) {
        var x = a.cx, y = a.cy
        let horizontalFirst = rng.below(2) == 0
        func stepX() { while x != b.cx { x += x < b.cx ? 1 : -1; if d[x, y] == .wall { d[x, y] = .corridor } } }
        func stepY() { while y != b.cy { y += y < b.cy ? 1 : -1; if d[x, y] == .wall { d[x, y] = .corridor } } }
        if horizontalFirst { stepX(); stepY() } else { stepY(); stepX() }
    }
    func connect(_ n: Node) {
        guard let l = n.left, let r = n.right else { return }
        connect(l); connect(r)
        corridor(anyRoom(l), anyRoom(r))
    }
    connect(root)
    return d
}

/// Flood fill from (sx, sy); returns the number of reached walkable cells and a distance map.
func flood(_ d: Dungeon, from sx: Int, _ sy: Int) -> (count: Int, dist: [Int]) {
    var dist = [Int](repeating: -1, count: d.width * d.height)
    var queue = [(sx, sy)], head = 0
    dist[sy * d.width + sx] = 0
    while head < queue.count {
        let (x, y) = queue[head]; head += 1
        for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
            let nx = x + dx, ny = y + dy
            if d.walkable(nx, ny) && dist[ny * d.width + nx] < 0 { dist[ny * d.width + nx] = dist[y * d.width + x] + 1; queue.append((nx, ny)) }
        }
    }
    return (queue.count, dist)
}

func walkableCount(_ d: Dungeon) -> Int { d.tiles.filter { $0 != .wall }.count }
