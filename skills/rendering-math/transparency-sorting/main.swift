import Foundation

var failures = 0
func check(_ ok: Bool, _ name: String) {
    if ok { print("PASS  \(name)") } else { print("FAIL  \(name)"); failures += 1 }
}
func near(_ a: RGBA, _ b: RGBA, _ e: Float = 1e-4) -> Bool { abs(a.r - b.r) < e && abs(a.g - b.g) < e && abs(a.b - b.b) < e && abs(a.a - b.a) < e }

let white = RGBA(r: 1, g: 1, b: 1, a: 1)
let red = RGBA(r: 1, g: 0, b: 0, a: 0.5), green = RGBA(r: 0, g: 1, b: 0, a: 0.5), blue = RGBA(r: 0, g: 0, b: 1, a: 0.5)

// 1. simple numbers: 50% red over white = (1, 0.5, 0.5)
check(near(blendClassic(red, onto: white), RGBA(r: 1, g: 0.5, b: 0.5, a: 1)), "50% red over white is (1, 0.5, 0.5)")

// 2. order matters: red over green over white differs from green over red over white
let rg = blendClassic(red, onto: blendClassic(green, onto: white))
let gr = blendClassic(green, onto: blendClassic(red, onto: white))
check(!near(rg, gr, 0.05), "red over green is \(rg), green over red is \(gr): blending is not commutative")

// 3. sorting back to front gives the physically right answer regardless of submission order
let layers = [Layer(color: red, depth: 5), Layer(color: green, depth: 10), Layer(color: blue, depth: 2)]
let expected = composite([layers[1], layers[0], layers[2]], background: white)        // far to near: green, red, blue
let shuffled = [layers[2], layers[0], layers[1]]
check(near(composite(sortedBackToFront(shuffled), background: white), expected), "sorted back to front: same result for any input order")
check(!near(composite(shuffled, background: white), expected, 0.02), "unsorted submission gives a different color")

// 4. associativity: premultiplied over is associative, which is why you can pre-combine layers
let ps = [red, green, blue].map(premultiply)
let leftAssoc = overPremult(overPremult(ps[0], ps[1]), ps[2])
let rightAssoc = overPremult(ps[0], overPremult(ps[1], ps[2]))
check(near(leftAssoc, rightAssoc), "premultiplied over is associative: (a over b) over c == a over (b over c)")

// 5. premultiplied equals straight on an opaque target
let viaPre = overPremult(premultiply(red), white)
check(near(viaPre, blendClassic(red, onto: white)), "premultiplied and straight give the same color on an opaque background")

// 6. straight-alpha filtering leaks hidden color. Two texels: opaque red (a=1) and transparent texel whose hidden RGB is black or white.
let opaqueRed = RGBA(r: 1, g: 0, b: 0, a: 1)
func lerp(_ a: RGBA, _ b: RGBA, _ t: Float) -> RGBA { RGBA(r: a.r + (b.r - a.r) * t, g: a.g + (b.g - a.g) * t, b: a.b + (b.b - a.b) * t, a: a.a + (b.a - a.a) * t) }
let hiddenBlack = RGBA(r: 0, g: 0, b: 0, a: 0), hiddenWhite = RGBA(r: 1, g: 1, b: 1, a: 0)
let mixBlack = blendClassic(lerp(opaqueRed, hiddenBlack, 0.5), onto: white)       // straight filter, then blend
let mixWhite = blendClassic(lerp(opaqueRed, hiddenWhite, 0.5), onto: white)
check(!near(mixBlack, mixWhite, 0.05), "straight alpha: the edge color depends on the hidden RGB of transparent texels (\(mixBlack.g) vs \(mixWhite.g))")
let preBlack = overPremult(lerp(premultiply(opaqueRed), premultiply(hiddenBlack), 0.5), white)
let preWhite = overPremult(lerp(premultiply(opaqueRed), premultiply(hiddenWhite), 0.5), white)
check(near(preBlack, preWhite), "premultiplied: hidden RGB does not matter (it is zero by construction)")
check(near(preBlack, RGBA(r: 1, g: 0.5, b: 0.5, a: 1)), "premultiplied half covered edge over white is (1, 0.5, 0.5), the correct 50% red")

// 7. premultiply / unpremultiply round trip
check(near(unpremultiply(premultiply(RGBA(r: 0.2, g: 0.6, b: 0.9, a: 0.4))), RGBA(r: 0.2, g: 0.6, b: 0.9, a: 0.4)), "premultiply then unpremultiply round trip")

// 8. weighted blended OIT: independent of order, close to the sorted result for similar depths
let w1 = wboit(layers, background: white), w2 = wboit(shuffled, background: white), w3 = wboit(layers.reversed(), background: white)
check(near(w1, w2) && near(w1, w3), "WBOIT: identical result for every submission order")
let sortedResult = composite(sortedBackToFront(layers), background: white)
let diff = max(abs(w1.r - sortedResult.r), abs(w1.g - sortedResult.g), abs(w1.b - sortedResult.b))
print("INFO  WBOIT vs exact sorted: max channel difference \(diff)")
check(diff < 0.25, "WBOIT is an approximation: within 0.25 of the exact sorted result here (\(diff))")

// 9. additive blending is order independent but saturates
let add = [red, green, blue].map { RGBA(r: $0.r * $0.a, g: $0.g * $0.a, b: $0.b * $0.a, a: 1) }
let sum1 = add.reduce(SIMD3<Float>(0, 0, 0)) { $0 + SIMD3($1.r, $1.g, $1.b) }, sum2 = add.reversed().reduce(SIMD3<Float>(0, 0, 0)) { $0 + SIMD3($1.r, $1.g, $1.b) }
check(sum1 == sum2, "additive blending is order independent (but only for glow, sparks, fire)")

if failures > 0 { print("\(failures) checks FAILED"); exit(1) }
print("all checks PASS")
