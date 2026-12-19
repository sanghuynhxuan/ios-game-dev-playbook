import Foundation

var failures = 0
func check(_ cond: @autoclosure () -> Bool, _ name: String) {
    if cond() { print("PASS \(name)") } else { print("FAIL \(name)"); failures += 1 }
}
func near(_ a: Double, _ b: Double, _ e: Double = 1e-9) -> Bool { abs(a - b) < e }

// A 1-unit thick wall at x 14..15; a bullet 0.2 wide moving 10 units per frame (600 u/s at 60 Hz).
let wall = Box(center: Vec2(14.5, 0), half: Vec2(0.5, 3))
let half = Vec2(0.1, 0.1)
let step = Vec2(10, 0)

// 1. the discrete check misses, frame after frame
var pos = Vec2(3, 0)
var discreteHit = false
for _ in 0..<5 {
    if Box(center: pos, half: half).overlaps(wall) { discreteHit = true }
    pos = pos + step
}
check(!discreteHit, "discrete overlap test never sees the wall (bullet jumps from x=13 to x=23)")

// 2. the swept test finds it at the right time and normal
let h = sweepBox(Box(center: Vec2(13, 0), half: half), delta: step, against: wall)
check(h != nil && near(h!.t, 0.09, 1e-9) && h!.normal.x == -1 && h!.normal.y == 0, "swept test hits at t = 0.09 with normal (-1, 0)")

// 3. moving away, too short, parallel miss, parallel inside
check(sweepBox(Box(center: Vec2(13, 0), half: half), delta: Vec2(-10, 0), against: wall) == nil, "moving away from the wall: no hit")
check(sweepBox(Box(center: Vec2(3, 0), half: half), delta: step, against: wall) == nil, "wall farther than this frame's movement: no hit (t > 1)")
check(sweepBox(Box(center: Vec2(3, 5), half: half), delta: step, against: wall) == nil, "flying parallel above the wall: no hit")

// 4. already overlapping at the start
check(sweepBox(Box(center: Vec2(14.5, 0), half: half), delta: step, against: wall)?.t == 0, "starting inside the wall reports t = 0")

// 5. falling onto the top face gives an up normal
let floor = Box(center: Vec2(0, -1), half: Vec2(10, 1))
let top = sweepBox(Box(center: Vec2(0, 5), half: Vec2(0.5, 0.5)), delta: Vec2(0, -10), against: floor)
check(top != nil && near(top!.t, 0.45) && top!.normal.y == 1, "falling box lands on the top face (t = 0.45, normal up)")

// 6. slide removes only the part into the surface
let sv = slide(Vec2(10, -5), normal: Vec2(0, 1))
check(sv.x == 10 && sv.y == 0 && slide(Vec2(1, 2), normal: Vec2(0, 1)).y == 2, "slide keeps the tangent part and leaves separating velocity alone")

// 7. circle against a segment: flat side
let a = Vec2(2, 0), b = Vec2(12, 0)
let r = 0.7
var cp = Vec2(6, 7); var circleDiscrete = false
for _ in 0..<3 {
    if distance(from: cp, toSegment: a, b).d < r { circleDiscrete = true }
    cp = cp + Vec2(0, -8)
}
check(!circleDiscrete, "discrete circle test jumps over the thin segment")
let side = sweepCircle(center: Vec2(6, 7), radius: r, delta: Vec2(0, -8), segment: a, b)
check(side != nil && near(side!.t, 6.3 / 8) && side!.normal.y == 1, "swept circle hits the flat side at t = 6.3/8 with normal up")

// 8. circle against the end cap
let cap = sweepCircle(center: Vec2(12.5, 7), radius: r, delta: Vec2(0, -8), segment: a, b)
check(cap != nil && near(cap!.normal.x, 0.5 / 0.7, 1e-9) && cap!.normal.y > 0, "grazing the end cap gives a slanted normal")
check(sweepCircle(center: Vec2(12.8, 7), radius: r, delta: Vec2(0, -8), segment: a, b) == nil, "passing just wider than the radius misses")

// 9. at the reported time the circle touches, and does not overlap
let ct = side!.t
let touch = distance(from: Vec2(6, 7 - 8 * ct), toSegment: a, b).d
check(near(touch, r, 1e-9), "at the hit time the circle exactly touches the segment")

// 10. substeps for a brute-force fix
check(substeps(speed: 600, dt: 1.0 / 60, thinnestObstacle: 0.2) == 100, "600 u/s against a 0.2 wall needs 100 substeps; sweeping needs 1")

if failures > 0 { print("\(failures) checks FAILED"); exit(1) }
print("all checks PASS")
