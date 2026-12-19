import Foundation

let planner = TBDRBudgetPlanner()

if CommandLine.arguments.contains("--dump") {
    let w = 1920
    let h = 1080
    let tileScenarios: [(label: String, pass: RenderPassSpec)] = [
        ("Forward LDR\n(BGRA8 + D32)", TBDRPresets.forwardLDR(width: w, height: h, memorylessDepth: true)),
        ("Forward HDR\n(16F + D32)", TBDRPresets.forwardHDR(width: w, height: h, naiveLoadStore: false)),
        ("Deferred G-Buf\n(4x16F + D32)", TBDRPresets.heavyDeferredGBuffer(width: w, height: h, naiveLoadStore: false)),
        ("4x MSAA HDR\n(16F + D32) x4", TBDRPresets.msaa4xHDR(width: w, height: h, naiveLoadStore: false)),
    ]

    let bwScenarios: [(label: String, naive: RenderPassSpec, optimized: RenderPassSpec)] = [
        (
            "Forward HDR\n(1080p)",
            TBDRPresets.forwardHDR(width: w, height: h, naiveLoadStore: true),
            TBDRPresets.forwardHDR(width: w, height: h, naiveLoadStore: false)
        ),
        (
            "Deferred G-Buf\n(1080p)",
            TBDRPresets.heavyDeferredGBuffer(width: w, height: h, naiveLoadStore: true),
            TBDRPresets.heavyDeferredGBuffer(width: w, height: h, naiveLoadStore: false)
        ),
        (
            "4x MSAA HDR\n(1080p)",
            TBDRPresets.msaa4xHDR(width: w, height: h, naiveLoadStore: true),
            TBDRPresets.msaa4xHDR(width: w, height: h, naiveLoadStore: false)
        ),
    ]

    var tileJSON: [[String: Any]] = []
    for item in tileScenarios {
        let rep32 = planner.analyze(pass: item.pass, gpuTier: .classic32KB)
        let rep64 = planner.analyze(pass: item.pass, gpuTier: .modern64KB)
        tileJSON.append([
            "label": item.label,
            "bytes_per_px": rep32.totalTileBytesPerPixel,
            "tile32_kb": Double(rep32.tileBytesAt32x32) / 1024.0,
            "tile16_kb": Double(rep32.tileBytesAt16x16) / 1024.0,
            "selected_32kb_tier": rep32.selectedTileSize.label,
            "selected_64kb_tier": rep64.selectedTileSize.label,
        ])
    }

    var bwJSON: [[String: Any]] = []
    for item in bwScenarios {
        let rNaive = planner.analyze(pass: item.naive, gpuTier: .classic32KB)
        let rOpt = planner.analyze(pass: item.optimized, gpuTier: .classic32KB)
        bwJSON.append([
            "label": item.label,
            "naive_mb": rNaive.dramMBPerFrame,
            "opt_mb": rOpt.dramMBPerFrame,
            "naive_gbps_60": rNaive.bandwidthGBPerSec(at: 60),
            "naive_gbps_120": rNaive.bandwidthGBPerSec(at: 120),
            "opt_gbps_60": rOpt.bandwidthGBPerSec(at: 60),
            "opt_gbps_120": rOpt.bandwidthGBPerSec(at: 120),
            "reduction_pct": (1.0 - rOpt.dramMBPerFrame / rNaive.dramMBPerFrame) * 100.0,
        ])
    }

    let payload: [String: Any] = [
        "resolution": "\(w)x\(h)",
        "tile_scenarios": tileJSON,
        "bandwidth_scenarios": bwJSON,
    ]
    let data = try! JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
    print(String(data: data, encoding: .utf8)!)
    exit(0)
}

var passedChecks = 0
var failedChecks = 0

func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    if condition() {
        passedChecks += 1
        print("  [PASS] \(message)")
    } else {
        failedChecks += 1
        print("  [FAIL] \(message)")
    }
}

print("=== apple-tbdr-tile-budget-planner checks ===")

