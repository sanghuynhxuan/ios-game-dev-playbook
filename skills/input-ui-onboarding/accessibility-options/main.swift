import Foundation

struct SwatchSpec: Codable {
    let label: String
    let marker: String
    let hex: String
}

// Bad palette: classic red/green/olive/brown trap common in action RPGs
let badPalette: [SwatchSpec] = [
    SwatchSpec(label: "Enemy", marker: "triangle", hex: "#D6362C"),
    SwatchSpec(label: "Ally", marker: "circle", hex: "#3CA34A"),
    SwatchSpec(label: "Poison", marker: "diamond", hex: "#8B8424"),
    SwatchSpec(label: "Trap", marker: "square", hex: "#9E5B2B")
]

// Safe palette: Okabe-Ito-inspired high-separation hues + distinct luminance steps
let safePalette: [SwatchSpec] = [
    SwatchSpec(label: "Enemy", marker: "triangle", hex: "#D55E00"),
    SwatchSpec(label: "Ally", marker: "circle", hex: "#0072B2"),
    SwatchSpec(label: "Poison", marker: "diamond", hex: "#CC79A7"),
    SwatchSpec(label: "Trap", marker: "square", hex: "#F0E442")
]

let hudBackground = SRGB(hex: 0x12161F)

func parseHex(_ hex: String) -> SRGB {
    let cleaned = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
    let val = UInt32(cleaned, radix: 16) ?? 0
    return SRGB(hex: val)
}

func dumpPaletteData() {
    struct SwatchDump: Codable {
        let label: String
        let marker: String
        let originalHex: String
        let simulatedHex: String
        let contrastOnDark: Double
    }
    struct ModeRow: Codable {
        let mode: String
        let badMinDeltaE: Double
        let safeMinDeltaE: Double
        let badSwatches: [SwatchDump]
        let safeSwatches: [SwatchDump]
    }
    struct Payload: Codable {
        let backgroundHex: String
        let rows: [ModeRow]
    }

    var rows: [ModeRow] = []
    let badColors = badPalette.map { parseHex($0.hex) }
    let safeColors = safePalette.map { parseHex($0.hex) }

    for mode in ColorVisionMode.allCases {
        let simBad = badPalette.map { spec -> SwatchDump in
            let orig = parseHex(spec.hex)
            let sim = simulateColorVision(orig, mode: mode)
            return SwatchDump(
                label: spec.label,
                marker: spec.marker,
                originalHex: orig.hexString,
                simulatedHex: sim.hexString,
                contrastOnDark: (contrastRatio(sim, hudBackground) * 100.0).rounded() / 100.0
            )
        }
        let simSafe = safePalette.map { spec -> SwatchDump in
            let orig = parseHex(spec.hex)
            let sim = simulateColorVision(orig, mode: mode)
            return SwatchDump(
                label: spec.label,
                marker: spec.marker,
                originalHex: orig.hexString,
                simulatedHex: sim.hexString,
                contrastOnDark: (contrastRatio(sim, hudBackground) * 100.0).rounded() / 100.0
            )
        }
        let badMin = (minimumPaletteDeltaE(badColors, mode: mode) * 10.0).rounded() / 10.0
        let safeMin = (minimumPaletteDeltaE(safeColors, mode: mode) * 10.0).rounded() / 10.0
        rows.append(ModeRow(
            mode: mode.rawValue,
            badMinDeltaE: badMin,
            safeMinDeltaE: safeMin,
            badSwatches: simBad,
            safeSwatches: simSafe
        ))
    }

    let payload = Payload(backgroundHex: hudBackground.hexString, rows: rows)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    if let data = try? encoder.encode(payload), let text = String(data: data, encoding: .utf8) {
        print(text)
    }
}

if CommandLine.arguments.contains("--dump") {
    dumpPaletteData()
    exit(0)
}

var passed = 0
var failed = 0

func check(_ condition: Bool, _ label: String) {
    if condition {
        passed += 1
    } else {
        failed += 1
        fputs("FAIL: \(label)\n", stderr)
    }
}

