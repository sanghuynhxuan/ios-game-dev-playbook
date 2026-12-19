import Foundation
import simd

var failures = 0
func check(_ ok: Bool, _ name: String) {
    if ok { print("PASS  \(name)") } else { print("FAIL  \(name)"); failures += 1 }
}

// Camera at origin looking down -Z, 90 degree vertical fov, square aspect, near 1, far 100.
let proj = perspectiveRH(fovY: .pi / 2, aspect: 1, near: 1, far: 100)
let view = lookAtRH(eye: [0, 0, 0], target: [0, 0, -1], up: [0, 1, 0])
let fr = Frustum(viewProjection: proj * view)

check(fr.planes.allSatisfy { abs(simd_length($0.n) - 1) < 1e-5 }, "all six planes have unit normals")
check(fr.contains(point: [0, 0, -50]) && fr.contains(point: [40, 0, -50]), "points ahead and inside the side planes are inside")
check(!fr.contains(point: [60, 0, -50]) && !fr.contains(point: [0, 60, -50]), "points past the side planes are outside (half width at z=50 is 50)")
check(!fr.contains(point: [0, 0, -0.5]) && !fr.contains(point: [0, 0, -150]) && !fr.contains(point: [0, 0, 10]),
      "closer than near, beyond far, and behind the camera are outside")

check(fr.test(center: [0, 0, -0.5], radius: 1) == .intersecting, "sphere straddling the near plane intersects")
check(fr.test(center: [0, 0, -50], radius: 1) == .inside, "small sphere in the middle is fully inside")
check(fr.test(center: [55, 0, -50], radius: 2) == .outside && fr.test(center: [55, 0, -50], radius: 10) == .intersecting,
      "sphere near the right plane: outside at r=2, intersecting at r=10")
check(fr.test(center: [0, 0, -101], radius: 0.5) == .outside && fr.test(center: [0, 0, -101], radius: 2) == .intersecting,
      "far plane cuts spheres the same way")

// Counting: 31x31 grid of r=0.5 spheres on the plane z=-10. Half width there is 10.
// Visible iff |x|, |y| <= 10 + 0.5*sqrt(2) = 10.707, so integers -10...10 on both axes: 21 * 21 = 441.
var visible = 0, tests = 0
for ix in -15...15 { for iy in -15...15 {
    if fr.test(center: [Float(ix), Float(iy), -10], radius: 0.5, tests: &tests) != .outside { visible += 1 }
} }
check(visible == 441, "grid count: \(visible) visible of 961, expected 441")
check(tests > 961 && tests < 961 * 6, "early out: \(tests) plane tests for 961 spheres (max would be \(961 * 6))")
var behind = 0
for ix in -15...15 { for iy in -15...15 where fr.test(center: [Float(ix), Float(iy), 10], radius: 0.5) != .outside { behind += 1 } }
check(behind == 0, "the same grid behind the camera: 0 visible")

// AABB property test: never a false negative against sampled points; few false positives.
var seed: UInt64 = 12345
func rnd() -> Float { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Float(seed >> 40) / Float(1 << 24) }
var falseNeg = 0, falsePos = 0, boxes = 3000
for _ in 0..<boxes {
    let c = SIMD3<Float>(rnd() * 160 - 80, rnd() * 160 - 80, -rnd() * 140 + 20)
    let e = SIMD3<Float>(rnd() * 4 + 0.1, rnd() * 4 + 0.1, rnd() * 4 + 0.1)
    var anyInside = false
    for _ in 0..<200 {
        let p = c + e * SIMD3(rnd() * 2 - 1, rnd() * 2 - 1, rnd() * 2 - 1)
        if fr.contains(point: p) { anyInside = true; break }
    }
    let r = fr.test(center: c, extents: e)
    if anyInside && r == .outside { falseNeg += 1 }
    if !anyInside && r != .outside { falsePos += 1 }
}
check(falseNeg == 0, "AABB test: 0 false negatives in \(boxes) random boxes")
check(Float(falsePos) / Float(boxes) < 0.05, "AABB test: false positive rate \(Float(falsePos) / Float(boxes) * 100)% (< 5%)")

if failures > 0 { print("\(failures) checks FAILED"); exit(1) }
print("all checks PASS")
