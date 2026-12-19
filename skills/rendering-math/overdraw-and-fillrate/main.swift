import Foundation

var failures = 0
func check(_ ok: Bool, _ name: String) {
    if ok { print("PASS  \(name)") } else { print("FAIL  \(name)"); failures += 1 }
}
let W = 64, H = 48, area = 64 * 48
func full(_ z: Float, blended: Bool = false) -> Quad { Quad(x: 0, y: 0, w: W, h: H, depth: z, blended: blended) }
let all: [Pipeline] = [.noEarlyZ, .earlyZSubmitOrder, .earlyZFrontToBack, .tileDeferred]

// 1. one quad: every pipeline shades exactly the area
check(all.allSatisfy { simulate([full(1)], width: W, height: H, pipeline: $0).shaded == area }, "single quad: \(area) fragments in every pipeline")

// 2. ten full screen opaque layers submitted back to front: the worst case
let backToFront = (0..<10).map { full(Float(10 - $0)) }
let s = all.map { simulate(backToFront, width: W, height: H, pipeline: $0).shaded }
check(s[0] == 10 * area && s[1] == 10 * area, "back to front: no early-z and early-z in submission order both shade 10 x area = \(s[1])")
check(s[2] == area && s[3] == area, "sorted front to back or tile deferred: 1 x area")

// 3. submitted front to back, early-z already works
let frontToBack = (0..<10).map { full(Float($0 + 1)) }
check(simulate(frontToBack, width: W, height: H, pipeline: .earlyZSubmitOrder).shaded == area, "submitted front to back: early-z shades 1 x area")

// 4. translucent layers always cost: 10 blended full-screen layers
let glass = (0..<10).map { full(Float($0 + 1), blended: true) }
check(all.dropFirst().allSatisfy { simulate(glass, width: W, height: H, pipeline: $0).shaded == 10 * area }, "10 blended layers: 10 x area in every pipeline, even on tile deferred GPUs")

// 5. blended layer behind an opaque one is rejected by the depth test
let hidden = [full(1), full(5, blended: true)]
check(simulate(hidden, width: W, height: H, pipeline: .earlyZSubmitOrder).shaded == area && simulate(hidden, width: W, height: H, pipeline: .noEarlyZ).shaded == 2 * area,
      "translucent quad behind an opaque one: skipped with depth test, shaded without")

// 6. particles: 100 small blended quads at one place
let particles = (0..<100).map { _ in Quad(x: 10, y: 10, w: 32, h: 32, depth: 1, blended: true) }
let pst = simulate(particles, width: W, height: H, pipeline: .tileDeferred)
check(pst.shaded == 100 * 32 * 32 && pst.covered == 32 * 32 && abs(pst.overdraw - 100) < 1e-4, "100 stacked particles: overdraw factor \(pst.overdraw)")

// 7. heat map sums to the shaded count
let scene = backToFront + particles
let st = simulate(scene, width: W, height: H, pipeline: .earlyZSubmitOrder)
check(st.heat.reduce(0, +) == st.shaded, "heat map total equals shaded fragments (\(st.shaded))")

// 8. half the particle size is a quarter of the cost (fill cost is area, not count of quads)
let small = (0..<100).map { _ in Quad(x: 10, y: 10, w: 16, h: 16, depth: 1, blended: true) }
check(simulate(small, width: W, height: H, pipeline: .tileDeferred).shaded * 4 == pst.shaded, "particles half as wide and half as tall cost a quarter")

// 9. time model and traffic
let ms = estimateFragmentMs(shadedPixels: 3_000_000 * 2, flopsPerPixel: 100, gflops: 1000)
check(abs(ms - 0.6) < 1e-3, "6 M shaded pixels x 100 flops at 1000 GFLOPS (a guess) = \(ms) ms")
check(blendTrafficBytes(blendedPixels: 1_000_000) == 8_000_000, "1 M blended RGBA8 pixels = 8 MB of read plus write traffic")

if failures > 0 { print("\(failures) checks FAILED"); exit(1) }
print("all checks PASS")
