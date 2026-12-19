import Foundation
import simd

/// A 3D ray defined by an origin and a unit-length direction vector.
public struct Ray3D {
    public var origin: SIMD3<Float>
    public var direction: SIMD3<Float>

    public init(origin: SIMD3<Float>, direction: SIMD3<Float>) {
        self.origin = origin
        let len = simd_length(direction)
        self.direction = len > 1e-8 ? (direction / len) : SIMD3<Float>(0, 0, -1)
    }

    public func point(at t: Float) -> SIMD3<Float> {
        origin + direction * t
    }
}

/// Right-handed perspective camera using Metal NDC depth in [0, 1] and top-left screen coordinates.
public struct Camera3D {
    public var position: SIMD3<Float>
    public var target: SIMD3<Float>
    public var up: SIMD3<Float>
    public var fovYRadians: Float
    public var aspect: Float
    public var nearZ: Float
    public var farZ: Float

    public init(
        position: SIMD3<Float>,
        target: SIMD3<Float>,
        up: SIMD3<Float> = SIMD3<Float>(0, 1, 0),
        fovYRadians: Float = Float.pi / 3.0,
        aspect: Float = 4.0 / 3.0,
        nearZ: Float = 0.1,
        farZ: Float = 100.0
    ) {
        self.position = position
        self.target = target
        self.up = up
        self.fovYRadians = fovYRadians
        self.aspect = aspect
        self.nearZ = nearZ
        self.farZ = farZ
    }

    public var forward: SIMD3<Float> {
        simd_normalize(target - position)
    }

    public var right: SIMD3<Float> {
        simd_normalize(simd_cross(forward, up))
    }

    public var cameraUp: SIMD3<Float> {
        simd_cross(right, forward)
    }

    /// Right-handed lookAt view matrix (camera looks down -Z in view space).
    public func viewMatrix() -> simd_float4x4 {
        let f = forward
        let s = right
        let u = simd_cross(s, f)
        let col0 = SIMD4<Float>(s.x, u.x, -f.x, 0)
        let col1 = SIMD4<Float>(s.y, u.y, -f.y, 0)
        let col2 = SIMD4<Float>(s.z, u.z, -f.z, 0)
        let col3 = SIMD4<Float>(-simd_dot(s, position), -simd_dot(u, position), simd_dot(f, position), 1)
        return simd_float4x4(columns: (col0, col1, col2, col3))
    }

    /// Right-handed Metal perspective matrix mapping view z in [-nearZ, -farZ] to NDC z in [0, 1].
    public func projectionMatrixMetal() -> simd_float4x4 {
        let ys = 1.0 / tan(fovYRadians * 0.5)
        let xs = ys / aspect
        let zs = farZ / (nearZ - farZ)
        let col0 = SIMD4<Float>(xs, 0, 0, 0)
        let col1 = SIMD4<Float>(0, ys, 0, 0)
        let col2 = SIMD4<Float>(0, 0, zs, -1)
        let col3 = SIMD4<Float>(0, 0, zs * nearZ, 0)
        return simd_float4x4(columns: (col0, col1, col2, col3))
    }

    public func viewProjectionMatrix() -> simd_float4x4 {
        projectionMatrixMetal() * viewMatrix()
    }

    /// Projects a world-space point into top-left pixel coordinates (x, y) and Metal NDC depth z in [0, 1].
    public func project(worldPoint: SIMD3<Float>, viewport: SIMD2<Float>) -> SIMD3<Float> {
        let clip = viewProjectionMatrix() * SIMD4<Float>(worldPoint, 1.0)
        let invW = 1.0 / clip.w
        let ndc = SIMD3<Float>(clip.x * invW, clip.y * invW, clip.z * invW)
        let px = (ndc.x + 1.0) * 0.5 * viewport.x
        let py = (1.0 - ndc.y) * 0.5 * viewport.y
        return SIMD3<Float>(px, py, ndc.z)
    }

    /// Unprojects a Metal NDC point (x in [-1, 1], y in [-1, 1], z in [0, 1]) back into world space.
    public func unproject(ndc: SIMD3<Float>) -> SIMD3<Float> {
        let invVP = simd_inverse(viewProjectionMatrix())
        let worldH = invVP * SIMD4<Float>(ndc.x, ndc.y, ndc.z, 1.0)
        return SIMD3<Float>(worldH.x, worldH.y, worldH.z) / worldH.w
    }

    /// Builds a world-space picking ray from top-left screen coordinates (pixelX, pixelY).
    /// Origin sits on the near plane (ndcZ = 0) so t >= 0 automatically excludes points behind nearZ.
    public func screenRay(pixel: SIMD2<Float>, viewport: SIMD2<Float>) -> Ray3D {
        let ndcX = (2.0 * pixel.x / viewport.x) - 1.0
        let ndcY = 1.0 - (2.0 * pixel.y / viewport.y)
        let invVP = simd_inverse(viewProjectionMatrix())

        let nearH = invVP * SIMD4<Float>(ndcX, ndcY, 0.0, 1.0)
        let farH = invVP * SIMD4<Float>(ndcX, ndcY, 1.0, 1.0)
        let nearWorld = SIMD3<Float>(nearH.x, nearH.y, nearH.z) / nearH.w
        let farWorld = SIMD3<Float>(farH.x, farH.y, farH.z) / farH.w

        return Ray3D(origin: nearWorld, direction: farWorld - nearWorld)
    }
}