// 1. Reduce-motion zeroes shake, flash, parallax, overshoot while preserving duration
do {
    let req = MotionRequest(shakeAmplitude: 14.0, flashIntensity: 0.85, parallaxFactor: 0.4, springOvershoot: 1.25, duration: 0.45)
    let normal = AccessibilityProfile(reduceMotion: false).resolveMotion(req)
    let reduced = AccessibilityProfile(reduceMotion: true).resolveMotion(req)
    check(normal.shakeAmplitude == 14.0 && !normal.useCrossFade,
          "default profile preserves motion cues")
    check(reduced.shakeAmplitude == 0.0 && reduced.flashIntensity == 0.0 &&
          reduced.parallaxFactor == 0.0 && reduced.springOvershoot == 0.0 &&
          reduced.useCrossFade && abs(reduced.duration - 0.45) < 1e-9,
          "reduce-motion zeroes vestibular triggers while keeping gameplay duration intact")
}

// 2. Dynamic Type text scale clamps to [1.0, 2.0] and toggles stacked layout breakpoint
do {
    let tooSmall = AccessibilityProfile(requestedTextScale: 0.6).textMetrics()
    let normal = AccessibilityProfile(requestedTextScale: 1.2).textMetrics()
    let ax3 = AccessibilityProfile(requestedTextScale: 2.8).textMetrics()
    check(tooSmall.effectiveScale == 1.0 && !tooSmall.useStackedLayout,
          "text scale clamps below 1.0 safely to 1.0")
    check(abs(normal.effectiveScale - 1.2) < 1e-9 && !normal.useStackedLayout,
          "text scale 1.2 stays horizontal below 1.35 breakpoint")
    check(ax3.effectiveScale == 2.0 && ax3.useStackedLayout && ax3.scaledFont(base: 16.0) == 32.0,
          "text scale clamps above 2.0 to AX3 cap and activates stacked layout")
}

// 3. sRGB <-> Linear round-trip accurate to 1e-4 across full range
do {
    var maxErr = 0.0
    for step in 0...255 {
        let v = Double(step) / 255.0
        let rt = linearChannelToSRGB(srgbChannelToLinear(v))
        maxErr = max(maxErr, abs(rt - v))
    }
    check(maxErr < 1e-6, "sRGB <-> linear round-trip max error \(maxErr) < 1e-6")
}

// 4. WCAG 2.1 contrast ratio exact boundary checks
do {
    let black = SRGB(hex: 0x000000)
    let white = SRGB(hex: 0xFFFFFF)
    let midGray = SRGB(hex: 0x888888)
    let bw = contrastRatio(black, white)
    let gw = ContrastCompliance(foreground: midGray, background: white)
    check(abs(bw - 21.0) < 1e-6, "WCAG contrast of black on white is 21.0:1 (got \(bw))")
    check(!gw.passesAANormalText && gw.passesAALargeOrUI && gw.ratio > 3.4 && gw.ratio < 3.7,
          "mid-gray #888888 on white fails AA normal 4.5:1 but passes AA large/UI 3.0:1 (ratio=\(String(format: "%.2f", gw.ratio)))")
}

// 5. Classic red vs green fails deuteranopia distinguishability check
do {
    let red = parseHex("#D6362C")
    let green = parseHex("#3CA34A")
    let normalRes = areDistinguishable(red, green, under: .normal, minDeltaE: 20.0)
    let deutRes = areDistinguishable(red, green, under: .deuteranopia, minDeltaE: 20.0)
    check(normalRes.distinguishable && !deutRes.distinguishable,
          "classic red/green passes normal (dE=\(String(format: "%.1f", normalRes.deltaE))) but fails deuteranopia (dE=\(String(format: "%.1f", deutRes.deltaE)))")
}

// 6. Safe Okabe-Ito blue vs orange passes all 3 CVD modes with wide perceptual margin
do {
    let blue = parseHex("#0072B2")
    let vermilion = parseHex("#D55E00")
    let allPass = ColorVisionMode.allCases.allSatisfy { mode in
        areDistinguishable(blue, vermilion, under: mode, minDeltaE: 20.0).distinguishable
    }
    let worstBlueOrange = ColorVisionMode.allCases.map {
        areDistinguishable(blue, vermilion, under: $0, minDeltaE: 20.0).deltaE
    }.min() ?? 0.0
    check(allPass && worstBlueOrange >= 25.0,
          "Okabe-Ito blue/orange stays distinguishable across all 4 modes (worst dE=\(String(format: "%.1f", worstBlueOrange)))")
}

