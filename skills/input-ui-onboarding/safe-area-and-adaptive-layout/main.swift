import Foundation

var passedChecks = 0
var failedChecks = 0

func check(_ condition: Bool, _ message: String) {
    if condition {
        passedChecks += 1
        print("[PASS] \(message)")
    } else {
        failedChecks += 1
        print("[FAIL] \(message)")
    }
}

func approx(_ a: Double, _ b: Double, eps: Double = 1e-4) -> Bool {
    abs(a - b) <= eps
}

func sampleHUDSpecs(compactPortrait: Bool) -> [HUDElementSpec] {
    if compactPortrait {
        return [
            HUDElementSpec(id: "HP", anchor: .topLeft, size: Size2D(width: 120, height: 34), padding: Size2D(width: 10, height: 10), isInteractive: false),
            HUDElementSpec(id: "Pause", anchor: .topRight, size: Size2D(width: 48, height: 48), padding: Size2D(width: 10, height: 10), isInteractive: true),
            HUDElementSpec(id: "Score", anchor: .topCenter, size: Size2D(width: 90, height: 30), padding: Size2D(width: 8, height: 12), isInteractive: false),
            HUDElementSpec(id: "Stick", anchor: .bottomLeft, size: Size2D(width: 112, height: 112), padding: Size2D(width: 14, height: 14), isInteractive: true),
            HUDElementSpec(id: "Fire", anchor: .bottomRight, size: Size2D(width: 72, height: 72), padding: Size2D(width: 16, height: 16), isInteractive: true)
        ]
    } else {
        return [
            HUDElementSpec(id: "HP", anchor: .topLeft, size: Size2D(width: 150, height: 36), padding: Size2D(width: 12, height: 12), isInteractive: false),
            HUDElementSpec(id: "Score", anchor: .topCenter, size: Size2D(width: 110, height: 32), padding: Size2D(width: 8, height: 12), isInteractive: false),
            HUDElementSpec(id: "Pause", anchor: .topRight, size: Size2D(width: 48, height: 48), padding: Size2D(width: 12, height: 12), isInteractive: true),
            HUDElementSpec(id: "Stick", anchor: .bottomLeft, size: Size2D(width: 120, height: 120), padding: Size2D(width: 14, height: 14), isInteractive: true),
            HUDElementSpec(id: "ActionBar", anchor: .bottomCenter, size: Size2D(width: 180, height: 48), padding: Size2D(width: 8, height: 12), isInteractive: true),
            HUDElementSpec(id: "Fire", anchor: .bottomRight, size: Size2D(width: 76, height: 76), padding: Size2D(width: 16, height: 16), isInteractive: true)
        ]
    }
}

func dumpDataForPlot() {
    let devices: [(DeviceProfile, Bool, String)] = [
        (.iphone195Portrait, true, "portrait_island"),
        (.iphone195LandscapeLeft, false, "landscape_island"),
        (.ipad4x3Landscape, false, "ipad_4x3")
    ]
    var outDevices: [[String: Any]] = []
    for (dev, isPort, kind) in devices {
        let safe = AdaptiveLayoutEngine.safeRect(screen: dev.screenSize, insets: dev.safeInsets)
        let placed = AdaptiveLayoutEngine.placeHUD(specs: sampleHUDSpecs(compactPortrait: isPort), in: safe)
        let hudArr: [[String: Any]] = placed.map { el in
            [
                "id": el.id,
                "x": el.frame.x,
                "y": el.frame.y,
                "w": el.frame.width,
                "h": el.frame.height,
                "interactive": el.isInteractive
            ]
        }
        outDevices.append([
            "name": dev.name,
            "kind": kind,
            "screen": ["w": dev.screenSize.width, "h": dev.screenSize.height],
            "insets": [
                "top": dev.safeInsets.top,
                "left": dev.safeInsets.left,
                "bottom": dev.safeInsets.bottom,
                "right": dev.safeInsets.right
            ],
            "safe": ["x": safe.x, "y": safe.y, "w": safe.width, "h": safe.height],
            "hud": hudArr
        ])
    }
    let payload: [String: Any] = ["devices": outDevices]
    if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
       let str = String(data: data, encoding: .utf8) {
        print(str)
    }
}

if CommandLine.arguments.contains("--dump") {
    dumpDataForPlot()
    exit(0)
}

