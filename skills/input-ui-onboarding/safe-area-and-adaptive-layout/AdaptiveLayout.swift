import Foundation

public struct Size2D: Equatable {
    public var width: Double
    public var height: Double

    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }

    public var aspectRatio: Double {
        height > 1e-9 ? width / height : 1.0
    }
}

public struct Point2D: Equatable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

public struct EdgeInsets: Equatable {
    public var top: Double
    public var left: Double
    public var bottom: Double
    public var right: Double

    public init(top: Double = 0, left: Double = 0, bottom: Double = 0, right: Double = 0) {
        self.top = max(0, top)
        self.left = max(0, left)
        self.bottom = max(0, bottom)
        self.right = max(0, right)
    }

    /// Flips left and right insets (e.g., rotating a Dynamic Island phone 180 deg in landscape).
    public func flippedHorizontally() -> EdgeInsets {
        EdgeInsets(top: top, left: right, bottom: bottom, right: left)
    }
}

/// Top-left origin rectangle in iOS logical points (x right, y down).
public struct Rect2D: Equatable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = max(0, width)
        self.height = max(0, height)
    }

    public var minX: Double { x }
    public var maxX: Double { x + width }
    public var minY: Double { y }
    public var maxY: Double { y + height }
    public var midX: Double { x + width * 0.5 }
    public var midY: Double { y + height * 0.5 }
    public var area: Double { width * height }

    public func contains(_ other: Rect2D, tolerance: Double = 1e-6) -> Bool {
        other.minX >= minX - tolerance &&
        other.maxX <= maxX + tolerance &&
        other.minY >= minY - tolerance &&
        other.maxY <= maxY + tolerance
    }

    public func intersection(with other: Rect2D) -> Rect2D? {
        let ix0 = max(minX, other.minX)
        let iy0 = max(minY, other.minY)
        let ix1 = min(maxX, other.maxX)
        let iy1 = min(maxY, other.maxY)
        if ix1 > ix0 + 1e-6 && iy1 > iy0 + 1e-6 {
            return Rect2D(x: ix0, y: iy0, width: ix1 - ix0, height: iy1 - iy0)
        }
        return nil
    }
}

public struct DeviceProfile: Equatable {
    public var name: String
    public var screenSize: Size2D
    public var safeInsets: EdgeInsets

    public init(name: String, screenSize: Size2D, safeInsets: EdgeInsets) {
        self.name = name
        self.screenSize = screenSize
        self.safeInsets = safeInsets
    }

    public static let iphoneSEPortrait = DeviceProfile(
        name: "iPhone SE (9:16 Portrait)",
        screenSize: Size2D(width: 375, height: 667),
        safeInsets: EdgeInsets(top: 20, left: 0, bottom: 0, right: 0)
    )

    public static let iphone195Portrait = DeviceProfile(
        name: "iPhone 19.5:9 Portrait",
        screenSize: Size2D(width: 393, height: 852),
        safeInsets: EdgeInsets(top: 59, left: 0, bottom: 34, right: 0)
    )

    public static let iphone195LandscapeLeft = DeviceProfile(
        name: "iPhone 19.5:9 Landscape (Island Left)",
        screenSize: Size2D(width: 852, height: 393),
        safeInsets: EdgeInsets(top: 0, left: 59, bottom: 21, right: 20)
    )

    public static let iphone195LandscapeRight = DeviceProfile(
        name: "iPhone 19.5:9 Landscape (Island Right)",
        screenSize: Size2D(width: 852, height: 393),
        safeInsets: EdgeInsets(top: 0, left: 20, bottom: 21, right: 59)
    )

    public static let ipad4x3Landscape = DeviceProfile(
        name: "iPad 4:3 Landscape",
        screenSize: Size2D(width: 1024, height: 768),
        safeInsets: EdgeInsets(top: 24, left: 0, bottom: 20, right: 0)
    )
}

public enum HUDAnchor: String, CaseIterable, Equatable {
    case topLeft
    case topCenter
    case topRight
    case middleLeft
    case center
    case middleRight
    case bottomLeft
    case bottomCenter
    case bottomRight
}

public struct HUDElementSpec: Equatable {
    public var id: String
    public var anchor: HUDAnchor
    public var size: Size2D
    public var padding: Size2D
    public var isInteractive: Bool

    public init(
        id: String,
        anchor: HUDAnchor,
        size: Size2D,
        padding: Size2D = Size2D(width: 8, height: 8),
        isInteractive: Bool = false
    ) {
        self.id = id
        self.anchor = anchor
        self.size = size
        self.padding = padding
        self.isInteractive = isInteractive
    }
}

