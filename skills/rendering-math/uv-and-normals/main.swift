import Foundation
import simd

var failures = 0
func check(_ ok: Bool, _ name: String) {
    if ok { print("PASS  \(name)") } else { print("FAIL  \(name)"); failures += 1 }
}
func near(_ a: V3, _ b: V3, _ e: Float = 1e-4) -> Bool { simd_length(a - b) <= e }

// 1. axis aligned quad: u along +X, v along +Y
let (t1, b1) = triangleTangents(p0: [0, 0, 0], p1: [1, 0, 0], p2: [0, 1, 0], uv0: [0, 0], uv1: [1, 0], uv2: [0, 1])
check(near(t1, [1, 0, 0]) && near(b1, [0, 1, 0]), "tangent = +X, bitangent = +Y for an axis aligned quad")

// 2. UV scale: tiling the texture 2x halves the tangent length
let (t2, _) = triangleTangents(p0: [0, 0, 0], p1: [1, 0, 0], p2: [0, 1, 0], uv0: [0, 0], uv1: [2, 0], uv2: [0, 2])
check(abs(simd_length(t2) - 0.5) < 1e-5, "UV tiled 2x: raw tangent length 0.5 (normalize after averaging)")

// 3. mirrored V (image origin top-left) flips the bitangent: handedness -1
let (t3, b3) = triangleTangents(p0: [0, 0, 0], p1: [1, 0, 0], p2: [0, 1, 0], uv0: [0, 1], uv1: [1, 1], uv2: [0, 0])
let frame3 = TBN(normal: [0, 0, 1], tangent: t3, bitangent: b3)
check(near(b3, [0, -1, 0]) && near(frame3.b, [0, 1, 0]) == false, "v flipped: raw bitangent is -Y and the frame keeps the mirror (w = -1)")

// 4. decode
let flat = decodeNormal(r: 128, g: 128, b: 255)
check(simd_length(flat - V3(0, 0, 1)) < 0.01, "texel (128,128,255) decodes to the flat normal (0,0,1)")
let right = decodeNormal(r: 255, g: 128, b: 128)
check(right.x > 0.99, "texel (255,128,128) leans to +X")
check(decodeNormal(r: 128, g: 200, b: 200, flipGreen: true).y < 0 && decodeNormal(r: 128, g: 200, b: 200).y > 0, "flipGreen negates Y")
let (er, eg, eb) = encodeNormal(V3(0.3, -0.4, 0.8))
check(near(decodeNormal(r: er, g: eg, b: eb), simd_normalize(V3(0.3, -0.4, 0.8)), 0.01), "encode then decode round trip (8 bit error under 0.01)")

// 5. TBN orthonormal even from sloppy inputs
let sloppy = TBN(normal: [0, 0.2, 1], tangent: [1, 0.3, 0.2], bitangent: [0, 1, 0.1])
check(abs(simd_dot(sloppy.t, sloppy.n)) < 1e-5 && abs(simd_dot(sloppy.b, sloppy.n)) < 1e-5 && abs(simd_dot(sloppy.t, sloppy.b)) < 1e-5 &&
      abs(simd_length(sloppy.t) - 1) < 1e-5, "Gram-Schmidt gives an orthonormal frame")

// 6. flat texel keeps the geometric normal under any frame
check(near(sloppy.toWorld(flat), sloppy.n, 0.01), "flat normal map texel gives the vertex normal")

// 7. lighting: light from above (+Y), surface faces +Z. Bump that tilts up must brighten, flipped green must darken.
let f = TBN(normal: [0, 0, 1], tangent: [1, 0, 0], bitangent: [0, 1, 0])
let light = V3(0, 1, 1)
let tiltUp = normalFromSlope(dhds: 0, dhdt: -0.5)       // height falls with +t, so the surface faces up (+B)
let lit = lambert(f.toWorld(tiltUp), light)
var flipped = tiltUp; flipped.y = -flipped.y
let litFlipped = lambert(f.toWorld(flipped), light)
let litFlat = lambert(f.n, light)
check(tiltUp.y > 0 && lit > litFlat && litFlat > litFlipped, "light from above: correct \(lit) > flat \(litFlat) > green flipped \(litFlipped)")

// 8. slope to normal: ramp rising along +s tilts the normal toward -s
let ramp = normalFromSlope(dhds: 0.1, dhdt: 0)
check(ramp.x < 0 && abs(ramp.x / ramp.z + 0.1) < 1e-5, "ramp h = 0.1 s: normal = (-0.1, 0, 1) normalized")

// 9. sphere UV: u grows to the right as seen from outside, frame is right handed and outward
var rightHanded = true, uGrows = true
for (i, d) in [V3(1, 0, 0), V3(0, 0, 1), V3(-1, 0, 0), V3(0.5, 0.5, 0.7), V3(-0.3, -0.6, 0.2)].enumerated() {
    let n = simd_normalize(d); let fr = sphereFrame(n)
    if simd_dot(simd_cross(fr.t, fr.b), fr.n) < 0.99 { rightHanded = false; print("  point \(i) not right handed") }
    let moved = simd_normalize(n + 0.01 * fr.t)
    if sphereUV(moved).x <= sphereUV(n).x { uGrows = false }
}
check(rightHanded, "sphere frame: cross(T, B) = N (outward) at 5 sample points")
check(uGrows, "sphere frame: moving along T increases u")
let uv = sphereUV([0, 1, 0])
check(abs(uv.y - 1) < 1e-5 && abs(sphereUV([1, 0, 0]).y - 0.5) < 1e-5, "v = 1 at the north pole, 0.5 on the equator")

// 10. frame rotates with the mesh: tangent space normals survive object rotation
let q = simd_quatf(angle: 1.0, axis: simd_normalize(V3(1, 2, 3)))
let rot = TBN(normal: q.act(f.n), tangent: q.act(f.t), bitangent: q.act(f.b))
check(near(rot.toWorld(tiltUp), q.act(f.toWorld(tiltUp)), 1e-4), "tangent space normal rotates with the object")

if failures > 0 { print("\(failures) checks FAILED"); exit(1) }
print("all checks PASS")