// 1. Safe rect shrinks strictly by insets
do {
    let dev = DeviceProfile.iphone195Portrait
    let safe = AdaptiveLayoutEngine.safeRect(screen: dev.screenSize, insets: dev.safeInsets)
    check(approx(safe.x, 0) && approx(safe.y, 59) &&
          approx(safe.width, 393) && approx(safe.height, 852 - 59 - 34),
          String(format: "Safe rect shrinks strictly by insets (393x852 -> %.0fx%.0f at y=%.0f)", safe.width, safe.height, safe.y))
}

// 2. All 9 anchored HUD panels stay inside safe rect across SE, 19.5:9 portrait, 19.5:9 landscape, 4:3 iPad
do {
    let allAnchors = HUDAnchor.allCases.map { anchor in
        HUDElementSpec(id: anchor.rawValue, anchor: anchor, size: Size2D(width: 48, height: 48), padding: Size2D(width: 6, height: 6), isInteractive: true)
    }
    let profiles: [DeviceProfile] = [
        .iphoneSEPortrait,
        .iphone195Portrait,
        .iphone195LandscapeLeft,
        .ipad4x3Landscape
    ]
    var allInside = true
    var zeroOverlaps = true
    for prof in profiles {
        let safe = AdaptiveLayoutEngine.safeRect(screen: prof.screenSize, insets: prof.safeInsets)
        let placed = AdaptiveLayoutEngine.placeHUD(specs: allAnchors, in: safe)
        for el in placed where !safe.contains(el.frame) {
            allInside = false
        }
        if !AdaptiveLayoutEngine.detectOverlaps(placed).isEmpty {
            zeroOverlaps = false
        }
    }
    check(allInside && zeroOverlaps, "All 9 anchored HUD panels stay inside safe rect with 0 overlaps across 4 device classes")
}

// 3. Landscape notch flip (left vs right) shifts safe rect cleanly and clears island cutout
do {
    let leftDev = DeviceProfile.iphone195LandscapeLeft
    let rightDev = DeviceProfile.iphone195LandscapeRight
    let safeL = AdaptiveLayoutEngine.safeRect(screen: leftDev.screenSize, insets: leftDev.safeInsets)
    let safeR = AdaptiveLayoutEngine.safeRect(screen: rightDev.screenSize, insets: rightDev.safeInsets)
    let flipped = leftDev.safeInsets.flippedHorizontally()

    let spec = [
        HUDElementSpec(id: "L", anchor: .middleLeft, size: Size2D(width: 50, height: 50), padding: Size2D(width: 8, height: 0), isInteractive: true),
        HUDElementSpec(id: "R", anchor: .middleRight, size: Size2D(width: 50, height: 50), padding: Size2D(width: 8, height: 0), isInteractive: true)
    ]
    let placedL = AdaptiveLayoutEngine.placeHUD(specs: spec, in: safeL)
    let placedR = AdaptiveLayoutEngine.placeHUD(specs: spec, in: safeR)

    check(flipped == rightDev.safeInsets &&
          approx(safeL.width, safeR.width) &&
          approx(placedL[0].frame.minX, 59 + 8) &&
          approx(placedR[1].frame.maxX, 852 - 59 - 8),
          "Landscape notch flip shifts safe rect symmetrically and keeps HUD clear of island")
}

// 4. Aspect-fit preserves exact design aspect ratio (16:9) with non-negative bars covering full screen
do {
    let targetAspect = 16.0 / 9.0
    let fitWide = AdaptiveLayoutEngine.aspectFitViewport(screen: DeviceProfile.iphone195LandscapeLeft.screenSize, designAspect: targetAspect)
    let fitTall = AdaptiveLayoutEngine.aspectFitViewport(screen: DeviceProfile.ipad4x3Landscape.screenSize, designAspect: targetAspect)

    let wideArea = fitWide.viewport.area + fitWide.letterboxBars.reduce(0) { $0 + $1.area }
    let tallArea = fitTall.viewport.area + fitTall.letterboxBars.reduce(0) { $0 + $1.area }

    check(approx(fitWide.viewport.width / fitWide.viewport.height, targetAspect, eps: 1e-5) &&
          approx(fitTall.viewport.width / fitTall.viewport.height, targetAspect, eps: 1e-5) &&
          approx(wideArea, 852.0 * 393.0, eps: 1e-3) &&
          approx(tallArea, 1024.0 * 768.0, eps: 1e-3) &&
          fitWide.letterboxBars.count == 2 && fitTall.letterboxBars.count == 2,
          String(format: "Aspect-fit 16:9 preserves aspect (pillarbox bar=%.1f pt on 19.5:9, letterbox bar=%.1f pt on 4:3)",
                 fitWide.letterboxBars[0].width, fitTall.letterboxBars[0].height))
}

