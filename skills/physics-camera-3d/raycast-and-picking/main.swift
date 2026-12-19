import Foundation
import simd

var passCount = 0
var failCount = 0

func check(_ condition: @autoclosure () -> Bool, _ label: String) {
    if condition() {
        passCount += 1
        print("[PASS] \(label)")
    } else {
        failCount += 1
        print("[FAIL] \(label)")
    }
}

func makeDemoScene() -> (Camera3D, ScenePicker, SIMD2<Float>) {
    let viewport = SIMD2<Float>(320, 240)
    let camera = Camera3D(
        position: SIMD3<Float>(0.0, 2.3, 6.2),
        target: SIMD3<Float>(0.0, 1.0, 0.0),
        up: SIMD3<Float>(0, 1, 0),
        fovYRadians: 50.0 * Float.pi / 180.0,
        aspect: viewport.x / viewport.y,
        nearZ: 0.25,
        farZ: 30.0
    )

    let ground = SceneObject(
        id: 1,
        name: "ground",
        shape: .plane(Plane3D(point: SIMD3<Float>(0, 0, 0), normal: SIMD3<Float>(0, 1, 0)))
    )

    let sphere = SceneObject(
        id: 2,
        name: "sphere",
        shape: .sphere(Sphere3D(center: SIMD3<Float>(-1.65, 1.05, 0.35), radius: 0.95))
    )

    let box = SceneObject(
        id: 3,
        name: "aabb",
        shape: .aabb(AABB3D(min: SIMD3<Float>(-0.45, 0.0, -1.65), max: SIMD3<Float>(0.95, 1.85, -0.25)))
    )

    // 4-face pyramid triangle mesh positioned to the right-front
    let pApex = SIMD3<Float>(1.85, 2.15, 0.55)
    let pFL = SIMD3<Float>(1.05, 0.0, 1.35)
    let pFR = SIMD3<Float>(2.65, 0.0, 1.35)
    let pBR = SIMD3<Float>(2.65, 0.0, -0.25)
    let pBL = SIMD3<Float>(1.05, 0.0, -0.25)
    let pyramidTris = [
        Triangle3D(pFL, pFR, pApex),
        Triangle3D(pFR, pBR, pApex),
        Triangle3D(pBR, pBL, pApex),
        Triangle3D(pBL, pFL, pApex),
    ]
    let pyramid = SceneObject(
        id: 4,
        name: "pyramid",
        shape: .mesh(pyramidTris, cullBackface: false)
    )

    return (camera, ScenePicker(objects: [ground, sphere, box, pyramid]), viewport)
}