// 1. Pixel format byte sizes match Metal specification
check(
    PixelFormat.r8Unorm.tileBytesPerSample == 1 &&
    PixelFormat.depth16Unorm.tileBytesPerSample == 2 &&
    PixelFormat.bgra8Unorm.tileBytesPerSample == 4 &&
    PixelFormat.depth32Float.tileBytesPerSample == 4 &&
    PixelFormat.rgba16Float.tileBytesPerSample == 8 &&
    PixelFormat.depth32Float_stencil8.tileBytesPerSample == 5 &&
    PixelFormat.depth32Float_stencil8.dramBytesPerSample == 8,
    "pixel format byte table matches Metal sizes (r8=1, d16=2, bgra8=4, d32=4, rgba16f=8, d32s8=5 tile/8 DRAM)"
)

// 2. Single RGBA8 + depth32 pass calculates exact 8 B/px tile footprint and fits 32x32
let fwdLDR = planner.analyze(pass: TBDRPresets.forwardLDR(width: 1920, height: 1080, memorylessDepth: true), gpuTier: .classic32KB)
check(
    fwdLDR.totalTileBytesPerPixel == 8 &&
    fwdLDR.tileBytesAt32x32 == 8192 &&
    fwdLDR.selectedTileSize == .tile32x32 &&
    fwdLDR.warnings.isEmpty,
    "Forward LDR (BGRA8 + Depth32) uses exact 8 B/px (8 KB at 32x32) with 0 warnings"
)

// 3. 4x MSAA scales tile memory by exact 4x and forces step-down at 32 KB tier, fits 32x32 at 64 KB tier
let hdr1x = planner.analyze(pass: TBDRPresets.forwardHDR(width: 1920, height: 1080, naiveLoadStore: false), gpuTier: .classic32KB)
let msaa4x32 = planner.analyze(pass: TBDRPresets.msaa4xHDR(width: 1920, height: 1080, naiveLoadStore: false), gpuTier: .classic32KB)
let msaa4x64 = planner.analyze(pass: TBDRPresets.msaa4xHDR(width: 1920, height: 1080, naiveLoadStore: false), gpuTier: .modern64KB)
let hasStepDown = msaa4x32.warnings.contains {
    if case .tileSizeStepDown(from: .tile32x32, to: .tile16x16, _, _) = $0 { return true }
    return false
}
check(
    hdr1x.totalTileBytesPerPixel == 12 &&
    msaa4x32.totalTileBytesPerPixel == 48 &&
    msaa4x32.tileBytesAt32x32 == 49_152 &&
    msaa4x32.selectedTileSize == .tile16x16 &&
    hasStepDown &&
    msaa4x64.selectedTileSize == .tile32x32,
    "4x MSAA scales HDR tile footprint 4x (12->48 B/px), steps down to 16x16 at 32 KB, stays 32x32 at 64 KB"
)

// 4. Marking depth .memoryless + .dontCare reduces depth DRAM traffic to exact 0 bytes
let depthTraffic = fwdLDR.perAttachment.first { $0.name == "depth" }!
check(
    depthTraffic.dramReadBytes == 0 && depthTraffic.dramWriteBytes == 0 && depthTraffic.dramTotalBytes == 0,
    "memoryless + dontCare depth attachment transfers exact 0 bytes to/from DRAM"
)

// 5. Marking 4x MSAA color .memoryless + .multisampleResolve cuts DRAM bandwidth by >60% vs storing 4x MSAA
let msaaNaive = planner.analyze(pass: TBDRPresets.msaa4xHDR(width: 1920, height: 1080, naiveLoadStore: true), gpuTier: .classic32KB)
let msaaReduction = 1.0 - (Double(msaa4x32.totalDRAMBytes) / Double(msaaNaive.totalDRAMBytes))
check(
    msaaReduction > 0.60 && msaa4x32.totalDRAMBytes == Int64(1920 * 1080 * 8),
    String(format: "memoryless 4x MSAA resolve + depth cuts DRAM traffic by %.1f%% (>60%%), writing only 1x resolved HDR", msaaReduction * 100.0)
)

