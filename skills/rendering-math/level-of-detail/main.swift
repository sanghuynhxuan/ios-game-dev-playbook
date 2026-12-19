import Foundation

var failures = 0
func check(_ ok: Bool, _ name: String) {
    if ok { print("PASS  \(name)") } else { print("FAIL  \(name)"); failures += 1 }
}
let fov60: Float = 60 * .pi / 180

// 1. screen fraction numbers: radius 1, distance 10, fov 60: visible height = 2*10*tan(30) = 11.547
let f = screenFraction(radius: 1, distance: 10, fovY: fov60)
check(abs(f - 2 / 11.547) < 1e-3, "screen fraction of r=1 at d=10 is \(f) (expected 0.1732)")

// 2. monotonic in distance, and doubling distance halves it
let f2 = screenFraction(radius: 1, distance: 20, fovY: fov60)
check(abs(f2 - f / 2) < 1e-4, "doubling distance halves the screen fraction")

// 3. narrower fov (zoom) makes the same object bigger on screen
check(screenFraction(radius: 1, distance: 10, fovY: 30 * .pi / 180) > f, "zooming in (smaller fov) raises the screen fraction")

// 4. basic level picking without hysteresis
var plain = LodSelector(thresholds: [0.30, 0.10, 0.03], hysteresis: 0)
check(plain.update(screenFraction: 0.5) == 0, "big on screen: LOD0")
check(plain.update(screenFraction: 0.2) == 1, "0.2: LOD1")
check(plain.update(screenFraction: 0.05) == 2, "0.05: LOD2")
check(plain.update(screenFraction: 0.001) == 3, "tiny: LOD3 (lowest)")

// 5. jump over several levels in one update (fast camera cut)
var jump = LodSelector(thresholds: [0.30, 0.10, 0.03], hysteresis: 0.2)
_ = jump.update(screenFraction: 0.5)
check(jump.update(screenFraction: 0.001) == 3 && jump.update(screenFraction: 0.9) == 0, "camera cut skips levels in both directions")

// 6. popping: camera wobbles +-2% around the LOD0/LOD1 boundary, count switches
func switches(hysteresis: Float) -> Int {
    var sel = LodSelector(thresholds: [0.30, 0.10, 0.03], hysteresis: hysteresis)
    var last = sel.update(screenFraction: 0.31), n = 0
    for i in 0..<200 {
        let s = 0.30 * (1 + 0.02 * sinf(Float(i) * 1.7))
        let l = sel.update(screenFraction: s)
        if l != last { n += 1; last = l }
    }
    return n
}
let noH = switches(hysteresis: 0), withH = switches(hysteresis: 0.10)
check(noH > 20, "no hysteresis: \(noH) switches while hovering at the boundary (popping)")
check(withH == 1 || withH == 0, "10% hysteresis: \(withH) switches for the same motion")

// 7. hysteresis band: leaving at 0.30 but returning only at 0.33
var band = LodSelector(thresholds: [0.30], hysteresis: 0.10)
_ = band.update(screenFraction: 0.29)
check(band.update(screenFraction: 0.32) == 1 && band.update(screenFraction: 0.331) == 0, "returns to finer LOD only above threshold * 1.10")

// 8. distance LOD with hysteresis
var dl = DistanceLod(distances: [20, 50], hysteresis: 0.1)
check(dl.update(distance: 10) == 0 && dl.update(distance: 21) == 0 && dl.update(distance: 22.5) == 1, "distance LOD: leaves LOD0 only after 20 * 1.1")
check(dl.update(distance: 21) == 1 && dl.update(distance: 19.9) == 0, "distance LOD: comes back below 20 exactly")

// 9. cross fade weight
check(crossFade(0.30, start: 0.30, end: 0.25) == 1 && crossFade(0.25, start: 0.30, end: 0.25) == 0 &&
      abs(crossFade(0.275, start: 0.30, end: 0.25) - 0.5) < 1e-5, "cross fade goes 1 to 0 across the band")

// 10. triangle budget example: 500 objects, LOD triangle counts 5000/1500/400/100
let tris = [5000, 1500, 400, 100]
let counts = [20, 60, 120, 300]    // how many objects land in each level
let total = zip(tris, counts).map { $0 * $1 }.reduce(0, +)
check(total == 20 * 5000 + 60 * 1500 + 120 * 400 + 300 * 100 && total * 5 < 500 * 5000, "LOD budget: \(total) triangles instead of \(500 * 5000)")

if failures > 0 { print("\(failures) checks FAILED"); exit(1) }
print("all checks PASS")