// 5. Aspect-fill covers 100% of screen without gaps and preserves exact aspect ratio
do {
    let targetAspect = 16.0 / 9.0
    let screenWide = DeviceProfile.iphone195LandscapeLeft.screenSize
    let fillWide = AdaptiveLayoutEngine.aspectFillViewport(screen: screenWide, designAspect: targetAspect)
    let screenRect = Rect2D(x: 0, y: 0, width: screenWide.width, height: screenWide.height)

    check(fillWide.viewport.contains(screenRect) &&
          approx(fillWide.viewport.width / fillWide.viewport.height, targetAspect, eps: 1e-5) &&
          fillWide.croppedMargins.height > 40.0 && approx(fillWide.croppedMargins.width, 0.0),
          String(format: "Aspect-fill covers full 852x393 screen without gaps (crops %.1f pt top/bottom)", fillWide.croppedMargins.height))
}

// 6. Hybrid FOV adaptation preserves horizontal width on narrow screens and avoids vertical crop on wide screens
do {
    let refAspect = 16.0 / 9.0
    let refVFOV = 60.0
    let refFOV = AdaptiveLayoutEngine.adaptedFOV(referenceVerticalFOVDeg: refVFOV, referenceAspect: refAspect, actualAspect: refAspect, mode: .hybridMinHorizontal)
    let ipadFOV = AdaptiveLayoutEngine.adaptedFOV(referenceVerticalFOVDeg: refVFOV, referenceAspect: refAspect, actualAspect: 4.0 / 3.0, mode: .hybridMinHorizontal)
    let wideFOV = AdaptiveLayoutEngine.adaptedFOV(referenceVerticalFOVDeg: refVFOV, referenceAspect: refAspect, actualAspect: 852.0 / 393.0, mode: .hybridMinHorizontal)

    check(approx(ipadFOV.horizontalDeg, refFOV.horizontalDeg, eps: 1e-4) &&
          ipadFOV.verticalDeg > refVFOV &&
          approx(wideFOV.verticalDeg, refVFOV, eps: 1e-4) &&
          wideFOV.horizontalDeg > refFOV.horizontalDeg,
          String(format: "Hybrid FOV: 16:9=(%.1fV/%.1fH), 4:3=(%.1fV/%.1fH), 19.5:9=(%.1fV/%.1fH)",
                 refFOV.verticalDeg, refFOV.horizontalDeg,
                 ipadFOV.verticalDeg, ipadFOV.horizontalDeg,
                 wideFOV.verticalDeg, wideFOV.horizontalDeg))
}

// 7. Fixed-vertical FOV increases horizontal FOV monotonically with aspect ratio
do {
    let f43 = AdaptiveLayoutEngine.adaptedFOV(referenceVerticalFOVDeg: 60.0, referenceAspect: 16.0 / 9.0, actualAspect: 4.0 / 3.0, mode: .fixedVertical)
    let f169 = AdaptiveLayoutEngine.adaptedFOV(referenceVerticalFOVDeg: 60.0, referenceAspect: 16.0 / 9.0, actualAspect: 16.0 / 9.0, mode: .fixedVertical)
    let f195 = AdaptiveLayoutEngine.adaptedFOV(referenceVerticalFOVDeg: 60.0, referenceAspect: 16.0 / 9.0, actualAspect: 852.0 / 393.0, mode: .fixedVertical)
    check(f43.horizontalDeg < f169.horizontalDeg && f169.horizontalDeg < f195.horizontalDeg &&
          approx(f43.verticalDeg, 60.0) && approx(f195.verticalDeg, 60.0),
          "Fixed-vertical (Hor+) increases horizontal FOV monotonically from 4:3 to 19.5:9")
}

// 8. 44pt tap-target checker catches undersized interactive buttons and ignores non-interactive labels
do {
    let safe = AdaptiveLayoutEngine.safeRect(screen: DeviceProfile.iphone195Portrait.screenSize, insets: DeviceProfile.iphone195Portrait.safeInsets)
    let specs = [
        HUDElementSpec(id: "LabelSmall", anchor: .topLeft, size: Size2D(width: 80, height: 22), isInteractive: false),
        HUDElementSpec(id: "GoodBtn", anchor: .topRight, size: Size2D(width: 48, height: 44), isInteractive: true),
        HUDElementSpec(id: "TinyBtn", anchor: .bottomRight, size: Size2D(width: 36, height: 44), isInteractive: true)
    ]
    let placed = AdaptiveLayoutEngine.placeHUD(specs: specs, in: safe)
    let violations = AdaptiveLayoutEngine.validateHitTargets(placed, minimumPt: 44.0)
    check(violations.count == 1 && violations[0].elementID == "TinyBtn",
          "44pt tap-target validator flags 36x44 interactive button and ignores 80x22 static label")
}

