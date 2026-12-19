import Foundation
import simd

/// Local TRS transform for a skeleton joint.
public struct JointTransform: Equatable {
    public var translation: SIMD3<Float>
    public var rotation: simd_quatf
    public var scale: SIMD3<Float>

    public static let identity = JointTransform(
        translation: SIMD3<Float>(0, 0, 0),
        rotation: simd_quatf(ix: 0, iy: 0, iz: 0, r: 1),
        scale: SIMD3<Float>(1, 1, 1)
    )

    public init(
        translation: SIMD3<Float> = .zero,
        rotation: simd_quatf = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1),
        scale: SIMD3<Float> = SIMD3<Float>(1, 1, 1)
    ) {
        self.translation = translation
        self.rotation = simd_normalize(rotation)
        self.scale = scale
    }

    /// Composes T * R * S into a 4x4 column-major matrix.
    public var matrix: simd_float4x4 {
        let rMat = simd_float4x4(rotation)
        let c0 = rMat.columns.0 * scale.x
        let c1 = rMat.columns.1 * scale.y
        let c2 = rMat.columns.2 * scale.z
        let c3 = SIMD4<Float>(translation.x, translation.y, translation.z, 1.0)
        return simd_float4x4(columns: (c0, c1, c2, c3))
    }

    /// Blends two joint transforms using linear translation/scale and shortest-arc slerp.
    public static func blend(_ a: JointTransform, _ b: JointTransform, t: Float) -> JointTransform {
        let u = min(max(t, 0.0), 1.0)
        let trans = simd_mix(a.translation, b.translation, SIMD3<Float>(repeating: u))
        let scl = simd_mix(a.scale, b.scale, SIMD3<Float>(repeating: u))
        let qa = simd_normalize(a.rotation)
        var qb = simd_normalize(b.rotation)
        // Ensure shortest-arc slerp by flipping qb when q and -q lie in opposite hemispheres.
        if simd_dot(qa.vector, qb.vector) < 0.0 {
            qb = simd_quatf(vector: -qb.vector)
        }
        let rot = simd_slerp(qa, qb, u)
        return JointTransform(translation: trans, rotation: rot, scale: scl)
    }
}

/// Single joint descriptor in a topologically sorted hierarchy (parentIndex < index).
public struct Joint {
    public let name: String
    public let parentIndex: Int
    public let bindLocal: JointTransform

    public init(name: String, parentIndex: Int, bindLocal: JointTransform) {
        self.name = name
        self.parentIndex = parentIndex
        self.bindLocal = bindLocal
    }
}

/// Per-joint local pose array matching a Skeleton's joint order.
public struct SkeletonPose {
    public var locals: [JointTransform]

    public init(locals: [JointTransform]) {
        self.locals = locals
    }

    public static func blend(_ a: SkeletonPose, _ b: SkeletonPose, t: Float) -> SkeletonPose {
        precondition(a.locals.count == b.locals.count, "Pose joint counts must match")
        var out: [JointTransform] = []
        out.reserveCapacity(a.locals.count)
        for i in 0..<a.locals.count {
            out.append(JointTransform.blend(a.locals[i], b.locals[i], t: t))
        }
        return SkeletonPose(locals: out)
    }
}

/// Keyframe storing a full local pose at a timestamp in seconds.
public struct AnimationKeyframe {
    public let time: Float
    public let pose: SkeletonPose

    public init(time: Float, pose: SkeletonPose) {
        self.time = time
        self.pose = pose
    }
}

/// Keyframed clip sampled with shortest-arc quaternion slerp per joint.
public struct AnimationClip {
    public let name: String
    public let duration: Float
    public let keyframes: [AnimationKeyframe]
    public let looping: Bool

    public init(name: String, duration: Float, keyframes: [AnimationKeyframe], looping: Bool = true) {
        precondition(!keyframes.isEmpty, "Clip must have at least one keyframe")
        self.name = name
        self.duration = max(duration, 1e-5)
        self.keyframes = keyframes.sorted { $0.time < $1.time }
        self.looping = looping
    }