// 6. loadAction .load on a fullscreen pass flags unnecessary DRAM read warning
let hdrNaive = planner.analyze(pass: TBDRPresets.forwardHDR(width: 1920, height: 1080, naiveLoadStore: true), gpuTier: .classic32KB)
let loadWarnings = hdrNaive.warnings.filter {
    if case .unnecessaryLoad = $0 { return true }
    return false
}
check(
    loadWarnings.count == 2 && hdrNaive.totalDRAMReadBytes == Int64(1920 * 1080 * 12),
    "loadAction .load on fullscreen pass flags unnecessary DRAM read warnings and counts exact read bytes"
)

// 7. Heavy Deferred G-Buffer (4x RGBA16F + Depth32 = 36 B/px) exceeds 32 KB at 32x32, forcing 16x16 tiles
let gbuf32 = planner.analyze(pass: TBDRPresets.heavyDeferredGBuffer(width: 1920, height: 1080, naiveLoadStore: false), gpuTier: .classic32KB)
check(
    gbuf32.totalTileBytesPerPixel == 36 &&
    gbuf32.tileBytesAt32x32 == 36_864 &&
    gbuf32.tileBytesAt16x16 == 9_216 &&
    gbuf32.selectedTileSize == .tile16x16,
    "4x RGBA16F + Depth32 G-buffer (36 B/px, 36 KB at 32x32) steps down to 16x16 tiles (9 KB)"
)

// 8. 120 Hz bandwidth is exact 2.0x of 60 Hz bandwidth
let bw60 = msaaNaive.bandwidthGBPerSec(at: 60)
let bw120 = msaaNaive.bandwidthGBPerSec(at: 120)
check(
    abs(bw120 - 2.0 * bw60) < 1e-9 && bw60 > 0,
    String(format: "120 Hz DRAM bandwidth (%.2f GB/s) is exact 2x of 60 Hz (%.2f GB/s)", bw120, bw60)
)

// 9. Private MSAA target with .multisampleResolve emits .memorylessOpportunity warning
let privateResolvedPass = RenderPassSpec(
    name: "Private MSAA Resolve",
    width: 1920,
    height: 1080,
    attachments: [
        AttachmentSpec(name: "msaaColor", role: .color(index: 0), format: .bgra8Unorm, sampleCount: 4,
                       storageMode: .privateDRAM, loadAction: .clear, storeAction: .multisampleResolve)
    ]
)
let privateReport = planner.analyze(pass: privateResolvedPass, gpuTier: .classic32KB)
let hasMemOpp = privateReport.warnings.contains {
    if case .memorylessOpportunity(attachment: "msaaColor", _) = $0 { return true }
    return false
}
check(
    hasMemOpp,
    "private MSAA attachment with .multisampleResolve flags .memorylessOpportunity to save RAM"
)

// 10. Invalid .memoryless paired with .load or .store is flagged cleanly
let invalidMemPass = RenderPassSpec(
    name: "Invalid Memoryless",
    width: 1920,
    height: 1080,
    attachments: [
        AttachmentSpec(name: "badDepth", role: .depth, format: .depth32Float, sampleCount: 1,
                       storageMode: .memoryless, loadAction: .load, storeAction: .store)
    ]
)
let invalidReport = planner.analyze(pass: invalidMemPass, gpuTier: .classic32KB)
let invalidCount = invalidReport.warnings.filter {
    if case .invalidMemorylessAction = $0 { return true }
    return false
}.count
check(
    invalidCount == 2,
    "invalid .memoryless + .load/.store emits both invalidMemorylessAction diagnostics"
)