func dumpVisualData() {
    let (camera, picker, viewport) = makeDemoScene()
    let w = Int(viewport.x)
    let h = Int(viewport.y)

    // Picked pixel right on the front face of the pyramid triangle mesh
    let pickPixel = SIMD2<Float>(238.0, 118.0)
    let pickRay = camera.screenRay(pixel: pickPixel, viewport: viewport)
    let pickHit = picker.pick(ray: pickRay)

    var idRows: [[Int]] = []
    var normRows: [[Int]] = []
    idRows.reserveCapacity(h)
    normRows.reserveCapacity(h)

    let lightDir = simd_normalize(SIMD3<Float>(0.55, 0.80, 0.45))

    for y in 0..<h {
        var rowIDs: [Int] = []
        var rowRGB: [Int] = []
        rowIDs.reserveCapacity(w)
        rowRGB.reserveCapacity(w * 3)
        for x in 0..<w {
            let ray = camera.screenRay(
                pixel: SIMD2<Float>(Float(x) + 0.5, Float(y) + 0.5),
                viewport: viewport
            )
            if let hit = picker.pick(ray: ray, tMin: 1e-4, tMax: 40.0) {
                rowIDs.append(hit.objectID)
                let ndotl = max(0.0, simd_dot(hit.normal, lightDir))
                let hemi = 0.25 + 0.75 * ndotl
                let base: SIMD3<Float>
                switch hit.objectID {
                case 1:
                    let cx = Int(floor(hit.point.x))
                    let cz = Int(floor(hit.point.z))
                    let checker = ((cx + cz) & 1) == 0
                    let fade = max(0.15, 1.0 - hit.distance / 28.0)
                    base = (checker ? SIMD3<Float>(0.22, 0.26, 0.34) : SIMD3<Float>(0.14, 0.17, 0.23)) * fade
                case 2:
                    // Sphere: cyan-tinted normal shading
                    base = SIMD3<Float>(0.20, 0.78, 0.92) * 0.55 + (hit.normal * 0.5 + 0.5) * 0.45
                case 3:
                    // AABB: amber-tinted face normal shading
                    base = SIMD3<Float>(0.96, 0.66, 0.24) * 0.60 + (hit.normal * 0.5 + 0.5) * 0.40
                case 4:
                    // Pyramid triangle mesh: coral/magenta tinted normal shading
                    base = SIMD3<Float>(0.92, 0.36, 0.58) * 0.55 + (hit.normal * 0.5 + 0.5) * 0.45
                default:
                    base = SIMD3<Float>(0.8, 0.8, 0.8)
                }
                let lit = simd_clamp(base * hemi, SIMD3<Float>(repeating: 0), SIMD3<Float>(repeating: 1))
                rowRGB.append(Int(lit.x * 255.0))
                rowRGB.append(Int(lit.y * 255.0))
                rowRGB.append(Int(lit.z * 255.0))
            } else {
                rowIDs.append(0)
                let t = Float(y) / Float(h)
                let r = Int((0.06 + 0.05 * (1.0 - t)) * 255.0)
                let g = Int((0.08 + 0.07 * (1.0 - t)) * 255.0)
                let b = Int((0.14 + 0.12 * (1.0 - t)) * 255.0)
                rowRGB.append(r)
                rowRGB.append(g)
                rowRGB.append(b)
            }
        }
        idRows.append(rowIDs)
        normRows.append(rowRGB)
    }

    // Fan of horizontal rays across middle scanline for top-down frustum diagram
    var fanRays: [[String: Any]] = []
    let fanCount = 11
    for i in 0..<fanCount {
        let u = Float(i) / Float(fanCount - 1)
        let px = u * viewport.x
        let py: Float = 128.0
        let r = camera.screenRay(pixel: SIMD2<Float>(px, py), viewport: viewport)
        let hit = picker.pick(ray: r, tMin: 1e-4, tMax: 12.0)
        let endPt = hit != nil ? hit!.point : r.point(at: 10.5)
        fanRays.append([
            "ox": r.origin.x, "oz": r.origin.z,
            "ex": endPt.x, "ez": endPt.z,
            "hit": hit != nil && hit!.objectID != 1,
            "objectID": hit?.objectID ?? 0,
            "distance": hit?.distance ?? 10.5,
        ])
    }

    let pickEnd = pickHit?.point ?? pickRay.point(at: 10.0)
    let nearL = camera.unproject(ndc: SIMD3<Float>(-1, 0, 0))
    let nearR = camera.unproject(ndc: SIMD3<Float>(1, 0, 0))
    let farL = camera.unproject(ndc: SIMD3<Float>(-1, 0, 0.92))
    let farR = camera.unproject(ndc: SIMD3<Float>(1, 0, 0.92))

    let payload: [String: Any] = [
        "width": w,
        "height": h,
        "rgb": normRows,
        "ids": idRows,
        "cameraPos": [camera.position.x, camera.position.y, camera.position.z],
        "frustumXZ": [
            "nearL": [nearL.x, nearL.z],
            "nearR": [nearR.x, nearR.z],
            "farL": [farL.x, farL.z],
            "farR": [farR.x, farR.z],
        ],
        "pick": [
            "px": pickPixel.x,
            "py": pickPixel.y,
            "objectID": pickHit?.objectID ?? 0,
            "kind": pickHit?.primitiveKind ?? "none",
            "distance": pickHit?.distance ?? 0.0,
            "u": pickHit?.barycentric.x ?? 0.0,
            "v": pickHit?.barycentric.y ?? 0.0,
            "ox": pickRay.origin.x,
            "oz": pickRay.origin.z,
            "hx": pickEnd.x,
            "hy": pickEnd.y,
            "hz": pickEnd.z,
        ],
        "fanRays": fanRays,
    ]

    if let data = try? JSONSerialization.data(withJSONObject: payload, options: []),
       let text = String(data: data, encoding: .utf8) {
        print(text)
    }
}

if CommandLine.arguments.contains("--dump") {
    dumpVisualData()
    exit(0)
}