    public func sample(at rawTime: Float) -> SkeletonPose {
        if keyframes.count == 1 {
            return keyframes[0].pose
        }
        let t: Float
        if looping {
            let m = rawTime.truncatingRemainder(dividingBy: duration)
            t = m < 0 ? m + duration : m
        } else {
            t = min(max(rawTime, 0.0), duration)
        }

        if t <= keyframes[0].time {
            return keyframes[0].pose
        }
        for i in 0..<(keyframes.count - 1) {
            let k0 = keyframes[i]
            let k1 = keyframes[i + 1]
            if t >= k0.time && t <= k1.time {
                let span = max(k1.time - k0.time, 1e-6)
                let alpha = (t - k0.time) / span
                return SkeletonPose.blend(k0.pose, k1.pose, t: alpha)
            }
        }
        if looping {
            let last = keyframes[keyframes.count - 1]
            let first = keyframes[0]
            let span = max((duration - last.time) + first.time, 1e-6)
            let alpha = (t - last.time) / span
            return SkeletonPose.blend(last.pose, first.pose, t: alpha)
        }
        return keyframes[keyframes.count - 1].pose
    }
}

/// Hierarchical skeleton with precomputed bind-pose world and inverse-bind matrices.
public struct Skeleton {
    public let joints: [Joint]
    public let bindWorld: [simd_float4x4]
    public let inverseBind: [simd_float4x4]

    public init(joints: [Joint]) {
        for i in 0..<joints.count {
            precondition(joints[i].parentIndex < i, "Skeleton joints must be topologically sorted")
        }
        self.joints = joints
        let bindLocals = joints.map { $0.bindLocal }
        let world = Skeleton.computeWorldMatrices(joints: joints, locals: bindLocals)
        self.bindWorld = world
        self.inverseBind = world.map { simd_inverse($0) }
    }

    public var bindPose: SkeletonPose {
        SkeletonPose(locals: joints.map { $0.bindLocal })
    }

    private static func computeWorldMatrices(joints: [Joint], locals: [JointTransform]) -> [simd_float4x4] {
        var world = [simd_float4x4](repeating: matrix_identity_float4x4, count: joints.count)
        for i in 0..<joints.count {
            let localMat = locals[i].matrix
            let parent = joints[i].parentIndex
            if parent >= 0 {
                world[i] = world[parent] * localMat
            } else {
                world[i] = localMat
            }
        }
        return world
    }

    /// Evaluates world-space joint transforms via forward kinematics.
    public func evaluateWorldMatrices(pose: SkeletonPose) -> [simd_float4x4] {
        precondition(pose.locals.count == joints.count, "Pose must match skeleton joint count")
        return Skeleton.computeWorldMatrices(joints: joints, locals: pose.locals)
    }

    /// Builds skinning palette: palette[j] = worldJoint[j] * inverseBind[j].
    public func buildSkinPalette(pose: SkeletonPose) -> [simd_float4x4] {
        let world = evaluateWorldMatrices(pose: pose)
        var palette = [simd_float4x4](repeating: matrix_identity_float4x4, count: joints.count)
        for i in 0..<joints.count {
            palette[i] = world[i] * inverseBind[i]
        }
        return palette
    }

    /// Crossfades two animation clips at their respective sample times with blend alpha in [0, 1].
    public func crossfadeClips(
        clipA: AnimationClip,
        timeA: Float,
        clipB: AnimationClip,
        timeB: Float,
        alpha: Float
    ) -> SkeletonPose {
        let poseA = clipA.sample(at: timeA)
        let poseB = clipB.sample(at: timeB)
        return SkeletonPose.blend(poseA, poseB, t: alpha)
    }
}

/// Vertex bound to up to 4 influencing joints.
public struct SkinnedVertex {
    public var position: SIMD3<Float>
    public var normal: SIMD3<Float>
    public var jointIndices: SIMD4<UInt16>
    public var weights: SIMD4<Float>