// 7. Full 4-color safe palette beats bad palette minimum pairwise Delta-E across all CVD modes
do {
    let badColors = badPalette.map { parseHex($0.hex) }
    let safeColors = safePalette.map { parseHex($0.hex) }
    let badDeut = minimumPaletteDeltaE(badColors, mode: .deuteranopia)
    let safeDeut = minimumPaletteDeltaE(safeColors, mode: .deuteranopia)
    let badProt = minimumPaletteDeltaE(badColors, mode: .protanopia)
    let safeProt = minimumPaletteDeltaE(safeColors, mode: .protanopia)
    check(badDeut < 15.0 && safeDeut > 20.0 && badProt < 15.0 && safeProt > 20.0,
          "safe 4-color palette maintains min dE > 20 under protanopia/deuteranopia while bad palette collapses (badDeut=\(String(format: "%.1f", badDeut)), safeDeut=\(String(format: "%.1f", safeDeut)))")
}

// 8. Neutral grays stay neutral under all CVD simulation matrices
do {
    let gray = SRGB(r: 0.5, g: 0.5, b: 0.5)
    var maxDrift = 0.0
    for mode in ColorVisionMode.allCases {
        let sim = simulateColorVision(gray, mode: mode)
        maxDrift = max(maxDrift, abs(sim.r - sim.g), abs(sim.g - sim.b), abs(sim.r - 0.5))
    }
    check(maxDrift < 1e-4, "neutral gray stays neutral across all CVD matrices (maxDrift=\(maxDrift))")
}

// 9. High-contrast mode boosts borders, translucent alpha, and failing foreground/background pairs
do {
    let hc = AccessibilityProfile(highContrast: true)
    let failingFg = SRGB(hex: 0x5A6378) // Low-contrast muted label on dark HUD
    let initialRatio = contrastRatio(failingFg, hudBackground)
    let boosted = hc.resolveForeground(failingFg, on: hudBackground, targetRatio: 4.5)
    let boostedRatio = contrastRatio(boosted, hudBackground)
    check(initialRatio < 3.5 && boostedRatio >= 4.5 && hc.borderWidth(base: 1.0) >= 2.0 && hc.surfaceAlpha(base: 0.65) >= 0.92,
          "high-contrast mode boosts muted text from \(String(format: "%.2f", initialRatio)):1 to \(String(format: "%.2f", boostedRatio)):1 plus border and surface alpha")
}

// 10. Determinism across repeated runs
do {
    let p = AccessibilityProfile(reduceMotion: true, requestedTextScale: 1.6, highContrast: true, colorVisionMode: .deuteranopia)
    let c1 = p.resolveForeground(SRGB(hex: 0x4A5568), on: hudBackground)
    let c2 = p.resolveForeground(SRGB(hex: 0x4A5568), on: hudBackground)
    let d1 = deltaE(simulateColorVision(SRGB(hex: 0xD55E00), mode: .tritanopia), simulateColorVision(SRGB(hex: 0x0072B2), mode: .tritanopia))
    let d2 = deltaE(simulateColorVision(SRGB(hex: 0xD55E00), mode: .tritanopia), simulateColorVision(SRGB(hex: 0x0072B2), mode: .tritanopia))
    check(c1 == c2 && d1 == d2, "accessibility transforms and perceptual metrics are deterministic")
}

// Print measured palette numbers and micro-benchmark for README
do {
    let badColors = badPalette.map { parseHex($0.hex) }
    let safeColors = safePalette.map { parseHex($0.hex) }
    for mode in ColorVisionMode.allCases {
        let bm = minimumPaletteDeltaE(badColors, mode: mode)
        let sm = minimumPaletteDeltaE(safeColors, mode: mode)
        print(String(format: "palette[%@]: bad_min_dE=%.1f safe_min_dE=%.1f", mode.rawValue, bm, sm))
    }
    let start = ProcessInfo.processInfo.systemUptime
    var acc = 0.0
    let iterations = 50_000
    for i in 0..<iterations {
        let c = SRGB(r: Double(i & 255) / 255.0, g: Double((i >> 4) & 255) / 255.0, b: 0.4)
        let sim = simulateColorVision(c, mode: .deuteranopia)
        acc += contrastRatio(sim, hudBackground)
    }
    let ms = (ProcessInfo.processInfo.systemUptime - start) * 1000.0
    print(String(format: "benchmark: %d CVD+WCAG evals in %.2f ms (checksum=%.2f)", iterations, ms, acc))
}

print("checks: \(passed) passed, \(failed) failed")
if failed > 0 {
    exit(1)
}
print("all checks PASS")