public struct Plane3D {
    public var point: SIMD3<Float>
    public var normal: SIMD3<Float>

    public init(point: SIMD3<Float>, normal: SIMD3<Float>) {
        self.point = point
        self.normal = simd_normalize(normal)
    }
}

public struct Sphere3D {
    public var center: SIMD3<Float>
    public var radius: Float

    public init(center: SIMD3<Float>, radius: Float) {
        self.center = center
        self.radius = radius
    }
}

public struct AABB3D {
    public var min: SIMD3<Float>
    public var max: SIMD3<Float>

    public init(min: SIMD3<Float>, max: SIMD3<Float>) {
        self.min = min
        self.max = max
    }
}

public struct Triangle3D {
    public var v0: SIMD3<Float>
    public var v1: SIMD3<Float>
    public var v2: SIMD3<Float>

    public init(_ v0: SIMD3<Float>, _ v1: SIMD3<Float>, _ v2: SIMD3<Float>) {
        self.v0 = v0
        self.v1 = v1
        self.v2 = v2
    }
}

public struct RayHit {
    public var objectID: Int
    public var distance: Float
    public var point: SIMD3<Float>
    public var normal: SIMD3<Float>
    public var barycentric: SIMD2<Float>
    public var primitiveKind: String

    public init(
        objectID: Int = 0,
        distance: Float,
        point: SIMD3<Float>,
        normal: SIMD3<Float>,
        barycentric: SIMD2<Float> = .zero,
        primitiveKind: String
    ) {
        self.objectID = objectID
        self.distance = distance
        self.point = point
        self.normal = normal
        self.barycentric = barycentric
        self.primitiveKind = primitiveKind
    }
}

/// Ray-plane intersection. Rejects rays nearly parallel to the plane.
public func intersectRayPlane(
    ray: Ray3D,
    plane: Plane3D,
    tMin: Float = 1e-4,
    tMax: Float = .greatestFiniteMagnitude,
    objectID: Int = 0
) -> RayHit? {
    let denom = simd_dot(plane.normal, ray.direction)
    if abs(denom) < 1e-6 {
        return nil
    }
    let t = simd_dot(plane.point - ray.origin, plane.normal) / denom
    if t < tMin || t > tMax {
        return nil
    }
    let n = denom < 0 ? plane.normal : -plane.normal
    return RayHit(
        objectID: objectID,
        distance: t,
        point: ray.point(at: t),
        normal: n,
        barycentric: .zero,
        primitiveKind: "plane"
    )
}

/// Analytic ray-sphere intersection. Handles origins inside the sphere by returning the exit hit.
public func intersectRaySphere(
    ray: Ray3D,
    sphere: Sphere3D,
    tMin: Float = 1e-4,
    tMax: Float = .greatestFiniteMagnitude,
    objectID: Int = 0
) -> RayHit? {
    let oc = ray.origin - sphere.center
    let b = simd_dot(oc, ray.direction)
    let c = simd_dot(oc, oc) - sphere.radius * sphere.radius
    let disc = b * b - c
    if disc < 0 {
        return nil
    }
    let sqrtDisc = sqrt(disc)
    let t0 = -b - sqrtDisc
    let t1 = -b + sqrtDisc

    let t: Float
    let inside: Bool
    if t0 >= tMin && t0 <= tMax {
        t = t0
        inside = false
    } else if t1 >= tMin && t1 <= tMax {
        t = t1
        inside = true
    } else {
        return nil
    }

    let hitPoint = ray.point(at: t)
    var normal = (hitPoint - sphere.center) / max(sphere.radius, 1e-6)
    if inside {
        normal = -normal
    }
    return RayHit(
        objectID: objectID,
        distance: t,
        point: hitPoint,
        normal: simd_normalize(normal),
        barycentric: .zero,
        primitiveKind: "sphere"
    )
}

