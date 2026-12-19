import Foundation
import simd

/// Result of an analytic 2-bone Inverse Kinematics solve (hip/knee/ankle or shoulder/elbow/wrist).
public struct TwoBoneIKResult {
    public let root: SIMD3<Float>
    public let mid: SIMD3<Float>
    public let end: SIMD3<Float>
    public let reached: Bool
    public let clampedDistance: Float
    public let interiorAngleRad: Float
}

/// Exact analytic 2-bone IK solver using the law of cosines and pole-vector plane orientation.
public enum TwoBoneIK {
    private static func safeNormalize(_ v: SIMD3<Float>, fallback: SIMD3<Float>) -> SIMD3<Float> {
        let len = simd_length(v)
        return len > 1e-6 ? (v / len) : fallback
    }

    private static func orthogonalFallback(to axis: SIMD3<Float>) -> SIMD3<Float> {
        let ref = abs(axis.z) < 0.9 ? SIMD3<Float>(0, 0, 1) : SIMD3<Float>(1, 0, 0)
        return safeNormalize(simd_cross(axis, ref), fallback: SIMD3<Float>(0, 1, 0))
    }

    /// Solves for the mid-joint and end-effector positions given root, bone lengths, target, and pole target.
    /// Clamps reach cleanly to [|L1 - L2| + eps, maxReachRatio * (L1 + L2)] to avoid straight-limb snap and NaN.
    public static func solve(
        root: SIMD3<Float>,
        upperLength: Float,
        lowerLength: Float,
        target: SIMD3<Float>,
        poleTarget: SIMD3<Float>,
        maxReachRatio: Float = 0.999
    ) -> TwoBoneIKResult {
        let l1 = max(upperLength, 1e-4)
        let l2 = max(lowerLength, 1e-4)
        let toTarget = target - root
        let rawDist = simd_length(toTarget)

        let minReach = abs(l1 - l2) + 1e-4
        let maxReach = max(minReach + 1e-4, min(maxReachRatio, 0.9999) * (l1 + l2))
        let clampedDist = min(max(rawDist, minReach), maxReach)
        let reached = (rawDist >= minReach && rawDist <= maxReach)

        // Primary target direction; if target coincides with root, fall back smoothly toward pole or -Y.
        let poleOffset = poleTarget - root
        let fallbackDir = safeNormalize(SIMD3<Float>(0, -1, 0), fallback: SIMD3<Float>(1, 0, 0))
        let dir = rawDist > 1e-6 ? (toTarget / rawDist) : safeNormalize(poleOffset, fallback: fallbackDir)

        // Project pole vector onto the plane perpendicular to `dir` so knee/elbow always bends toward pole.
        let polePerp = poleOffset - dir * simd_dot(poleOffset, dir)
        let bendDir: SIMD3<Float>
        if simd_length(polePerp) > 1e-5 {
            bendDir = simd_normalize(polePerp)
        } else {
            bendDir = orthogonalFallback(to: dir)
        }

        // Law of cosines for angle alpha at the root joint between `dir` and upper bone.
        let cosAlphaRaw = (l1 * l1 + clampedDist * clampedDist - l2 * l2) / (2.0 * l1 * clampedDist)
        let cosAlpha = min(max(cosAlphaRaw, -1.0), 1.0)
        let sinAlpha = sqrt(max(0.0, 1.0 - cosAlpha * cosAlpha))

        // Interior angle at the mid-joint (useful for animation blending/telemetry).
        let cosBetaRaw = (l1 * l1 + l2 * l2 - clampedDist * clampedDist) / (2.0 * l1 * l2)
        let cosBeta = min(max(cosBetaRaw, -1.0), 1.0)
        let interiorAngle = acos(cosBeta)

        let mid = root + dir * (l1 * cosAlpha) + bendDir * (l1 * sinAlpha)
        let end = root + dir * clampedDist

        return TwoBoneIKResult(
            root: root,
            mid: mid,
            end: end,
            reached: reached,
            clampedDistance: clampedDist,
            interiorAngleRad: interiorAngle
        )
    }
}

/// Result of a multi-joint FABRIK solve.
public struct FABRIKResult {
    public let joints: [SIMD3<Float>]
    public let iterations: Int
    public let endError: Float
    public let converged: Bool
    public let history: [[SIMD3<Float>]]
    public let errorHistory: [Float]
}

/// Multi-joint Forward And Backward Reaching Inverse Kinematics (FABRIK) solver.
public enum FABRIKSolver {
    private static func safeUnitDir(_ v: SIMD3<Float>, fallback: SIMD3<Float>) -> SIMD3<Float> {
        let len = simd_length(v)
        return len > 1e-6 ? (v / len) : fallback
    }

    public static func solve(
        joints initialJoints: [SIMD3<Float>],
        target: SIMD3<Float>,
        tolerance: Float = 1e-3,
        maxIterations: Int = 20,
        recordHistory: Bool = false
    ) -> FABRIKResult {
        precondition(initialJoints.count >= 2, "FABRIK requires at least 2 joints")
        let n = initialJoints.count
        var p = initialJoints
        let origin = p[0]

        var lengths = [Float](repeating: 0.0, count: n - 1)
        var totalLength: Float = 0.0
        for i in 0..<(n - 1) {
            let l = max(simd_length(p[i + 1] - p[i]), 1e-5)
            lengths[i] = l
            totalLength += l
        }

        var history: [[SIMD3<Float>]] = []
        var errHistory: [Float] = []
        if recordHistory {
            history.append(p)
        }
        errHistory.append(simd_length(p[n - 1] - target))

        let rootToTarget = target - origin
        let targetDist = simd_length(rootToTarget)

        // Unreachable target: stretch chain straight along ray toward target while preserving exact lengths.
        if targetDist >= totalLength - 1e-6 {
            let ray = safeUnitDir(rootToTarget, fallback: SIMD3<Float>(1, 0, 0))
            p[0] = origin
            for i in 0..<(n - 1) {
                p[i + 1] = p[i] + ray * lengths[i]
            }
            let err = simd_length(p[n - 1] - target)
            if recordHistory {
                history.append(p)
            }
            errHistory.append(err)
            return FABRIKResult(
                joints: p,
                iterations: 1,
                endError: err,
                converged: err <= tolerance,
                history: history,
                errorHistory: errHistory
            )
        }

        // Reachable target: alternate forward (tip -> root) and backward (root -> tip) passes.
        var iters = 0
        var err = simd_length(p[n - 1] - target)
        while err > tolerance && iters < maxIterations {
            iters += 1

            // Forward reaching: place end-effector at target and pull ancestors along segment lengths.
            p[n - 1] = target
            for i in stride(from: n - 2, through: 0, by: -1) {
                let dir = safeUnitDir(p[i] - p[i + 1], fallback: SIMD3<Float>(-1, 0, 0))
                p[i] = p[i + 1] + dir * lengths[i]
            }

            // Backward reaching: restore pinned root at origin and push descendants along segment lengths.
            p[0] = origin
            for i in 0..<(n - 1) {
                let dir = safeUnitDir(p[i + 1] - p[i], fallback: SIMD3<Float>(1, 0, 0))
                p[i + 1] = p[i] + dir * lengths[i]
            }

            err = simd_length(p[n - 1] - target)
            if recordHistory {
                history.append(p)
            }
            errHistory.append(err)
        }

        return FABRIKResult(
            joints: p,
            iterations: iters,
            endError: err,
            converged: err <= tolerance,
            history: history,
            errorHistory: errHistory
        )
    }
}
