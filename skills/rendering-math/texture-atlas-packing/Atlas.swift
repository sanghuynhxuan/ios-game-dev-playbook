import Foundation

struct IRect: Equatable {
    var x: Int, y: Int, w: Int, h: Int
    var right: Int { x + w }
    var bottom: Int { y + h }
    var area: Int { w * h }
    func intersects(_ o: IRect) -> Bool { x < o.right && right > o.x && y < o.bottom && bottom > o.y }
    func contains(_ o: IRect) -> Bool { o.x >= x && o.y >= y && o.right <= right && o.bottom <= bottom }
}

/// Each sprite reserves (w + 2*padding) x (h + 2*padding). The returned rect is the sprite itself.

struct ShelfPacker {
    let width: Int, height: Int, padding: Int
    private struct Shelf { var y: Int, h: Int, x: Int }
    private var shelves: [Shelf] = []
    private var nextY = 0

    init(width: Int, height: Int, padding: Int) { self.width = width; self.height = height; self.padding = padding }

    mutating func insert(w: Int, h: Int) -> IRect? {
        let pw = w + 2 * padding, ph = h + 2 * padding
        // best fit: the shelf that is tall enough with the least wasted height
        var best = -1
        for (i, s) in shelves.enumerated() where s.h >= ph && s.x + pw <= width {
            if best < 0 || s.h < shelves[best].h { best = i }
        }
        if best < 0 {
            guard nextY + ph <= height, pw <= width else { return nil }
            shelves.append(Shelf(y: nextY, h: ph, x: 0))
            nextY += ph
            best = shelves.count - 1
        }
        let r = IRect(x: shelves[best].x + padding, y: shelves[best].y + padding, w: w, h: h)
        shelves[best].x += pw
        return r
    }
}

/// MaxRects, best short side fit.
struct MaxRectsPacker {
    let width: Int, height: Int, padding: Int
    private var free: [IRect]

    init(width: Int, height: Int, padding: Int) {
        self.width = width; self.height = height; self.padding = padding
        free = [IRect(x: 0, y: 0, w: width, h: height)]
    }

    mutating func insert(w: Int, h: Int) -> IRect? {
        let pw = w + 2 * padding, ph = h + 2 * padding
        var best: IRect? = nil
        var bestShort = Int.max, bestLong = Int.max
        for f in free where pw <= f.w && ph <= f.h {
            let dx = f.w - pw, dy = f.h - ph
            let short = min(dx, dy), long = max(dx, dy)
            if short < bestShort || (short == bestShort && long < bestLong) {
                best = IRect(x: f.x, y: f.y, w: pw, h: ph); bestShort = short; bestLong = long
            }
        }
        guard let placed = best else { return nil }
        var next: [IRect] = []
        for f in free {
            guard f.intersects(placed) else { next.append(f); continue }
            if placed.y > f.y { next.append(IRect(x: f.x, y: f.y, w: f.w, h: placed.y - f.y)) }
            if placed.bottom < f.bottom { next.append(IRect(x: f.x, y: placed.bottom, w: f.w, h: f.bottom - placed.bottom)) }
            if placed.x > f.x { next.append(IRect(x: f.x, y: f.y, w: placed.x - f.x, h: f.h)) }
            if placed.right < f.right { next.append(IRect(x: placed.right, y: f.y, w: f.right - placed.right, h: f.h)) }
        }
        // drop free rects fully contained in another one
        free = next.enumerated().filter { (i, a) in
            !next.enumerated().contains { (j, b) in i != j && b.contains(a) && (a != b || j < i) }
        }.map { $0.element }
        return IRect(x: placed.x + padding, y: placed.y + padding, w: w, h: h)
    }
}

/// RGBA8 pixels, row-major, top row first.
struct Bitmap {
    var w: Int, h: Int
    var px: [UInt32]
    init(w: Int, h: Int, fill: UInt32 = 0) { self.w = w; self.h = h; px = Array(repeating: fill, count: w * h) }
    subscript(x: Int, y: Int) -> UInt32 {
        get { px[y * w + x] }
        set { px[y * w + x] = newValue }
    }
}

/// Copy `sprite` into the atlas at `r` and extrude its edge pixels `padding` texels outward ("bleed").
func blit(_ sprite: Bitmap, into atlas: inout Bitmap, at r: IRect, padding: Int) {
    for y in -padding..<(sprite.h + padding) {
        for x in -padding..<(sprite.w + padding) {
            let sx = min(max(x, 0), sprite.w - 1), sy = min(max(y, 0), sprite.h - 1)   // clamp = edge extrusion
            atlas[r.x + x, r.y + y] = sprite[sx, sy]
        }
    }
}

/// Bilinear sample at texel coordinates (u, v), where texel (i, j) has its center at (i + 0.5, j + 0.5).
/// Returns the red channel only (enough for the seam test).
func sampleRed(_ a: Bitmap, u: Float, v: Float) -> Float {
    let x = u - 0.5, y = v - 0.5
    let x0 = Int(floorf(x)), y0 = Int(floorf(y))
    let fx = x - Float(x0), fy = y - Float(y0)
    func r(_ i: Int, _ j: Int) -> Float { Float((a[min(max(i, 0), a.w - 1), min(max(j, 0), a.h - 1)] >> 16) & 255) }
    let top = r(x0, y0) * (1 - fx) + r(x0 + 1, y0) * fx
    let bot = r(x0, y0 + 1) * (1 - fx) + r(x0 + 1, y0 + 1) * fx
    return top * (1 - fy) + bot * fy
}

/// Smallest power-of-two square atlas side that fits all sizes with the given packer factory.
func fitAtlasSide(_ sizes: [(Int, Int)], padding: Int, maxrects: Bool) -> Int? {
    var side = 16
    while side <= 4096 {
        var ok = true
        if maxrects {
            var p = MaxRectsPacker(width: side, height: side, padding: padding)
            for s in sizes where p.insert(w: s.0, h: s.1) == nil { ok = false; break }
        } else {
            var p = ShelfPacker(width: side, height: side, padding: padding)
            for s in sizes where p.insert(w: s.0, h: s.1) == nil { ok = false; break }
        }
        if ok { return side }
        side *= 2
    }
    return nil
}