/// Slab-method ray-AABB intersection with safe handling for rays parallel to any slab axis.
public func intersectRayAABB(
    ray: Ray3D,
    box: AABB3D,
    tMin: Float = 1e-4,
    tMax: Float = .greatestFiniteMagnitude,
    objectID: Int = 0
) -> RayHit? {
    var tEnter = tMin
    var tExit = tMax
    var hitNormal = SIMD3<Float>(0, 0, 0)
    var exitNormal = SIMD3<Float>(0, 0, 0)
    var entered = false

    for axis in 0..<3 {
        let dir = ray.direction[axis]
        let orig = ray.origin[axis]
        let bMin = box.min[axis]
        let bMax = box.max[axis]

        if abs(dir) < 1e-8 {
            if orig < bMin || orig > bMax {
                return nil
            }
            continue
        }

        let invD = 1.0 / dir
        var t0 = (bMin - orig) * invD
        var t1 = (bMax - orig) * invD
        var nEnter = SIMD3<Float>(0, 0, 0)
        var nExit = SIMD3<Float>(0, 0, 0)
        nEnter[axis] = -1.0
        nExit[axis] = 1.0

        if t0 > t1 {
            swap(&t0, &t1)
            swap(&nEnter, &nExit)
        }

        if t0 > tEnter {
            tEnter = t0
            hitNormal = nEnter
            entered = true
        }
        if t1 < tExit {
            tExit = t1
            exitNormal = nExit
        }
        if tEnter > tExit {
            return nil
        }
    }

    let t: Float
    let normal: SIMD3<Float>
    if entered && tEnter >= tMin && tEnter <= tMax {
        t = tEnter
        normal = hitNormal
    } else if tExit >= tMin && tExit <= tMax {
        t = tExit
        normal = -exitNormal
    } else {
        return nil
    }

    return RayHit(
        objectID: objectID,
        distance: t,
        point: ray.point(at: t),
        normal: normal,
        barycentric: .zero,
        primitiveKind: "aabb"
    )
}

/// Moller-Trumbore ray-triangle intersection returning barycentric (u, v) and geometric normal.
public func intersectRayTriangle(
    ray: Ray3D,
    triangle: Triangle3D,
    cullBackface: Bool = false,
    tMin: Float = 1e-4,
    tMax: Float = .greatestFiniteMagnitude,
    objectID: Int = 0
) -> RayHit? {
    let eps: Float = 1e-7
    let edge1 = triangle.v1 - triangle.v0
    let edge2 = triangle.v2 - triangle.v0
    let pvec = simd_cross(ray.direction, edge2)
    let det = simd_dot(edge1, pvec)

    if cullBackface {
        if det < eps { return nil }
    } else {
        if abs(det) < eps { return nil }
    }

    let invDet = 1.0 / det
    let tvec = ray.origin - triangle.v0
    let u = simd_dot(tvec, pvec) * invDet
    if u < 0.0 || u > 1.0 {
        return nil
    }

    let qvec = simd_cross(tvec, edge1)
    let v = simd_dot(ray.direction, qvec) * invDet
    if v < 0.0 || (u + v) > 1.0 {
        return nil
    }

    let t = simd_dot(edge2, qvec) * invDet
    if t < tMin || t > tMax {
        return nil
    }

    var n = simd_normalize(simd_cross(edge1, edge2))
    if simd_dot(n, ray.direction) > 0 {
        n = -n
    }

    return RayHit(
        objectID: objectID,
        distance: t,
        point: ray.point(at: t),
        normal: n,
        barycentric: SIMD2<Float>(u, v),
        primitiveKind: "triangle"
    )
}

public enum PickableShape {
    case plane(Plane3D)
    case sphere(Sphere3D)
    case aabb(AABB3D)
    case mesh([Triangle3D], cullBackface: Bool)
}

public struct SceneObject {
    public var id: Int
    public var name: String
    public var shape: PickableShape

    public init(id: Int, name: String, shape: PickableShape) {
        self.id = id
        self.name = name
        self.shape = shape
    }
}

/// Nearest-hit raycaster across heterogeneous 3D primitives.
public struct ScenePicker {
    public var objects: [SceneObject]

    public init(objects: [SceneObject]) {
        self.objects = objects
    }

    public func pick(
        ray: Ray3D,
        tMin: Float = 1e-4,
        tMax: Float = .greatestFiniteMagnitude
    ) -> RayHit? {
        var best: RayHit? = nil
        var closestT = tMax

        for obj in objects {
            switch obj.shape {
            case .plane(let p):
                if let hit = intersectRayPlane(ray: ray, plane: p, tMin: tMin, tMax: closestT, objectID: obj.id) {
                    closestT = hit.distance
                    best = hit
                }
            case .sphere(let s):
                if let hit = intersectRaySphere(ray: ray, sphere: s, tMin: tMin, tMax: closestT, objectID: obj.id) {
                    closestT = hit.distance
                    best = hit
                }
            case .aabb(let b):
                if let hit = intersectRayAABB(ray: ray, box: b, tMin: tMin, tMax: closestT, objectID: obj.id) {
                    closestT = hit.distance
                    best = hit
                }
            case .mesh(let tris, let cull):
                for tri in tris {
                    if let hit = intersectRayTriangle(
                        ray: ray,
                        triangle: tri,
                        cullBackface: cull,
                        tMin: tMin,
                        tMax: closestT,
                        objectID: obj.id
                    ) {
                        closestT = hit.distance
                        best = hit
                    }
                }
            }
        }
        return best
    }
}

/// Deterministic SplitMix64 PRNG for repeatable raycast benchmarks and checks.
public struct SplitMix64 {
    private var state: UInt64

    public init(seed: UInt64) {
        self.state = seed
    }

    public mutating func nextUInt64() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }

    public mutating func nextFloat01() -> Float {
        Float(nextUInt64() >> 40) / Float(1 << 24)
    }
}
