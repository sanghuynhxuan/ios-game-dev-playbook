import Foundation
import simd

var failures = 0
func check(_ ok: Bool, _ name: String) {
    if ok { print("PASS  \(name)") } else { print("FAIL  \(name)"); failures += 1 }
}
let deg: Float = .pi / 180

// Open ground, light at 30 degrees elevation, 512 texels of 0.25 units. The ground can never shadow itself.
let light = Light2D(elevation: 30 * deg)
let smap = ShadowMap2D(light: light, texel: 0.25, origin: -80, count: 640, wallHeight: 0)
// ground points sampled at many arbitrary x positions
let xs: [Float] = (0..<4000).map { -20 + Float($0) * 0.00931 }   // irrational-ish step so we hit all texel phases
func acne(bias: Float) -> Int { xs.filter { smap.shadowed([$0, 0], bias: bias) }.count }

// 1. no bias gives self shadowing (acne)
let a0 = acne(bias: 0)
check(a0 > 500, "bias 0: \(a0) of \(xs.count) lit ground points wrongly shadowed (acne)")

// 2. constant bias must exceed the worst case depth error to remove it, the worst case is texel/2 * tan(theta)
let cosT = sinf(30 * deg)      // ground normal (0,1) vs light dir: cos(theta) = sin(elevation)
let worst = 0.25 / 2 * (sqrtf(1 - cosT * cosT) / cosT)
check(acne(bias: worst * 1.01) == 0 && acne(bias: worst * 0.5) > 0, "constant bias needs >= texel/2 * tan(theta) = \(worst): fixed above, still acne at half")

// 3. slope scaled bias with k = 0.5 + a little: zero acne
let sb = slopeScaledBias(constant: 0.001, k: 0.55, texel: 0.25, cosTheta: cosT)
check(acne(bias: sb) == 0, "slope scaled bias \(sb) removes all acne")

// 4. bias grows toward grazing angles, shrinks when the surface faces the light
let facing = slopeScaledBias(constant: 0, k: 1, texel: 0.25, cosTheta: 0.99)
let grazing = slopeScaledBias(constant: 0, k: 1, texel: 0.25, cosTheta: 0.2)
check(grazing > 10 * facing, "slope scaled bias: facing the light \(facing), grazing \(grazing)")
check(slopeScaledBias(constant: 0, k: 1, texel: 0.25, cosTheta: 0.0001, maxTan: 10) <= 0.25 * 10 + 1e-5, "clamp keeps the bias finite at 90 degrees")

// 5. peter panning: wall of height 2 at x = 0, light shines toward +x. Shadow on the ground starts after a gap = bias * cos(e).
let wallMap = ShadowMap2D(light: light, texel: 0.02, origin: -30, count: 3000, wallHeight: 2)
func shadowStart(bias: Float) -> Float? {
    var x: Float = 0.001
    while x < 6 { if wallMap.shadowed([x, 0], bias: bias) { return x }; x += 0.001 }
    return nil
}
let g1 = shadowStart(bias: 0.1)!, g2 = shadowStart(bias: 0.4)!
check(abs(g1 - 0.1 * cosf(30 * deg)) < 0.03 && abs(g2 - 0.4 * cosf(30 * deg)) < 0.03,
      "peter panning: shadow starts \(g1) from the wall at bias 0.1 and \(g2) at 0.4 (theory bias * cos e = \(0.1 * cosf(30 * deg)), \(0.4 * cosf(30 * deg)))")
check(g2 > 3 * g1, "gap grows with the bias: a bigger bias lifts the shadow off the contact point")

// 6. with a small bias the shadow touches the wall base
let tiny = shadowStart(bias: 0.002)!
check(tiny < 0.03, "tiny bias: shadow starts at \(tiny) (touches the wall)")

// 7. PCF softens the edge: the lit fraction goes through intermediate values near the shadow edge
let edge = shadowStart(bias: 0.002)!
var intermediate = 0
var x = edge - 0.2
while x < edge + 0.6 { let f = wallMap.litFraction([x, 0], bias: 0.002, k: 3); if f > 0.01 && f < 0.99 { intermediate += 1 }; x += 0.001 }
check(intermediate > 100, "PCF 7 taps: \(intermediate) of 800 samples near the edge are partly lit (soft edge)")
let hardOnly = (0..<800).filter { i in let f = wallMap.litFraction([edge - 0.2 + Float(i) * 0.001, 0], bias: 0.002, k: 0); return f > 0.01 && f < 0.99 }.count
check(hardOnly == 0, "1 tap: edge is binary (no partial values)")

// 8. shadow far side: a point behind the wall (x = 1) is shadowed for a 2-high wall, a point at x = 5 is lit
check(wallMap.shadowed([1, 0], bias: 0.002) && !wallMap.shadowed([5, 0], bias: 0.002), "ground at x=1 is in the wall's shadow (length 2/tan 30 = 3.46), x=5 is lit")

if failures > 0 { print("\(failures) checks FAILED"); exit(1) }
print("all checks PASS")