public struct PlacedHUDElement: Equatable {
    public var id: String
    public var anchor: HUDAnchor
    public var frame: Rect2D
    public var isInteractive: Bool
}

public struct AspectFitResult: Equatable {
    public var viewport: Rect2D
    public var letterboxBars: [Rect2D]
}

public struct AspectFillResult: Equatable {
    public var viewport: Rect2D
    public var croppedMargins: Size2D
}

public enum FOVAdaptMode: Equatable {
    /// Keep vertical FOV constant; wider screens see more horizontally (Hor+).
    case fixedVertical
    /// Keep horizontal FOV constant; wider screens crop vertically (Vert-).
    case fixedHorizontal
    /// Never shrink horizontal FOV below reference on narrow screens, and never shrink vertical FOV on wide screens.
    case hybridMinHorizontal
}

public struct CameraFOV: Equatable {
    public var verticalDeg: Double
    public var horizontalDeg: Double
}

public struct HitTargetViolation: Equatable {
    public var elementID: String
    public var width: Double
    public var height: Double
    public var minimumRequired: Double
}

public struct OverlapPair: Equatable {
    public var firstID: String
    public var secondID: String
    public var intersection: Rect2D
}

public enum AdaptiveLayoutEngine {
    /// Computes the safe rectangle inside screen bounds, clamping cleanly to non-negative size.
    public static func safeRect(screen: Size2D, insets: EdgeInsets) -> Rect2D {
        let clampedLeft = min(insets.left, max(0, screen.width))
        let clampedTop = min(insets.top, max(0, screen.height))
        let w = max(0, screen.width - insets.left - insets.right)
        let h = max(0, screen.height - insets.top - insets.bottom)
        return Rect2D(x: clampedLeft, y: clampedTop, width: w, height: h)
    }

    /// Places anchored HUD elements strictly relative to the safe rectangle.
    public static func placeHUD(specs: [HUDElementSpec], in safe: Rect2D) -> [PlacedHUDElement] {
        specs.map { spec in
            let w = min(spec.size.width, safe.width)
            let h = min(spec.size.height, safe.height)
            let px = spec.padding.width
            let py = spec.padding.height

            let x: Double
            switch spec.anchor {
            case .topLeft, .middleLeft, .bottomLeft:
                x = safe.minX + px
            case .topCenter, .center, .bottomCenter:
                x = safe.midX - w * 0.5
            case .topRight, .middleRight, .bottomRight:
                x = safe.maxX - px - w
            }

            let y: Double
            switch spec.anchor {
            case .topLeft, .topCenter, .topRight:
                y = safe.minY + py
            case .middleLeft, .center, .middleRight:
                y = safe.midY - h * 0.5
            case .bottomLeft, .bottomCenter, .bottomRight:
                y = safe.maxY - py - h
            }

            let clampedX = min(max(x, safe.minX), max(safe.minX, safe.maxX - w))
            let clampedY = min(max(y, safe.minY), max(safe.minY, safe.maxY - h))
            return PlacedHUDElement(
                id: spec.id,
                anchor: spec.anchor,
                frame: Rect2D(x: clampedX, y: clampedY, width: w, height: h),
                isInteractive: spec.isInteractive
            )
        }
    }

    /// Computes an aspect-fit viewport (letterbox or pillarbox) preserving exact designAspect.
    public static func aspectFitViewport(screen: Size2D, designAspect: Double) -> AspectFitResult {
        guard screen.width > 0, screen.height > 0, designAspect > 0 else {
            return AspectFitResult(viewport: Rect2D(x: 0, y: 0, width: 0, height: 0), letterboxBars: [])
        }
        let screenAspect = screen.aspectRatio
        if abs(screenAspect - designAspect) <= 1e-6 {
            return AspectFitResult(
                viewport: Rect2D(x: 0, y: 0, width: screen.width, height: screen.height),
                letterboxBars: []
            )
        } else if screenAspect > designAspect {
            // Pillarbox (bars left and right)
            let vpH = screen.height
            let vpW = vpH * designAspect
            let barW = (screen.width - vpW) * 0.5
            let vp = Rect2D(x: barW, y: 0, width: vpW, height: vpH)
            let bars = [
                Rect2D(x: 0, y: 0, width: barW, height: screen.height),
                Rect2D(x: barW + vpW, y: 0, width: barW, height: screen.height)
            ]
            return AspectFitResult(viewport: vp, letterboxBars: bars)
        } else {
            // Letterbox (bars top and bottom)
            let vpW = screen.width
            let vpH = vpW / designAspect
            let barH = (screen.height - vpH) * 0.5
            let vp = Rect2D(x: 0, y: barH, width: vpW, height: vpH)
            let bars = [
                Rect2D(x: 0, y: 0, width: screen.width, height: barH),
                Rect2D(x: 0, y: barH + vpH, width: screen.width, height: barH)
            ]
            return AspectFitResult(viewport: vp, letterboxBars: bars)
        }
    }