// 11. Extreme 4x MSAA 4-target RGBA16F G-Buffer (144 B/px) exceeds 32 KB even at 16x16 tiles
let extremePass = RenderPassSpec(
    name: "Extreme 4x MSAA G-Buffer",
    width: 1920,
    height: 1080,
    attachments: [
        AttachmentSpec(name: "g0", role: .color(index: 0), format: .rgba16Float, sampleCount: 4, storageMode: .memoryless, storeAction: .multisampleResolve),
        AttachmentSpec(name: "g1", role: .color(index: 1), format: .rgba16Float, sampleCount: 4, storageMode: .memoryless, storeAction: .multisampleResolve),
        AttachmentSpec(name: "g2", role: .color(index: 2), format: .rgba16Float, sampleCount: 4, storageMode: .memoryless, storeAction: .multisampleResolve),
        AttachmentSpec(name: "g3", role: .color(index: 3), format: .rgba16Float, sampleCount: 4, storageMode: .memoryless, storeAction: .multisampleResolve),
        AttachmentSpec(name: "d", role: .depth, format: .depth32Float, sampleCount: 4, storageMode: .memoryless, storeAction: .dontCare),
    ]
)
let extremeReport = planner.analyze(pass: extremePass, gpuTier: .classic32KB)
let hasBudgetExceeded = extremeReport.warnings.contains {
    if case .tileBudgetExceeded = $0 { return true }
    return false
}
check(
    extremeReport.totalTileBytesPerPixel == 144 &&
    extremeReport.tileBytesAt16x16 == 36_864 &&
    extremeReport.selectedTileSize == .spillExceeded &&
    hasBudgetExceeded,
    "extreme 144 B/px pass (36 KB even at 16x16) flags .tileBudgetExceeded on 32 KB tier"
)

// 12. Determinism check
let msaaRepeat = planner.analyze(pass: TBDRPresets.msaa4xHDR(width: 1920, height: 1080, naiveLoadStore: true), gpuTier: .classic32KB)
check(
    msaaNaive == msaaRepeat,
    "TBDR budget analysis is strictly deterministic across repeated runs"
)

print("\n--- Measured TBDR Metrics (1920x1080) ---")
print(String(format: "Forward LDR (TBDR): %d B/px, 32x32=%.1f KB (%@), DRAM=%.2f MB/f (%.2f GB/s @60Hz, %.2f @120Hz)",
             fwdLDR.totalTileBytesPerPixel, Double(fwdLDR.tileBytesAt32x32) / 1024.0, fwdLDR.selectedTileSize.label,
             fwdLDR.dramMBPerFrame, fwdLDR.bandwidthGBPerSec(at: 60), fwdLDR.bandwidthGBPerSec(at: 120)))
print(String(format: "Forward HDR Naive vs TBDR: %.2f MB/f (%.2f GB/s @120Hz) -> %.2f MB/f (%.2f GB/s @120Hz)",
             hdrNaive.dramMBPerFrame, hdrNaive.bandwidthGBPerSec(at: 120),
             hdr1x.dramMBPerFrame, hdr1x.bandwidthGBPerSec(at: 120)))
print(String(format: "Deferred G-Buf (TBDR): %d B/px, 32x32=%.1f KB, 16x16=%.1f KB (%@), DRAM=%.2f MB/f (%.2f GB/s @120Hz)",
             gbuf32.totalTileBytesPerPixel, Double(gbuf32.tileBytesAt32x32) / 1024.0, Double(gbuf32.tileBytesAt16x16) / 1024.0,
             gbuf32.selectedTileSize.label, gbuf32.dramMBPerFrame, gbuf32.bandwidthGBPerSec(at: 120)))
print(String(format: "4x MSAA HDR Naive vs Memoryless: %.2f MB/f (%.2f GB/s @60Hz, %.2f @120Hz) -> %.2f MB/f (%.2f GB/s @60Hz, %.2f @120Hz) [-%.1f%%]",
             msaaNaive.dramMBPerFrame, msaaNaive.bandwidthGBPerSec(at: 60), msaaNaive.bandwidthGBPerSec(at: 120),
             msaa4x32.dramMBPerFrame, msaa4x32.bandwidthGBPerSec(at: 60), msaa4x32.bandwidthGBPerSec(at: 120),
             msaaReduction * 100.0))

if failedChecks > 0 {
    print("FAILED: \(failedChecks) check(s)")
    exit(1)
}
print("all checks PASS")
