import Foundation

/// Clamps `value` into `[lo, hi]`, substituting `lo` if NaN.
public func clampDouble(_ value: Double, _ lo: Double, _ hi: Double) -> Double {
    if value.isNaN { return lo }
    return min(hi, max(lo, value))
}

/// Standard sRGB color with components in [0, 1].
public struct SRGB: Equatable, Codable, Sendable {
    public var r: Double
    public var g: Double
    public var b: Double

    public init(r: Double, g: Double, b: Double) {
        self.r = clampDouble(r, 0.0, 1.0)
        self.g = clampDouble(g, 0.0, 1.0)
        self.b = clampDouble(b, 0.0, 1.0)
    }

    public init(hex: UInt32) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(r: r, g: g, b: b)
    }

    public var hexString: String {
        let ri = Int((clampDouble(r, 0.0, 1.0) * 255.0).rounded())
        let gi = Int((clampDouble(g, 0.0, 1.0) * 255.0).rounded())
        let bi = Int((clampDouble(b, 0.0, 1.0) * 255.0).rounded())
        return String(format: "#%02X%02X%02X", ri, gi, bi)
    }
}

/// Physically linear RGB color (gamma decoded).
public struct LinearRGB: Equatable, Sendable {
    public var r: Double
    public var g: Double
    public var b: Double

    public init(r: Double, g: Double, b: Double) {
        self.r = r
        self.g = g
        self.b = b
    }
}

/// CIE 1976 L*a*b* perceptual color coordinates (D65 white point).
public struct CIELAB: Equatable, Sendable {
    public var l: Double
    public var a: Double
    public var b: Double
}

/// IEC 61966-2-1 sRGB electro-optical transfer function (sRGB -> Linear).
public func srgbChannelToLinear(_ c: Double) -> Double {
    let x = clampDouble(c, 0.0, 1.0)
    if x <= 0.04045 {
        return x / 12.92
    }
    return pow((x + 0.055) / 1.055, 2.4)
}

/// IEC 61966-2-1 inverse transfer function (Linear -> sRGB).
public func linearChannelToSRGB(_ c: Double) -> Double {
    let x = clampDouble(c, 0.0, 1.0)
    if x <= 0.0031308 {
        return 12.92 * x
    }
    return 1.055 * pow(x, 1.0 / 2.4) - 0.055
}

public func srgbToLinear(_ color: SRGB) -> LinearRGB {
    LinearRGB(
        r: srgbChannelToLinear(color.r),
        g: srgbChannelToLinear(color.g),
        b: srgbChannelToLinear(color.b)
    )
}

public func linearToSRGB(_ color: LinearRGB) -> SRGB {
    SRGB(
        r: linearChannelToSRGB(color.r),
        g: linearChannelToSRGB(color.g),
        b: linearChannelToSRGB(color.b)
    )
}

/// WCAG 2.1 relative luminance in [0, 1].
public func relativeLuminance(_ color: SRGB) -> Double {
    let lin = srgbToLinear(color)
    return 0.2126 * lin.r + 0.7152 * lin.g + 0.0722 * lin.b
}

/// WCAG 2.1 contrast ratio in [1.0, 21.0].
public func contrastRatio(_ a: SRGB, _ b: SRGB) -> Double {
    let l1 = relativeLuminance(a)
    let l2 = relativeLuminance(b)
    let lighter = max(l1, l2)
    let darker = min(l1, l2)
    return (lighter + 0.05) / (darker + 0.05)
}

/// WCAG 2.1 threshold evaluation.
public struct ContrastCompliance: Equatable, Sendable {
    public let ratio: Double
    public let passesAANormalText: Bool   // >= 4.5:1
    public let passesAALargeOrUI: Bool    // >= 3.0:1
    public let passesAAANormalText: Bool  // >= 7.0:1

    public init(foreground: SRGB, background: SRGB) {
        let r = contrastRatio(foreground, background)
        self.ratio = r
        self.passesAANormalText = r >= 4.5
        self.passesAALargeOrUI = r >= 3.0
        self.passesAAANormalText = r >= 7.0
    }
}

/// Color vision simulation modes (severe dichromacy linear-RGB 3x3 matrices).
public enum ColorVisionMode: String, CaseIterable, Codable, Sendable {
    case normal
    case protanopia    // L-cone deficiency (red-blind)
    case deuteranopia  // M-cone deficiency (green-blind)
    case tritanopia    // S-cone deficiency (blue-yellow blind)
}

