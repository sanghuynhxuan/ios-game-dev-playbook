import Foundation
import simd

typealias Mat4 = simd_float4x4

/// Right-handed perspective, camera looks down -Z, clip z in [0, 1] (Metal convention).
func perspectiveRH(fovY: Float, aspect: Float, near: Float, far: Float) -> Mat4 {
    let ys = 1 / tanf(fovY * 0.5), xs = ys / aspect, zs = far / (near - far)
    return Mat4(columns: (SIMD4(xs, 0, 0, 0), SIMD4(0, ys, 0, 0),
                          SIMD4(0, 0, zs, -1), SIMD4(0, 0, near * zs, 0)))
}

func lookAtRH(eye: SIMD3<Float>, target: SIMD3<Float>, up: SIMD3<Float>) -> Mat4 {
    let f = simd_normalize(target - eye)
    let s = simd_normalize(simd_cross(f, up))
    let u = simd_cross(s, f)
    return Mat4(columns: (SIMD4(s.x, u.x, -f.x, 0), SIMD4(s.y, u.y, -f.y, 0),
                          SIMD4(s.z, u.z, -f.z, 0), SIMD4(-simd_dot(s, eye), -simd_dot(u, eye), simd_dot(f, eye), 1)))
}

/// Plane n.p + d = 0. Positive side is inside the frustum. n is unit length.
struct Plane {
    var n: SIMD3<Float>
    var d: Float
    func distance(_ p: SIMD3<Float>) -> Float { simd_dot(n, p) + d }
}

enum Visibility { case outside, intersecting, inside }

struct Frustum {
    var planes: [Plane]   // left, right, bottom, top, near, far

    /// Gribb-Hartmann: each plane is a sum or difference of rows of the view-projection matrix.
    /// Inside in clip space means -w <= x <= w, -w <= y <= w, 0 <= z <= w (Metal depth range).
    init(viewProjection m: Mat4) {
        func row(_ i: Int) -> SIMD4<Float> { SIMD4(m.columns.0[i], m.columns.1[i], m.columns.2[i], m.columns.3[i]) }
        let r0 = row(0), r1 = row(1), r2 = row(2), r3 = row(3)
        let raw = [r3 + r0, r3 - r0, r3 + r1, r3 - r1, r2, r3 - r2]
        planes = raw.map { v in
            let l = simd_length(SIMD3(v.x, v.y, v.z))
            return Plane(n: SIMD3(v.x, v.y, v.z) / l, d: v.w / l)
        }
    }

    func contains(point p: SIMD3<Float>) -> Bool { planes.allSatisfy { $0.distance(p) >= 0 } }

    /// Sphere vs frustum. Conservative: can say "intersecting" for a sphere near a frustum edge that is really outside.
    func test(center c: SIMD3<Float>, radius r: Float, tests: UnsafeMutablePointer<Int>? = nil) -> Visibility {
        var result = Visibility.inside
        for p in planes {
            tests?.pointee += 1
            let dist = p.distance(c)
            if dist < -r { return .outside }          // fully behind one plane: early out
            if dist < r { result = .intersecting }
        }
        return result
    }

    /// AABB vs frustum using the projected radius of the box onto each plane normal.
    func test(center c: SIMD3<Float>, extents e: SIMD3<Float>) -> Visibility {
        var result = Visibility.inside
        for p in planes {
            let r = e.x * abs(p.n.x) + e.y * abs(p.n.y) + e.z * abs(p.n.z)
            let dist = p.distance(c)
            if dist < -r { return .outside }
            if dist < r { result = .intersecting }
        }
        return result
    }
}