    public init(
        position: SIMD3<Float>,
        normal: SIMD3<Float>,
        jointIndices: SIMD4<UInt16>,
        weights: SIMD4<Float>
    ) {
        self.position = position
        self.normal = simd_normalize(normal)
        self.jointIndices = jointIndices
        self.weights = weights
    }

    /// Returns clamped, normalized 4-bone weights summing to 1.0 (fallback to first bone if sum ~ 0).
    public func normalizedWeights() -> SIMD4<Float> {
        let w = simd_max(weights, SIMD4<Float>(repeating: 0.0))
        let sum = w.x + w.y + w.z + w.w
        if sum <= 1e-6 {
            return SIMD4<Float>(1.0, 0.0, 0.0, 0.0)
        }
        return w / sum
    }
}

/// Deformed vertex output after Linear Blend Skinning.
public struct DeformedVertex {
    public var position: SIMD3<Float>
    public var normal: SIMD3<Float>

    public init(position: SIMD3<Float>, normal: SIMD3<Float>) {
        self.position = position
        self.normal = normal
    }
}

/// CPU 4-bone Linear Blend Skinning (LBS) deformer.
public enum LBSDeformer {
    /// Deforms a single vertex with normalized 4-bone weights and inverse-transpose normal transform.
    @inline(__always)
    public static func deformVertex(_ v: SkinnedVertex, palette: [simd_float4x4]) -> DeformedVertex {
        let w = v.normalizedWeights()
        let m0 = palette[Int(v.jointIndices.x)]
        let m1 = palette[Int(v.jointIndices.y)]
        let m2 = palette[Int(v.jointIndices.z)]
        let m3 = palette[Int(v.jointIndices.w)]

        let c0 = m0.columns.0 * w.x + m1.columns.0 * w.y + m2.columns.0 * w.z + m3.columns.0 * w.w
        let c1 = m0.columns.1 * w.x + m1.columns.1 * w.y + m2.columns.1 * w.z + m3.columns.1 * w.w
        let c2 = m0.columns.2 * w.x + m1.columns.2 * w.y + m2.columns.2 * w.z + m3.columns.2 * w.w
        let c3 = m0.columns.3 * w.x + m1.columns.3 * w.y + m2.columns.3 * w.z + m3.columns.3 * w.w
        let skin = simd_float4x4(columns: (c0, c1, c2, c3))

        let p4 = skin * SIMD4<Float>(v.position.x, v.position.y, v.position.z, 1.0)
        let upper = simd_float3x3(columns: (
            SIMD3<Float>(c0.x, c0.y, c0.z),
            SIMD3<Float>(c1.x, c1.y, c1.z),
            SIMD3<Float>(c2.x, c2.y, c2.z)
        ))

        let det = simd_determinant(upper)
        let transformedNormal: SIMD3<Float>
        if abs(det) > 1e-6 {
            let normalMat = simd_transpose(simd_inverse(upper))
            transformedNormal = normalMat * v.normal
        } else {
            transformedNormal = upper * v.normal
        }
        let nLen = simd_length(transformedNormal)
        let finalNormal = nLen > 1e-6 ? (transformedNormal / nLen) : v.normal
        return DeformedVertex(position: SIMD3<Float>(p4.x, p4.y, p4.z), normal: finalNormal)
    }

    /// Deforms an entire mesh buffer into an output array.
    public static func deformMesh(
        _ vertices: [SkinnedVertex],
        palette: [simd_float4x4],
        into output: inout [DeformedVertex]
    ) {
        if output.count != vertices.count {
            output = [DeformedVertex](
                repeating: DeformedVertex(position: .zero, normal: SIMD3<Float>(0, 1, 0)),
                count: vertices.count
            )
        }
        for i in 0..<vertices.count {
            output[i] = deformVertex(vertices[i], palette: palette)
        }
    }
}