// --- Test Suite ---
let viewport = SIMD2<Float>(1280, 720)
let cam = Camera3D(
    position: SIMD3<Float>(0, 2, 8),
    target: SIMD3<Float>(0, 2, 0),
    up: SIMD3<Float>(0, 1, 0),
    fovYRadians: 60.0 * Float.pi / 180.0,
    aspect: 1280.0 / 720.0,
    nearZ: 0.1,
    farZ: 100.0
)

// 1. Center pixel shoots straight down camera forward
let centerRay = cam.screenRay(pixel: SIMD2<Float>(640, 360), viewport: viewport)
let centerErr = simd_length(centerRay.direction - cam.forward)
check(centerErr < 1e-5, String(format: "center pixel ray matches camera forward (err=%.2e)", centerErr))

// 2. Corner rays match exact FOV tangent horizontally and vertically
let topRightRay = cam.screenRay(pixel: SIMD2<Float>(1280, 0), viewport: viewport)
let tanHalfY = tan(cam.fovYRadians * 0.5)
let tanHalfX = tanHalfY * cam.aspect
let expectedCornerDir = simd_normalize(cam.forward + cam.right * tanHalfX + cam.cameraUp * tanHalfY)
let cornerErr = simd_length(topRightRay.direction - expectedCornerDir)
check(cornerErr < 1e-4, String(format: "top-right corner ray matches FOV tangent (err=%.2e)", cornerErr))

// 3. Metal [0, 1] project -> unproject round-trip matches world point at near, mid, and far depths
let testWorldPts = [
    SIMD3<Float>(0.4, 2.1, 7.2),
    SIMD3<Float>(-2.5, 1.2, 0.0),
    SIMD3<Float>(8.0, -3.0, -40.0),
]
var maxRoundTripErr: Float = 0.0
var allDepthsInMetalRange = true
for pt in testWorldPts {
    let proj = cam.project(worldPoint: pt, viewport: viewport)
    if proj.z < 0.0 || proj.z > 1.0 { allDepthsInMetalRange = false }
    let ndcX = (2.0 * proj.x / viewport.x) - 1.0
    let ndcY = 1.0 - (2.0 * proj.y / viewport.y)
    let recovered = cam.unproject(ndc: SIMD3<Float>(ndcX, ndcY, proj.z))
    maxRoundTripErr = max(maxRoundTripErr, simd_length(recovered - pt))
}
check(allDepthsInMetalRange && maxRoundTripErr < 1e-3,
      String(format: "Metal [0,1] unproject round-trip recovers world points (maxErr=%.2e m)", maxRoundTripErr))

// 4. Ray-plane hit, parallel-ray miss, and behind-origin rejection
let floorPlane = Plane3D(point: SIMD3<Float>(0, 0, 0), normal: SIMD3<Float>(0, 1, 0))
let downHit = intersectRayPlane(ray: Ray3D(origin: SIMD3<Float>(0, 4, 0), direction: SIMD3<Float>(0, -1, 0)), plane: floorPlane)
let parallelMiss = intersectRayPlane(ray: Ray3D(origin: SIMD3<Float>(0, 4, 0), direction: SIMD3<Float>(1, 0, 0)), plane: floorPlane)
let behindMiss = intersectRayPlane(ray: Ray3D(origin: SIMD3<Float>(0, 4, 0), direction: SIMD3<Float>(0, 1, 0)), plane: floorPlane)
check(downHit != nil && abs(downHit!.distance - 4.0) < 1e-5 && parallelMiss == nil && behindMiss == nil,
      "ray-plane hits downward, rejects parallel and behind-origin rays")

// 5. Ray-sphere front hit, clean miss, and inside-origin exit hit
let unitSphere = Sphere3D(center: SIMD3<Float>(0, 0, 0), radius: 2.0)
let sphereFront = intersectRaySphere(ray: Ray3D(origin: SIMD3<Float>(0, 0, 5), direction: SIMD3<Float>(0, 0, -1)), sphere: unitSphere)
let sphereMiss = intersectRaySphere(ray: Ray3D(origin: SIMD3<Float>(0, 3, 5), direction: SIMD3<Float>(0, 0, -1)), sphere: unitSphere)
let sphereInside = intersectRaySphere(ray: Ray3D(origin: SIMD3<Float>(0, 0, 0.5), direction: SIMD3<Float>(0, 0, -1)), sphere: unitSphere)
check(
    sphereFront != nil && abs(sphereFront!.distance - 3.0) < 1e-5 &&
    sphereMiss == nil &&
    sphereInside != nil && abs(sphereInside!.distance - 2.5) < 1e-5 && sphereInside!.normal.z > 0.99,
    "ray-sphere handles front hit, miss, and inside-origin exit with inward normal"
)

