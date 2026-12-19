import Foundation

var failures = 0
func check(_ ok: Bool, _ name: String) {
    if ok { print("PASS  \(name)") } else { print("FAIL  \(name)"); failures += 1 }
}

var seed: UInt64 = 99
func rnd(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int((seed >> 33) % UInt64(n)) }
let sizes: [(Int, Int)] = (0..<150).map { _ in (8 + rnd(52), 8 + rnd(52)) }
let pad = 2

func packAll(maxrects: Bool, sizes: [(Int, Int)], side: Int, padding: Int) -> [IRect] {
    var out: [IRect] = []
    if maxrects {
        var p = MaxRectsPacker(width: side, height: side, padding: padding)
        for s in sizes { if let r = p.insert(w: s.0, h: s.1) { out.append(r) } }
    } else {
        var p = ShelfPacker(width: side, height: side, padding: padding)
        for s in sizes { if let r = p.insert(w: s.0, h: s.1) { out.append(r) } }
    }
    return out
}
func noOverlap(_ rs: [IRect], gap: Int) -> Bool {
    for i in 0..<rs.count { for j in (i + 1)..<rs.count {
        let a = rs[i], b = IRect(x: rs[j].x - gap, y: rs[j].y - gap, w: rs[j].w + 2 * gap, h: rs[j].h + 2 * gap)
        if a.intersects(b) { return false }
    } }
    return true
}
func util(_ rs: [IRect], _ side: Int) -> Double { Double(rs.map { $0.area }.reduce(0, +)) / Double(side * side) }

for mr in [false, true] {
    let name = mr ? "maxrects" : "shelf"
    let rs = packAll(maxrects: mr, sizes: sizes, side: 1024, padding: pad)
    check(rs.count == sizes.count, "\(name): all \(sizes.count) sprites fit in 1024x1024")
    check(rs.allSatisfy { $0.x >= pad && $0.y >= pad && $0.right + pad <= 1024 && $0.bottom + pad <= 1024 }, "\(name): everything is inside the atlas, padding included")
    check(noOverlap(rs, gap: pad), "\(name): no two sprites closer than \(pad) texels (padding respected)")
}

// utilization on a tight atlas: use the smallest side that fits each
let areaSum = sizes.map { $0.0 * $0.1 }.reduce(0, +)
let sideShelf = fitAtlasSide(sizes, padding: pad, maxrects: false)!, sideMax = fitAtlasSide(sizes, padding: pad, maxrects: true)!
check(sideMax <= sideShelf, "maxrects needs side \(sideMax), shelf needs \(sideShelf) (smaller or equal)")
check(sideMax * sideMax >= areaSum, "atlas area \(sideMax * sideMax) is at least the sprite area \(areaSum)")
let sorted = sizes.sorted { $0.1 > $1.1 }
let uS = util(packAll(maxrects: false, sizes: sorted, side: 256, padding: 0), 256)
let uU = util(packAll(maxrects: false, sizes: sizes, side: 256, padding: 0), 256)
let uM = util(packAll(maxrects: true, sizes: sorted, side: 256, padding: 0), 256)
print("INFO  utilization in 256x256, no padding: shelf unsorted \(Int(uU * 100))%, shelf by height \(Int(uS * 100))%, maxrects by height \(Int(uM * 100))%")
check(uS >= uU && uM >= uS - 0.02, "sorting by height helps shelf; maxrects is at least as good as sorted shelf (within 2%)")

// exact fit and full atlas
var exact = MaxRectsPacker(width: 64, height: 64, padding: 0)
let four = (0..<4).compactMap { _ in exact.insert(w: 32, h: 32) }
check(four.count == 4 && exact.insert(w: 1, h: 1) == nil, "four 32x32 fill a 64x64 atlas, the fifth sprite returns nil")
var sh = ShelfPacker(width: 64, height: 64, padding: 0)
check((0..<4).compactMap { _ in sh.insert(w: 32, h: 32) }.count == 4 && sh.insert(w: 1, h: 1) == nil, "shelf: same exact fit")

// determinism
check(packAll(maxrects: true, sizes: sizes, side: 1024, padding: pad) == packAll(maxrects: true, sizes: sizes, side: 1024, padding: pad), "same input gives the same layout")

// seams: red 8x8 sprite next to a green one. Sample exactly at the left edge of the red sprite (u = x).
let red = Bitmap(w: 8, h: 8, fill: 0xFFFF0000), green = Bitmap(w: 8, h: 8, fill: 0xFF000000)
var tight = Bitmap(w: 32, h: 16, fill: 0xFF000000)
blit(red, into: &tight, at: IRect(x: 8, y: 4, w: 8, h: 8), padding: 0)
blit(green, into: &tight, at: IRect(x: 0, y: 4, w: 8, h: 8), padding: 0)   // neighbor directly on the left
let leak = sampleRed(tight, u: 8, v: 8)
check(abs(leak - 127.5) < 1, "no padding: bilinear at the sprite edge blends in the neighbor (red = \(leak) instead of 255)")
var padded = Bitmap(w: 32, h: 16, fill: 0xFF000000)
blit(green, into: &padded, at: IRect(x: 2, y: 4, w: 8, h: 8), padding: 2)   // occupies x 0...11 with bleed
blit(red, into: &padded, at: IRect(x: 16, y: 4, w: 8, h: 8), padding: 2)    // bleed ring x 14...25
check(abs(sampleRed(padded, u: 16, v: 8) - 255) < 1e-3, "padding + bleed: edge sample is pure red")
check(padded[15, 8] == red[0, 4] && padded[14, 3] == red[0, 0], "bleed ring repeats the edge and corner pixels")

if failures > 0 { print("\(failures) checks FAILED"); exit(1) }
print("all checks PASS")
