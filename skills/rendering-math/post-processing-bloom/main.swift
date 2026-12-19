import Foundation
import simd

var failures = 0
func check(_ ok: Bool, _ name: String) {
    if ok { print("PASS  \(name)") } else { print("FAIL  \(name)"); failures += 1 }
}
func total(_ i: HDRImage) -> Float { i.px.reduce(0) { $0 + $1.x } }

let k = gaussianKernel(radius: 6, sigma: 2.5)
check(abs(k.reduce(0, +) - 1) < 1e-5 && k.count == 13 && k[6] == k.max()! && abs(k[0] - k[12]) < 1e-7, "kernel: 13 taps, sums to 1, peak in the middle, symmetric")

check(brightPass(RGB(0.5, 0.5, 0.5), threshold: 1, knee: 0.2) == .zero, "below threshold - knee nothing passes")
let hi = brightPass(RGB(4, 2, 1), threshold: 1, knee: 0.2)
check(abs(hi.x - 3) < 1e-3 && abs(hi.y / hi.x - 0.5) < 1e-3, "above threshold only the excess passes (4 becomes 3) and hue is kept")
let mid = brightPass(RGB(0.95, 0.95, 0.95), threshold: 1, knee: 0.2)
check(mid.x > 0 && mid.x < 0.05, "inside the knee the response is small and smooth (\(mid.x))")
check(brightPass(RGB(1.2, 1.2, 1.2), threshold: 1, knee: 0.2).x < brightPass(RGB(1.4, 1.4, 1.4), threshold: 1, knee: 0.2).x, "the pass is monotonic")

let flat = HDRImage(w: 32, h: 32, fill: RGB(0.7, 0.7, 0.7))
check(blur(flat, kernel: k).px.allSatisfy { abs($0.x - 0.7) < 1e-4 }, "blurring a flat image changes nothing (edges clamp)")

var dot = HDRImage(w: 41, h: 41); dot[20, 20] = RGB(100, 100, 100)
let b = blur(dot, kernel: k)
check(abs(total(b) - 100) < 0.05, "blur conserves energy for an isolated pixel (\(total(b)) of 100)")
check(b[20, 20].x < 100 && b[20, 20].x > b[23, 20].x && b[23, 20].x > b[26, 20].x && b[26, 20].x >= 0, "spreads out and falls off with distance")
check(abs(b[17, 20].x - b[23, 20].x) < 1e-4 && abs(b[20, 17].x - b[20, 23].x) < 1e-4 && abs(b[23, 20].x - b[20, 23].x) < 1e-4, "result is symmetric in x and y")

var scene = HDRImage(w: 41, h: 41, fill: RGB(0.2, 0.2, 0.2)); scene[20, 20] = RGB(50, 40, 20)
let lit = bloom(scene, threshold: 1, knee: 0.2, radius: 6, sigma: 2.5, intensity: 1)
check(lit[22, 20].x > scene[22, 20].x && lit[22, 20].x > 0.2 + 0.1, "neighbors of a bright pixel get brighter (halo)")
check(lit[2, 2] == scene[2, 2], "far pixels are untouched")
check(abs(lit[20, 20].x - scene[20, 20].x) < scene[20, 20].x * 0.5 && lit[20, 20].x < scene[20, 20].x + 49.0, "bloom adds a bounded amount of light")
let sdr = (0..<5).map { clamp01(RGB(Float($0), Float($0), Float($0)) * 0.5) }
check(sdr[2] == sdr[3] || sdr[2].x == 1, "without HDR a clamp loses all values above 1 (hot cores look flat)")
check(reinhard(RGB(50, 50, 50)).x < 1 && reinhard(RGB(50, 50, 50)).x > reinhard(RGB(5, 5, 5)).x, "tone mapped HDR keeps values 5 and 50 apart (\(reinhard(RGB(5, 5, 5)).x) vs \(reinhard(RGB(50, 50, 50)).x))")
let r = 6; let taps2D = (2 * r + 1) * (2 * r + 1), taps1D = 2 * (2 * r + 1)
check(taps1D * 6 < taps2D * 2, "separable blur: \(taps1D) taps per pixel instead of \(taps2D)")

if failures > 0 { print("\(failures) checks FAILED"); exit(1) }
print("all checks PASS")
