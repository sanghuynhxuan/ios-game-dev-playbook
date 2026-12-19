import Foundation
import simd

/// Minimal unit quaternion for game rotations. Hamilton product: (a * b) applies b first, then a.
struct Quat {
    var w: Float, x: Float, y: Float, z: Float

    static let identity = Quat(w: 1, x: 0, y: 0, z: 0)

    init(w: Float, x: Float, y: Float, z: Float) { self.w = w; self.x = x; self.y = y; self.z = z }

    init(axis: SIMD3<Float>, angle: Float) {
        let a = simd_normalize(axis)
        let s = sinf(angle * 0.5)
        self.init(w: cosf(angle * 0.5), x: a.x * s, y: a.y * s, z: a.z * s)
    }

    /// Euler convention used in this skill: yaw about Y, pitch about X, roll about Z.
    /// Applied intrinsically in the order roll, pitch, yaw, so R = Ry(yaw) * Rx(pitch) * Rz(roll).
    init(yaw: Float, pitch: Float, roll: Float) {
        let qy = Quat(axis: [0, 1, 0], angle: yaw)
        let qx = Quat(axis: [1, 0, 0], angle: pitch)
        let qz = Quat(axis: [0, 0, 1], angle: roll)
        self = qy * qx * qz
    }

    static func * (a: Quat, b: Quat) -> Quat {
        Quat(w: a.w * b.w - a.x * b.x - a.y * b.y - a.z * b.z,
             x: a.w * b.x + a.x * b.w + a.y * b.z - a.z * b.y,
             y: a.w * b.y - a.x * b.z + a.y * b.w + a.z * b.x,
             z: a.w * b.z + a.x * b.y - a.y * b.x + a.z * b.w)
    }
    static prefix func - (q: Quat) -> Quat { Quat(w: -q.w, x: -q.x, y: -q.y, z: -q.z) }

    var conjugate: Quat { Quat(w: w, x: -x, y: -y, z: -z) }
    var length: Float { sqrtf(w * w + x * x + y * y + z * z) }
    var normalized: Quat { let l = length; return Quat(w: w / l, x: x / l, y: y / l, z: z / l) }
    func dot(_ o: Quat) -> Float { w * o.w + x * o.x + y * o.y + z * o.z }

    /// Rotation angle in radians (0...pi), same for q and -q.
    var angle: Float { 2 * acosf(min(1, abs(w))) }

    /// v' = v + 2w(u x v) + 2 u x (u x v), cheaper than building a matrix for one vector.
    func rotate(_ v: SIMD3<Float>) -> SIMD3<Float> {
        let u = SIMD3<Float>(x, y, z)
        let t = 2 * simd_cross(u, v)
        return v + w * t + simd_cross(u, t)
    }

    var matrix: simd_float3x3 {
        simd_float3x3(rows: [
            SIMD3(1 - 2 * (y * y + z * z), 2 * (x * y - w * z), 2 * (x * z + w * y)),
            SIMD3(2 * (x * y + w * z), 1 - 2 * (x * x + z * z), 2 * (y * z - w * x)),
            SIMD3(2 * (x * z - w * y), 2 * (y * z + w * x), 1 - 2 * (x * x + y * y))])
    }

    /// Angle between two orientations in radians (0...pi).
    func angle(to o: Quat) -> Float { 2 * acosf(min(1, abs(dot(o)))) }

    static func nlerp(_ a: Quat, _ b: Quat, _ t: Float) -> Quat {
        let s: Float = a.dot(b) < 0 ? -1 : 1
        let q = Quat(w: a.w + t * (s * b.w - a.w), x: a.x + t * (s * b.x - a.x),
                     y: a.y + t * (s * b.y - a.y), z: a.z + t * (s * b.z - a.z))
        return q.normalized
    }

    static func slerp(_ a: Quat, _ b: Quat, _ t: Float) -> Quat {
        var b = b
        var d = a.dot(b)
        if d < 0 { b = -b; d = -d }              // take the short way round
        if d > 0.9995 { return nlerp(a, b, t) }   // nearly parallel: sin(theta) is tiny
        let theta = acosf(d)
        let s = sinf(theta)
        let wa = sinf((1 - t) * theta) / s
        let wb = sinf(t * theta) / s
        return Quat(w: wa * a.w + wb * b.w, x: wa * a.x + wb * b.x,
                    y: wa * a.y + wb * b.y, z: wa * a.z + wb * b.z)
    }

    /// Extract (yaw, pitch, roll) for the convention above. At |pitch| = 90 degrees the split
    /// between yaw and roll is not defined; we put everything in yaw (roll = 0).
    var euler: (yaw: Float, pitch: Float, roll: Float) {
        let m = matrix
        let r12 = m[2][1], r00 = m[0][0], r01 = m[1][0]   // simd is column-major: m[col][row]
        let sp = max(-1, min(1, -r12))
        if abs(sp) > 0.99999 {
            // gimbal lock: sp = +1 gives yaw - roll, sp = -1 gives yaw + roll
            let sum = sp > 0 ? atan2f(r01, r00) : atan2f(-r01, r00)
            return (sum, asinf(sp), 0)
        }
        let yaw = atan2f(m[2][0], m[2][2])
        let roll = atan2f(m[0][1], m[1][1])
        return (yaw, asinf(sp), roll)
    }
}