/// Simulates color vision deficiency using Machado (2009) severity=1.0 linear-RGB matrices.
/// Rows sum to 1.0 so neutral grays and white remain neutral.
public func simulateColorVision(_ color: SRGB, mode: ColorVisionMode) -> SRGB {
    if mode == .normal { return color }
    let lin = srgbToLinear(color)
    let r: Double
    let g: Double
    let b: Double
    switch mode {
    case .normal:
        return color
    case .protanopia:
        r = 0.152286 * lin.r + 1.052583 * lin.g - 0.204868 * lin.b
        g = 0.114503 * lin.r + 0.786281 * lin.g + 0.099216 * lin.b
        b = -0.003882 * lin.r - 0.048116 * lin.g + 1.051998 * lin.b
    case .deuteranopia:
        r = 0.367322 * lin.r + 0.860646 * lin.g - 0.227968 * lin.b
        g = 0.280085 * lin.r + 0.672501 * lin.g + 0.047413 * lin.b
        b = -0.011820 * lin.r + 0.042940 * lin.g + 0.968881 * lin.b
    case .tritanopia:
        r = 1.255528 * lin.r - 0.076749 * lin.g - 0.178779 * lin.b
        g = -0.078411 * lin.r + 0.930809 * lin.g + 0.147602 * lin.b
        b = 0.004733 * lin.r + 0.691367 * lin.g + 0.303900 * lin.b
    }
    return linearToSRGB(LinearRGB(
        r: clampDouble(r, 0.0, 1.0),
        g: clampDouble(g, 0.0, 1.0),
        b: clampDouble(b, 0.0, 1.0)
    ))
}

/// Converts sRGB to CIE 1976 L*a*b* using D65 reference white.
public func srgbToLab(_ color: SRGB) -> CIELAB {
    let lin = srgbToLinear(color)
    // Linear sRGB -> CIE XYZ (D65)
    let x = 0.4124564 * lin.r + 0.3575761 * lin.g + 0.1804375 * lin.b
    let y = 0.2126729 * lin.r + 0.7151522 * lin.g + 0.0721750 * lin.b
    let z = 0.0193339 * lin.r + 0.1191920 * lin.g + 0.9503041 * lin.b

    // Normalize by D65 white point
    let xn = x / 0.95047
    let yn = y / 1.00000
    let zn = z / 1.08883

    func f(_ t: Double) -> Double {
        let delta = 6.0 / 29.0
        let cube = delta * delta * delta
        if t > cube {
            return cbrt(t)
        }
        return t / (3.0 * delta * delta) + 4.0 / 29.0
    }

    let fx = f(xn)
    let fy = f(yn)
    let fz = f(zn)
    return CIELAB(
        l: 116.0 * fy - 16.0,
        a: 500.0 * (fx - fy),
        b: 200.0 * (fy - fz)
    )
}

/// CIE76 perceptual distance (Delta-E). Values >= 20 read as clearly distinct in gameplay HUDs.
public func deltaE(_ a: SRGB, _ b: SRGB) -> Double {
    let la = srgbToLab(a)
    let lb = srgbToLab(b)
    let dl = la.l - lb.l
    let da = la.a - lb.a
    let db = la.b - lb.b
    return sqrt(dl * dl + da * da + db * db)
}

/// Evaluates whether two game colors stay distinguishable under a color vision mode.
public func areDistinguishable(
    _ a: SRGB,
    _ b: SRGB,
    under mode: ColorVisionMode,
    minDeltaE: Double = 20.0
) -> (distinguishable: Bool, deltaE: Double) {
    let sa = simulateColorVision(a, mode: mode)
    let sb = simulateColorVision(b, mode: mode)
    let de = deltaE(sa, sb)
    return (de >= minDeltaE, de)
}

/// Evaluates the worst-case (minimum) pairwise Delta-E of a palette across a vision mode.
public func minimumPaletteDeltaE(_ palette: [SRGB], mode: ColorVisionMode) -> Double {
    guard palette.count >= 2 else { return Double.infinity }
    var worst = Double.infinity
    for i in 0..<palette.count {
        for j in (i + 1)..<palette.count {
            let de = areDistinguishable(palette[i], palette[j], under: mode, minDeltaE: 0).deltaE
            worst = min(worst, de)
        }
    }
    return worst
}

/// Motion request emitted by gameplay camera/UI systems before accessibility scaling.
public struct MotionRequest: Equatable, Sendable {
    public var shakeAmplitude: Double
    public var flashIntensity: Double
    public var parallaxFactor: Double
    public var springOvershoot: Double
    public var duration: Double

    public init(
        shakeAmplitude: Double,
        flashIntensity: Double,
        parallaxFactor: Double,
        springOvershoot: Double,
        duration: Double
    ) {
        self.shakeAmplitude = shakeAmplitude
        self.flashIntensity = flashIntensity
        self.parallaxFactor = parallaxFactor
        self.springOvershoot = springOvershoot
        self.duration = duration
    }
}