// 6. Ray-AABB slab hit from all 6 axis faces with exact normals
let unitBox = AABB3D(min: SIMD3<Float>(-1, -1, -1), max: SIMD3<Float>(1, 1, 1))
let axisCases: [(SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)] = [
    (SIMD3<Float>(4, 0, 0), SIMD3<Float>(-1, 0, 0), SIMD3<Float>(1, 0, 0)),
    (SIMD3<Float>(-4, 0, 0), SIMD3<Float>(1, 0, 0), SIMD3<Float>(-1, 0, 0)),
    (SIMD3<Float>(0, 4, 0), SIMD3<Float>(0, -1, 0), SIMD3<Float>(0, 1, 0)),
    (SIMD3<Float>(0, -4, 0), SIMD3<Float>(0, 1, 0), SIMD3<Float>(0, -1, 0)),
    (SIMD3<Float>(0, 0, 4), SIMD3<Float>(0, 0, -1), SIMD3<Float>(0, 0, 1)),
    (SIMD3<Float>(0, 0, -4), SIMD3<Float>(0, 0, 1), SIMD3<Float>(0, 0, -1)),
]
var all6FacesOK = true
for (orig, dir, expectedN) in axisCases {
    if let h = intersectRayAABB(ray: Ray3D(origin: orig, direction: dir), box: unitBox) {
        if abs(h.distance - 3.0) > 1e-5 || simd_length(h.normal - expectedN) > 1e-5 {
            all6FacesOK = false
        }
    } else {
        all6FacesOK = false
    }
}
check(all6FacesOK, "ray-AABB slab hits all 6 axis faces at distance 3.0 with exact normals")

// 7. Ray-AABB parallel-ray safety (zero components inside and outside slab, zero NaN)
let parallelInside = intersectRayAABB(ray: Ray3D(origin: SIMD3<Float>(0.5, 0.2, 5.0), direction: SIMD3<Float>(0, 0, -1)), box: unitBox)
let parallelOutside = intersectRayAABB(ray: Ray3D(origin: SIMD3<Float>(1.5, 0.2, 5.0), direction: SIMD3<Float>(0, 0, -1)), box: unitBox)
check(
    parallelInside != nil && !parallelInside!.distance.isNaN && abs(parallelInside!.distance - 4.0) < 1e-5 &&
    parallelOutside == nil,
    "ray-AABB handles zero-direction parallel axes safely without NaN"
)

// 8. Moller-Trumbore triangle hit, barycentric sum <= 1, and vertex reconstruction
let tri = Triangle3D(SIMD3<Float>(-1, 0, 0), SIMD3<Float>(1, 0, 0), SIMD3<Float>(0, 2, 0))
let triRay = Ray3D(origin: SIMD3<Float>(0.2, 0.6, 4.0), direction: SIMD3<Float>(0, 0, -1))
let triHit = intersectRayTriangle(ray: triRay, triangle: tri, cullBackface: true)
var baryReconErr: Float = 999.0
var baryValid = false
if let h = triHit {
    let u = h.barycentric.x
    let v = h.barycentric.y
    let w = 1.0 - u - v
    baryValid = u >= 0 && v >= 0 && (u + v) <= 1.0
    let recon = w * tri.v0 + u * tri.v1 + v * tri.v2
    baryReconErr = simd_length(recon - h.point)
}
check(triHit != nil && baryValid && baryReconErr < 1e-5 && abs(triHit!.distance - 4.0) < 1e-5,
      String(format: "Moller-Trumbore hit has valid barycentrics and exact point (err=%.2e)", baryReconErr))

// 9. Moller-Trumbore miss outside edge and backface culling toggle
let triMiss = intersectRayTriangle(ray: Ray3D(origin: SIMD3<Float>(1.2, 1.5, 4.0), direction: SIMD3<Float>(0, 0, -1)), triangle: tri, cullBackface: false)
let backRay = Ray3D(origin: SIMD3<Float>(0.0, 0.5, -4.0), direction: SIMD3<Float>(0, 0, 1))
let backCulled = intersectRayTriangle(ray: backRay, triangle: tri, cullBackface: true)
let backTwoSided = intersectRayTriangle(ray: backRay, triangle: tri, cullBackface: false)
check(triMiss == nil && backCulled == nil && backTwoSided != nil,
      "Moller-Trumbore rejects outside-edge rays and respects backface culling toggle")

