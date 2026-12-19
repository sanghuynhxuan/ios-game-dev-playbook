import Foundation
import simd

typealias RGB = SIMD3<Float>

struct HDRImage {
    var w: Int, h: Int
    var px: [RGB]
    init(w: Int, h: Int, fill: RGB = .zero) { self.w = w; self.h = h; px = Array(repeating: fill, count: w * h) }
    subscript(x: Int, y: Int) -> RGB {
        get { px[y * w + x] }
        set { px[y * w + x] = newValue }
    }
}

/// Normalized 1D gaussian with 2*radius+1 taps.
func gaussianKernel(radius: Int, sigma: Float) -> [Float] {
    var k = (-radius...radius).map { expf(-Float($0 * $0) / (2 * sigma * sigma)) }
    let s = k.reduce(0, +)
    k = k.map { $0 / s }
    return k
}

/// Soft knee threshold: below (threshold - knee) nothing passes, above threshold everything passes, smooth in between.
func brightPass(_ c: RGB, threshold: Float, knee: Float) -> RGB {
    let lum = max(c.x, c.y, c.z)
    var soft = min(max(lum - threshold + knee, 0), 2 * knee)
    soft = knee > 0 ? soft * soft / (4 * knee + 1e-5) : 0
    let contribution = max(soft, lum - threshold) / max(lum, 1e-5)
    return c * max(contribution, 0)
}

func blur(_ img: HDRImage, kernel: [Float]) -> HDRImage {
    let r = kernel.count / 2
    var tmp = HDRImage(w: img.w, h: img.h), out = HDRImage(w: img.w, h: img.h)
    for y in 0..<img.h { for x in 0..<img.w {
        var a = RGB.zero
        for i in -r...r { a += img[min(max(x + i, 0), img.w - 1), y] * kernel[i + r] }
        tmp[x, y] = a
    } }
    for y in 0..<img.h { for x in 0..<img.w {
        var a = RGB.zero
        for i in -r...r { a += tmp[x, min(max(y + i, 0), img.h - 1)] * kernel[i + r] }
        out[x, y] = a
    } }
    return out
}

func bloom(_ img: HDRImage, threshold: Float, knee: Float, radius: Int, sigma: Float, intensity: Float) -> HDRImage {
    var bright = img
    for i in 0..<bright.px.count { bright.px[i] = brightPass(bright.px[i], threshold: threshold, knee: knee) }
    let glow = blur(bright, kernel: gaussianKernel(radius: radius, sigma: sigma))
    var out = img
    for i in 0..<out.px.count { out.px[i] += glow.px[i] * intensity }     // additive composite in linear HDR
    return out
}

/// Simple tone mapper to bring HDR back to 0...1 for display.
func reinhard(_ c: RGB) -> RGB { c / (c + RGB(repeating: 1)) }
func clamp01(_ c: RGB) -> RGB { simd_clamp(c, RGB.zero, RGB(repeating: 1)) }