/// Motion parameters after applying Reduce Motion preferences.
public struct ResolvedMotion: Equatable, Sendable {
    public let shakeAmplitude: Double
    public let flashIntensity: Double
    public let parallaxFactor: Double
    public let springOvershoot: Double
    public let useCrossFade: Bool
    public let duration: Double
}

/// Dynamic Type sizing and layout breakpoint output.
public struct TextLayoutMetrics: Equatable, Sendable {
    public let effectiveScale: Double
    public let useStackedLayout: Bool
    public let minTapTargetPt: Double

    public func scaledFont(base: Double) -> Double {
        (base * effectiveScale * 2.0).rounded() / 2.0
    }
}

/// Complete player accessibility configuration and deterministic transform helpers.
public struct AccessibilityProfile: Equatable, Codable, Sendable {
    public static let minTextScale: Double = 1.0
    public static let maxTextScale: Double = 2.0 // Matches iOS AX3 safe cap
    public static let stackedLayoutBreakpoint: Double = 1.35

    public var reduceMotion: Bool
    public var requestedTextScale: Double
    public var highContrast: Bool
    public var colorVisionMode: ColorVisionMode

    public init(
        reduceMotion: Bool = false,
        requestedTextScale: Double = 1.0,
        highContrast: Bool = false,
        colorVisionMode: ColorVisionMode = .normal
    ) {
        self.reduceMotion = reduceMotion
        self.requestedTextScale = requestedTextScale
        self.highContrast = highContrast
        self.colorVisionMode = colorVisionMode
    }

    /// Zeroes vestibular triggers (shake, flash, parallax, overshoot) while preserving duration.
    public func resolveMotion(_ request: MotionRequest) -> ResolvedMotion {
        if reduceMotion {
            return ResolvedMotion(
                shakeAmplitude: 0.0,
                flashIntensity: 0.0,
                parallaxFactor: 0.0,
                springOvershoot: 0.0,
                useCrossFade: true,
                duration: request.duration
            )
        }
        return ResolvedMotion(
            shakeAmplitude: max(0.0, request.shakeAmplitude),
            flashIntensity: clampDouble(request.flashIntensity, 0.0, 1.0),
            parallaxFactor: clampDouble(request.parallaxFactor, 0.0, 1.0),
            springOvershoot: max(0.0, request.springOvershoot),
            useCrossFade: false,
            duration: request.duration
        )
    }

    /// Clamps Dynamic Type scale into [1.0, 2.0] and signals when HUD rows should stack vertically.
    public func textMetrics() -> TextLayoutMetrics {
        let clamped = clampDouble(requestedTextScale, Self.minTextScale, Self.maxTextScale)
        return TextLayoutMetrics(
            effectiveScale: clamped,
            useStackedLayout: clamped >= Self.stackedLayoutBreakpoint,
            minTapTargetPt: max(44.0, (44.0 * min(clamped, 1.5)).rounded())
        )
    }

    /// Boosts border thickness in High Contrast mode.
    public func borderWidth(base: Double) -> Double {
        highContrast ? max(base + 1.5, base * 2.0) : base
    }

    /// Boosts translucent HUD panel alpha so text stays readable over noisy scenes.
    public func surfaceAlpha(base: Double) -> Double {
        let clamped = clampDouble(base, 0.0, 1.0)
        return highContrast ? max(clamped, 0.92) : clamped
    }

    /// If `highContrast` is enabled and `foreground` fails `targetRatio` against `background`,
    /// binary-searches toward pure white or pure black (whichever yields higher contrast).
    public func resolveForeground(
        _ foreground: SRGB,
        on background: SRGB,
        targetRatio: Double = 4.5
    ) -> SRGB {
        if !highContrast { return foreground }
        if contrastRatio(foreground, background) >= targetRatio { return foreground }

        let white = SRGB(r: 1.0, g: 1.0, b: 1.0)
        let black = SRGB(r: 0.0, g: 0.0, b: 0.0)
        let target = contrastRatio(white, background) >= contrastRatio(black, background) ? white : black

        var lo = 0.0
        var hi = 1.0
        var best = target
        for _ in 0..<24 {
            let mid = 0.5 * (lo + hi)
            let candidate = SRGB(
                r: foreground.r + (target.r - foreground.r) * mid,
                g: foreground.g + (target.g - foreground.g) * mid,
                b: foreground.b + (target.b - foreground.b) * mid
            )
            if contrastRatio(candidate, background) >= targetRatio {
                best = candidate
                hi = mid
            } else {
                lo = mid
            }
        }
        return best
    }
}