// 10. Nearest-hit priority across overlapping objects in ScenePicker
let overlapPicker = ScenePicker(objects: [
    SceneObject(id: 10, name: "farBox", shape: .aabb(AABB3D(min: SIMD3<Float>(-2, -2, -9), max: SIMD3<Float>(2, 2, -7)))),
    SceneObject(id: 20, name: "nearSphere", shape: .sphere(Sphere3D(center: SIMD3<Float>(0, 0, -4), radius: 1.0))),
    SceneObject(id: 30, name: "midTri", shape: .mesh([Triangle3D(SIMD3<Float>(-2, -2, -6), SIMD3<Float>(2, -2, -6), SIMD3<Float>(0, 2, -6))], cullBackface: false)),
])
let straightZ = Ray3D(origin: SIMD3<Float>(0, 0, 0), direction: SIMD3<Float>(0, 0, -1))
let nearest = overlapPicker.pick(ray: straightZ)
check(nearest?.objectID == 20 && abs((nearest?.distance ?? 0) - 3.0) < 1e-5,
      "ScenePicker returns nearest hit (sphere at t=3.0) ahead of triangle (t=6.0) and box (t=7.0)")

// 11. Respects tMin / tMax range bounds
let skipSphere = overlapPicker.pick(ray: straightZ, tMin: 5.5, tMax: 6.5)
let skyMiss = overlapPicker.pick(ray: Ray3D(origin: SIMD3<Float>(0, 0, 0), direction: SIMD3<Float>(0, 1, 0)))
check(skipSphere?.objectID == 30 && skyMiss == nil,
      "ScenePicker enforces tMin/tMax bounds and returns nil on empty sky")

// 12. Throughput benchmark on demo scene (200k rays)
let (demoCam, demoPicker, demoVP) = makeDemoScene()
let benchRays = 200_000
var benchRng = SplitMix64(seed: 0xC0FFEE1234567890)
var benchHits = 0
let tStart = CFAbsoluteTimeGetCurrent()
for _ in 0..<benchRays {
    let px = benchRng.nextFloat01() * demoVP.x
    let py = benchRng.nextFloat01() * demoVP.y
    let ray = demoCam.screenRay(pixel: SIMD2<Float>(px, py), viewport: demoVP)
    if demoPicker.pick(ray: ray, tMin: 1e-4, tMax: 40.0) != nil {
        benchHits += 1
    }
}
let elapsedSec = CFAbsoluteTimeGetCurrent() - tStart
let nsPerRay = (elapsedSec / Double(benchRays)) * 1e9
let mRaysPerSec = (Double(benchRays) / max(elapsedSec, 1e-9)) / 1e6
check(benchHits > 0 && elapsedSec > 0,
      String(format: "benchmark 200k rays: %.1f ns/ray (%.2f M rays/s, %d hits)", nsPerRay, mRaysPerSec, benchHits))

// 13. Determinism across two seeded runs
func runSeededPicks() -> [(Int, UInt32)] {
    var rng = SplitMix64(seed: 0x12345678ABCDEF01)
    var out: [(Int, UInt32)] = []
    for _ in 0..<256 {
        let px = rng.nextFloat01() * demoVP.x
        let py = rng.nextFloat01() * demoVP.y
        let ray = demoCam.screenRay(pixel: SIMD2<Float>(px, py), viewport: demoVP)
        if let h = demoPicker.pick(ray: ray, tMin: 1e-4, tMax: 40.0) {
            out.append((h.objectID, h.distance.bitPattern))
        } else {
            out.append((0, 0))
        }
    }
    return out
}
let runA = runSeededPicks()
let runB = runSeededPicks()
let identical = runA.count == runB.count && zip(runA, runB).allSatisfy { $0.0 == $1.0 && $0.1 == $1.1 }
check(identical, "determinism: 256 seeded picks produce bit-identical IDs and distances")

if failCount > 0 {
    print("FAILED \(failCount) checks")
    exit(1)
}
print("all checks PASS (\(passCount)/\(passCount))")