    /// Computes an aspect-fill viewport covering 100% of screen without gaps, reporting cropped margins.
    public static func aspectFillViewport(screen: Size2D, designAspect: Double) -> AspectFillResult {
        guard screen.width > 0, screen.height > 0, designAspect > 0 else {
            return AspectFillResult(
                viewport: Rect2D(x: 0, y: 0, width: 0, height: 0),
                croppedMargins: Size2D(width: 0, height: 0)
            )
        }
        let screenAspect = screen.aspectRatio
        if screenAspect > designAspect {
            // Match screen width; overflow vertically
            let vpW = screen.width
            let vpH = vpW / designAspect
            let cropY = (vpH - screen.height) * 0.5
            return AspectFillResult(
                viewport: Rect2D(x: 0, y: -cropY, width: vpW, height: vpH),
                croppedMargins: Size2D(width: 0, height: cropY)
            )
        } else {
            // Match screen height; overflow horizontally
            let vpH = screen.height
            let vpW = vpH * designAspect
            let cropX = (vpW - screen.width) * 0.5
            return AspectFillResult(
                viewport: Rect2D(x: -cropX, y: 0, width: vpW, height: vpH),
                croppedMargins: Size2D(width: cropX, height: 0)
            )
        }
    }

    /// Adapts camera vertical and horizontal FOV across aspect ratios.
    public static func adaptedFOV(
        referenceVerticalFOVDeg: Double,
        referenceAspect: Double,
        actualAspect: Double,
        mode: FOVAdaptMode = .hybridMinHorizontal
    ) -> CameraFOV {
        let refVRad = referenceVerticalFOVDeg * Double.pi / 180.0
        let refTanHalfV = tan(refVRad * 0.5)
        let refTanHalfH = refTanHalfV * referenceAspect
        let safeAspect = max(1e-4, actualAspect)

        let tanHalfV: Double
        let tanHalfH: Double

        switch mode {
        case .fixedVertical:
            tanHalfV = refTanHalfV
            tanHalfH = refTanHalfV * safeAspect
        case .fixedHorizontal:
            tanHalfH = refTanHalfH
            tanHalfV = refTanHalfH / safeAspect
        case .hybridMinHorizontal:
            if safeAspect >= referenceAspect {
                tanHalfV = refTanHalfV
                tanHalfH = refTanHalfV * safeAspect
            } else {
                tanHalfH = refTanHalfH
                tanHalfV = refTanHalfH / safeAspect
            }
        }

        let vDeg = 2.0 * atan(tanHalfV) * 180.0 / Double.pi
        let hDeg = 2.0 * atan(tanHalfH) * 180.0 / Double.pi
        return CameraFOV(verticalDeg: vDeg, horizontalDeg: hDeg)
    }

    /// Flags interactive HUD controls smaller than Apple HIG minimum tap target (44 pt).
    public static func validateHitTargets(
        _ elements: [PlacedHUDElement],
        minimumPt: Double = 44.0
    ) -> [HitTargetViolation] {
        var violations: [HitTargetViolation] = []
        for el in elements where el.isInteractive {
            if el.frame.width < minimumPt - 1e-6 || el.frame.height < minimumPt - 1e-6 {
                violations.append(HitTargetViolation(
                    elementID: el.id,
                    width: el.frame.width,
                    height: el.frame.height,
                    minimumRequired: minimumPt
                ))
            }
        }
        return violations
    }

    /// Detects pairwise overlapping HUD elements.
    public static func detectOverlaps(_ elements: [PlacedHUDElement]) -> [OverlapPair] {
        var pairs: [OverlapPair] = []
        guard elements.count >= 2 else { return pairs }
        for i in 0..<(elements.count - 1) {
            for j in (i + 1)..<elements.count {
                if let rect = elements[i].frame.intersection(with: elements[j].frame) {
                    pairs.append(OverlapPair(
                        firstID: elements[i].id,
                        secondID: elements[j].id,
                        intersection: rect
                    ))
                }
            }
        }
        return pairs
    }
}
