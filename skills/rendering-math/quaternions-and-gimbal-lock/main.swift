import Foundation
import simd

var failures = 0
func check(_ ok: Bool, _ name: String) {
    if ok { print("PASS  \(name)") } else { print("FAIL  \(name)"); failures += 1 }
}
func near(_ a: Float, _ b: Float, _ e: Float = 1e-4) -> Bool { abs(a - b) <= e }
func near(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ e: Float = 1e-4) -> Bool { simd_length(a - b) <= e }
let deg: Float = .pi / 180
/// Same rotation? Uses 1 - |dot|, which stays accurate near 0 (acos does not).
func same(_ a: Quat, _ b: Quat) -> Bool { 1 - abs(a.dot(b)) < 1e-6 }

// 1. axis-angle rotation
let qz90 = Quat(axis: [0, 0, 1], angle: 90 * deg)
check(near(qz90.rotate([1, 0, 0]), [0, 1, 0]), "90 deg about Z maps X to Y")

// 2. Hamilton product order: (a * b) applies b first
let qx90 = Quat(axis: [1, 0, 0], angle: 90 * deg)
let v: SIMD3<Float> = [0, 1, 0]
check(near((qz90 * qx90).rotate(v), [0, 0, 1]) && near((qx90 * qz90).rotate(v), [-1, 0, 0]),
      "q1 * q2 applies q2 first, and order matters")

// 3. matrix agrees with direct rotation
let qa = Quat(axis: [1, 2, 3], angle: 1.1)
check(near(qa.matrix * v, qa.rotate(v)), "matrix and rotate() agree")

// 4. conjugate undoes rotation
check(near(qa.conjugate.rotate(qa.rotate(v)), v), "conjugate is the inverse for unit quaternions")

// 5. slerp endpoints and midpoint
let qb = Quat(axis: [0, 1, 0], angle: 160 * deg)
check(same(Quat.slerp(.identity, qb, 0), .identity) && same(Quat.slerp(.identity, qb, 1), qb), "slerp hits both endpoints")
check(near(Quat.slerp(.identity, qb, 0.5).angle, 80 * deg, 1e-3), "slerp midpoint is half the angle")

// 6. constant angular speed for slerp, not for nlerp
func stepAngles(_ f: (Float) -> Quat) -> [Float] {
    (0..<10).map { i in f(Float(i) / 10).angle(to: f(Float(i + 1) / 10)) }
}
let sl = stepAngles { Quat.slerp(.identity, qb, $0) }
let nl = stepAngles { Quat.nlerp(.identity, qb, $0) }
check(sl.max()! - sl.min()! < 1e-3, "slerp: every step turns the same angle")
check(nl.max()! / nl.min()! > 1.2, "nlerp: speed varies (ratio \(nl.max()! / nl.min()!))")

// 7. shortest path: q and -q are the same rotation
let a1 = Quat.slerp(.identity, qb, 0.3), a2 = Quat.slerp(.identity, -qb, 0.3)
check(same(a1, a2), "slerp(q, -q') takes the short way")

// 8. unit length is kept
check((0...20).allSatisfy { near(Quat.slerp(qa, qb, Float($0) / 20).length, 1, 1e-4) }, "slerp output is unit length")

// 9. gimbal lock: at pitch 90, yaw and roll collapse into one axis
let p90: Float = 90 * deg
let g1 = Quat(yaw: 0.3, pitch: p90, roll: 0.1)
let g2 = Quat(yaw: 0.5, pitch: p90, roll: 0.3)
check(same(g1, g2), "Euler pitch=90: (yaw .3, roll .1) equals (yaw .5, roll .3), one DOF lost")

// 10. a small step in yaw equals a small opposite step in roll at the lock
let h1 = Quat(yaw: 0.31, pitch: p90, roll: 0.1), h2 = Quat(yaw: 0.3, pitch: p90, roll: 0.09)
check(same(h1, h2), "Euler at lock: +yaw and +roll steps produce the same motion")

// 11. quaternions keep all three degrees of freedom at the same pose
let eps: Float = 0.01
let results = [SIMD3<Float>(1, 0, 0), [0, 1, 0], [0, 0, 1]].map { Quat(axis: $0, angle: eps) * g1 }
var distinct = true
for i in 0..<3 { for j in (i + 1)..<3 where results[i].angle(to: results[j]) < 0.005 { distinct = false } }
check(distinct, "quaternion: three small world rotations at the lock pose are all distinct")

// 12. Euler round trip away from the lock, and at the lock (rotation equal, angles may differ)
let e = Quat(yaw: 0.7, pitch: -0.4, roll: 1.2).euler
check(near(e.yaw, 0.7, 1e-3) && near(e.pitch, -0.4, 1e-3) && near(e.roll, 1.2, 1e-3), "Euler round trip, generic pose")
let el = g1.euler
let rebuilt = Quat(yaw: el.yaw, pitch: el.pitch, roll: el.roll)
check(same(rebuilt, g1) && near(el.roll, 0), "at the lock Euler extraction puts roll=0 but keeps the rotation")

if failures > 0 { print("\(failures) checks FAILED"); exit(1) }
print("all checks PASS")