// 9. HUD overlap detector catches colliding bars and passes clean layout
do {
    let safe = AdaptiveLayoutEngine.safeRect(screen: DeviceProfile.iphone195Portrait.screenSize, insets: DeviceProfile.iphone195Portrait.safeInsets)
    let clean = AdaptiveLayoutEngine.placeHUD(specs: sampleHUDSpecs(compactPortrait: true), in: safe)
    let cleanOverlaps = AdaptiveLayoutEngine.detectOverlaps(clean)

    let colliding = AdaptiveLayoutEngine.placeHUD(specs: [
        HUDElementSpec(id: "LeftBar", anchor: .topLeft, size: Size2D(width: 240, height: 40), padding: Size2D(width: 8, height: 8)),
        HUDElementSpec(id: "RightBar", anchor: .topRight, size: Size2D(width: 200, height: 40), padding: Size2D(width: 8, height: 8))
    ], in: safe)
    let badOverlaps = AdaptiveLayoutEngine.detectOverlaps(colliding)
    let expectedOverlapW = (240.0 + 8.0) - (393.0 - 8.0 - 200.0) // 248 - 185 = 63 pt

    check(cleanOverlaps.isEmpty && badOverlaps.count == 1 && approx(badOverlaps[0].intersection.width, expectedOverlapW, eps: 1e-4),
          String(format: "Overlap detector reports 0 on clean HUD and catches %.1f pt collision on narrow portrait", expectedOverlapW))
}

// 10. Extreme insets clamp safely to zero-size rect without negative dimensions
do {
    let safe = AdaptiveLayoutEngine.safeRect(
        screen: Size2D(width: 100, height: 100),
        insets: EdgeInsets(top: 80, left: 70, bottom: 80, right: 70)
    )
    check(safe.width == 0 && safe.height == 0 && safe.x == 70 && safe.y == 80,
          "Oversized insets clamp safe rect width/height cleanly to 0 without negative values")
}

// 11. Center anchor lands on exact safe-rect midpoint despite asymmetric landscape notch
do {
    let dev = DeviceProfile.iphone195LandscapeLeft
    let safe = AdaptiveLayoutEngine.safeRect(screen: dev.screenSize, insets: dev.safeInsets)
    let placed = AdaptiveLayoutEngine.placeHUD(
        specs: [HUDElementSpec(id: "Reticle", anchor: .center, size: Size2D(width: 44, height: 44))],
        in: safe
    )
    check(approx(placed[0].frame.midX, safe.midX) && approx(placed[0].frame.midY, safe.midY) &&
          !approx(safe.midX, dev.screenSize.width * 0.5),
          String(format: "Center anchor aligns to safe midpoint (%.1f) rather than raw screen midpoint (%.1f)",
                 safe.midX, dev.screenSize.width * 0.5))
}

// 12. Determinism and throughput benchmark
do {
    let specs = sampleHUDSpecs(compactPortrait: false)
    let dev = DeviceProfile.iphone195LandscapeLeft
    let safe = AdaptiveLayoutEngine.safeRect(screen: dev.screenSize, insets: dev.safeInsets)

    let run1 = AdaptiveLayoutEngine.placeHUD(specs: specs, in: safe)
    let run2 = AdaptiveLayoutEngine.placeHUD(specs: specs, in: safe)

    let iters = 100_000
    let t0 = Date().timeIntervalSinceReferenceDate
    var sink = 0.0
    for _ in 0..<iters {
        let s = AdaptiveLayoutEngine.safeRect(screen: dev.screenSize, insets: dev.safeInsets)
        let placed = AdaptiveLayoutEngine.placeHUD(specs: specs, in: s)
        sink += placed[0].frame.x + placed[5].frame.maxX
    }
    let elapsed = max(1e-6, Date().timeIntervalSinceReferenceDate - t0)
    let layoutsPerSec = Double(iters) / elapsed
    print(String(format: "[BENCH] 6-element HUD layout: %.2fM layouts/s (%.3f ms for %d layouts, sink=%.1f)",
                 layoutsPerSec / 1e6, elapsed * 1000.0, iters, sink))

    check(run1 == run2 && layoutsPerSec > 50_000,
          "Deterministic adaptive layout produces identical frames across runs")
}

print("Summary: \(passedChecks) passed, \(failedChecks) failed")
if failedChecks > 0 {
    exit(1)
}
print("all checks PASS")
