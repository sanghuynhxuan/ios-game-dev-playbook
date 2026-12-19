import Foundation

struct Quad {
    var x: Int, y: Int, w: Int, h: Int
    var depth: Float          // smaller = nearer
    var blended: Bool         // alpha blended (translucent), no depth write
    func covers(_ px: Int, _ py: Int) -> Bool { px >= x && px < x + w && py >= y && py < y + h }
}

enum Pipeline {
    case noEarlyZ                 // every covered fragment is shaded (e.g. shader writes depth or uses discard everywhere)
    case earlyZSubmitOrder        // classic GPU, early depth test, opaque draws in submission order, blended after
    case earlyZFrontToBack        // same, but opaque draws sorted near to far first
    case tileDeferred             // Apple GPU style hidden surface removal: one opaque shade per pixel, blended after
}

struct ShadeStats {
    var shaded = 0                // fragment shader invocations
    var covered = 0               // pixels touched by at least one quad
    var overdraw: Float { covered == 0 ? 0 : Float(shaded) / Float(covered) }
    var heat: [Int]               // per pixel shaded count
}

func simulate(_ quads: [Quad], width: Int, height: Int, pipeline: Pipeline) -> ShadeStats {
    var st = ShadeStats(heat: Array(repeating: 0, count: width * height))
    let opaque = quads.filter { !$0.blended }
    let blended = quads.filter { $0.blended }
    let order = pipeline == .earlyZFrontToBack ? opaque.sorted { $0.depth < $1.depth } : opaque
    for py in 0..<height {
        for px in 0..<width {
            let i = py * width + px
            var z = Float.infinity
            var any = false
            switch pipeline {
            case .noEarlyZ:
                for q in quads where q.covers(px, py) { st.heat[i] += 1; any = true }
            case .earlyZSubmitOrder, .earlyZFrontToBack:
                for q in order where q.covers(px, py) { any = true; if q.depth < z { z = q.depth; st.heat[i] += 1 } }
                for q in blended where q.covers(px, py) { any = true; if q.depth < z { st.heat[i] += 1 } }
            case .tileDeferred:
                for q in opaque where q.covers(px, py) { any = true; z = min(z, q.depth) }
                if z < .infinity { st.heat[i] += 1 }
                for q in blended where q.covers(px, py) { any = true; if q.depth < z { st.heat[i] += 1 } }
            }
            if any { st.covered += 1 }
            st.shaded += st.heat[i]
        }
    }
    return st
}

/// Time estimate for the fragment stage: shaded pixels * flops per pixel / throughput. Throughput is a GUESS you must measure.
func estimateFragmentMs(shadedPixels: Int, flopsPerPixel: Float, gflops: Float) -> Float {
    Float(shadedPixels) * flopsPerPixel / (gflops * 1e9) * 1000
}

/// Bytes of framebuffer traffic for blending: each blended pixel reads and writes the color target.
func blendTrafficBytes(blendedPixels: Int, bytesPerPixel: Int = 4) -> Int { blendedPixels * bytesPerPixel * 2 }
