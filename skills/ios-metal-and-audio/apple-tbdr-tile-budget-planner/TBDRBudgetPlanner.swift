import Foundation

/// Common Metal pixel formats with on-chip tile footprint and DRAM footprint per sample.
public enum PixelFormat: String, CaseIterable {
    case r8Unorm = "r8Unorm"
    case rg8Unorm = "rg8Unorm"
    case bgra8Unorm = "bgra8Unorm"
    case rgba8Unorm = "rgba8Unorm"
    case rgb10a2Unorm = "rgb10a2Unorm"
    case rgba16Float = "rgba16Float"
    case rgba32Float = "rgba32Float"
    case depth16Unorm = "depth16Unorm"
    case depth32Float = "depth32Float"
    case depth32Float_stencil8 = "depth32Float_stencil8"

    /// Bytes consumed per sample in on-chip TBDR tile memory.
    /// `depth32Float_stencil8` packs to 5 B logically on-chip (4 B depth + 1 B stencil),
    /// while DRAM backing is typically padded to 8 B alignment (5 to 8 B across hardware).
    public var tileBytesPerSample: Int {
        switch self {
        case .r8Unorm: return 1
        case .rg8Unorm: return 2
        case .bgra8Unorm, .rgba8Unorm, .rgb10a2Unorm: return 4
        case .rgba16Float: return 8
        case .rgba32Float: return 16
        case .depth16Unorm: return 2
        case .depth32Float: return 4
        case .depth32Float_stencil8: return 5
        }
    }

    /// Bytes transferred per sample when backed by external DRAM.
    public var dramBytesPerSample: Int {
        switch self {
        case .depth32Float_stencil8: return 8
        default: return tileBytesPerSample
        }
    }
}

public enum AttachmentRole: Equatable {
    case color(index: Int)
    case depth
    case depthStencil

    public var isDepthLike: Bool {
        switch self {
        case .color: return false
        case .depth, .depthStencil: return true
        }
    }
}

public enum AttachmentStorageMode: String, Equatable {
    case privateDRAM = "private"
    case memoryless = "memoryless"
}

public enum AttachmentLoadAction: String, Equatable {
    case dontCare = "dontCare"
    case clear = "clear"
    case load = "load"
}

public enum AttachmentStoreAction: String, Equatable {
    case dontCare = "dontCare"
    case store = "store"
    case multisampleResolve = "multisampleResolve"
    case storeAndMultisampleResolve = "storeAndMultisampleResolve"
}

public struct AttachmentSpec: Equatable {
    public let name: String
    public let role: AttachmentRole
    public let format: PixelFormat
    public let sampleCount: Int
    public let storageMode: AttachmentStorageMode
    public let loadAction: AttachmentLoadAction
    public let storeAction: AttachmentStoreAction
    public let resolveFormat: PixelFormat?

    public init(
        name: String,
        role: AttachmentRole,
        format: PixelFormat,
        sampleCount: Int = 1,
        storageMode: AttachmentStorageMode = .privateDRAM,
        loadAction: AttachmentLoadAction = .clear,
        storeAction: AttachmentStoreAction = .store,
        resolveFormat: PixelFormat? = nil
    ) {
        precondition(sampleCount == 1 || sampleCount == 2 || sampleCount == 4, "sampleCount must be 1, 2, or 4")
        self.name = name
        self.role = role
        self.format = format
        self.sampleCount = sampleCount
        self.storageMode = storageMode
        self.loadAction = loadAction
        self.storeAction = storeAction
        self.resolveFormat = resolveFormat
    }

    /// On-chip tile memory footprint for one pixel (all MSAA samples included).
    public var tileBytesPerPixel: Int {
        format.tileBytesPerSample * sampleCount
    }
}

/// Architectural reference tile-memory tiers for Apple GPUs.
/// Exact SKU tile-memory limits vary across Metal GPU families (treat as planning reference).
public enum AppleGPUTier: String, Equatable {
    case classic32KB = "Apple7 / Classic (32 KB tile)"
    case modern64KB = "Apple8+ / Newer (64 KB tile)"

    public var tileBudgetBytes: Int {
        switch self {
        case .classic32KB: return 32 * 1024
        case .modern64KB: return 64 * 1024
        }
    }
}

public enum TileSize: Int, Equatable {
    case tile32x32 = 32
    case tile16x16 = 16
    case spillExceeded = 0

    public var pixelsPerTile: Int { rawValue * rawValue }
    public var label: String {
        switch self {
        case .tile32x32: return "32x32"
        case .tile16x16: return "16x16"
        case .spillExceeded: return "EXCEEDED"
        }
    }
}

public enum TBDRWarning: Equatable {
    case unnecessaryLoad(attachment: String, wastedMB: Double)
    case wastefulMSAAStore(attachment: String, wastedMB: Double)
    case memorylessOpportunity(attachment: String, savedRAMMB: Double)
    case tileSizeStepDown(from: TileSize, to: TileSize, tile32KB: Double, budgetKB: Double)
    case tileBudgetExceeded(tile16KB: Double, budgetKB: Double)
    case invalidMemorylessAction(attachment: String, reason: String)
}

public struct RenderPassSpec: Equatable {
    public let name: String
    public let width: Int
    public let height: Int
    public let isFullscreenPass: Bool
    public let attachments: [AttachmentSpec]

    public init(
        name: String,
        width: Int = 1920,
        height: Int = 1080,
        isFullscreenPass: Bool = true,
        attachments: [AttachmentSpec]
    ) {
        precondition(width > 0 && height > 0, "resolution must be positive")
        self.name = name
        self.width = width
        self.height = height
        self.isFullscreenPass = isFullscreenPass
        self.attachments = attachments
    }

    public var pixelCount: Int { width * height }
}

public struct AttachmentTraffic: Equatable {
    public let name: String
    public let tileBytesPerPixel: Int
    public let dramReadBytes: Int64
    public let dramWriteBytes: Int64
    public var dramTotalBytes: Int64 { dramReadBytes + dramWriteBytes }
}

public struct PassAnalysisReport: Equatable {
    public let passName: String
    public let width: Int
    public let height: Int
    public let gpuTier: AppleGPUTier
    public let totalTileBytesPerPixel: Int
    public let tileBytesAt32x32: Int
    public let tileBytesAt16x16: Int
    public let selectedTileSize: TileSize
    public let perAttachment: [AttachmentTraffic]
    public let totalDRAMReadBytes: Int64
    public let totalDRAMWriteBytes: Int64
    public let totalDRAMBytes: Int64
    public let warnings: [TBDRWarning]

    /// Decimal megabytes per frame (1 MB = 1,000,000 bytes, matching DRAM spec sheets).
    public var dramMBPerFrame: Double {
        Double(totalDRAMBytes) / 1_000_000.0
    }

    /// Bandwidth in decimal GB/s at `refreshHz` (1 GB = 1,000,000,000 bytes).
    public func bandwidthGBPerSec(at refreshHz: Int) -> Double {
        Double(totalDRAMBytes) * Double(refreshHz) / 1_000_000_000.0
    }
}

public struct TBDRBudgetPlanner {
    public init() {}

    public func analyze(pass: RenderPassSpec, gpuTier: AppleGPUTier = .classic32KB) -> PassAnalysisReport {
        let pixels = Int64(pass.pixelCount)
        var totalTileBpp = 0
        var totalRead: Int64 = 0
        var totalWrite: Int64 = 0
        var breakdown: [AttachmentTraffic] = []
        var warnings: [TBDRWarning] = []

        for att in pass.attachments {
            let tileBpp = att.tileBytesPerPixel
            totalTileBpp += tileBpp

            let sampleDramBytes = Int64(att.format.dramBytesPerSample * att.sampleCount)
            let resolveDramBytes = Int64((att.resolveFormat ?? att.format).dramBytesPerSample)

            // Validate memoryless actions.
            if att.storageMode == .memoryless {
                if att.loadAction == .load {
                    warnings.append(.invalidMemorylessAction(
                        attachment: att.name,
                        reason: "memoryless attachment cannot use loadAction .load"
                    ))
                }
                if att.storeAction == .store || att.storeAction == .storeAndMultisampleResolve {
                    warnings.append(.invalidMemorylessAction(
                        attachment: att.name,
                        reason: "memoryless attachment cannot use storeAction .\(att.storeAction.rawValue)"
                    ))
                }
            }

            // Compute DRAM read traffic.
            let readBytes: Int64
            if att.storageMode == .memoryless {
                readBytes = 0
            } else if att.loadAction == .load {
                readBytes = pixels * sampleDramBytes
                if pass.isFullscreenPass {
                    warnings.append(.unnecessaryLoad(
                        attachment: att.name,
                        wastedMB: Double(readBytes) / 1_000_000.0
                    ))
                }
            } else {
                readBytes = 0
            }

            // Compute DRAM write traffic.
            let writeBytes: Int64
            switch att.storeAction {
            case .dontCare:
                writeBytes = 0
            case .store:
                writeBytes = att.storageMode == .memoryless ? 0 : (pixels * sampleDramBytes)
                if att.sampleCount > 1 && att.storageMode == .privateDRAM {
                    let saved = Double(pixels * (sampleDramBytes - resolveDramBytes)) / 1_000_000.0
                    warnings.append(.wastefulMSAAStore(attachment: att.name, wastedMB: saved))
                }
            case .multisampleResolve:
                writeBytes = pixels * resolveDramBytes
            case .storeAndMultisampleResolve:
                let msaaWrite = att.storageMode == .memoryless ? 0 : (pixels * sampleDramBytes)
                writeBytes = msaaWrite + pixels * resolveDramBytes
                if att.sampleCount > 1 && att.storageMode == .privateDRAM {
                    warnings.append(.wastefulMSAAStore(
                        attachment: att.name,
                        wastedMB: Double(msaaWrite) / 1_000_000.0
                    ))
                }
            }

            // Flag memoryless opportunities for single-pass depth or resolved MSAA targets.
            if att.storageMode == .privateDRAM {
                let isTransientDepth = att.role.isDepthLike && att.loadAction != .load && att.storeAction == .dontCare
                let isTransientMSAA = att.sampleCount > 1 && att.loadAction != .load && att.storeAction == .multisampleResolve
                if isTransientDepth || isTransientMSAA {
                    let ramMB = Double(pixels * sampleDramBytes) / 1_000_000.0
                    warnings.append(.memorylessOpportunity(attachment: att.name, savedRAMMB: ramMB))
                }
            }

            totalRead += readBytes
            totalWrite += writeBytes
            breakdown.append(AttachmentTraffic(
                name: att.name,
                tileBytesPerPixel: tileBpp,
                dramReadBytes: readBytes,
                dramWriteBytes: writeBytes
            ))
        }

        let tile32Bytes = totalTileBpp * TileSize.tile32x32.pixelsPerTile
        let tile16Bytes = totalTileBpp * TileSize.tile16x16.pixelsPerTile
        let budget = gpuTier.tileBudgetBytes

        let selectedTile: TileSize
        if tile32Bytes <= budget {
            selectedTile = .tile32x32
        } else if tile16Bytes <= budget {
            selectedTile = .tile16x16
            warnings.append(.tileSizeStepDown(
                from: .tile32x32,
                to: .tile16x16,
                tile32KB: Double(tile32Bytes) / 1024.0,
                budgetKB: Double(budget) / 1024.0
            ))
        } else {
            selectedTile = .spillExceeded
            warnings.append(.tileBudgetExceeded(
                tile16KB: Double(tile16Bytes) / 1024.0,
                budgetKB: Double(budget) / 1024.0
            ))
        }

        return PassAnalysisReport(
            passName: pass.name,
            width: pass.width,
            height: pass.height,
            gpuTier: gpuTier,
            totalTileBytesPerPixel: totalTileBpp,
            tileBytesAt32x32: tile32Bytes,
            tileBytesAt16x16: tile16Bytes,
            selectedTileSize: selectedTile,
            perAttachment: breakdown,
            totalDRAMReadBytes: totalRead,
            totalDRAMWriteBytes: totalWrite,
            totalDRAMBytes: totalRead + totalWrite,
            warnings: warnings
        )
    }
}

/// Standard preset render passes for testing and chart generation (1920x1080 default).
public enum TBDRPresets {
    public static func forwardLDR(width: Int = 1920, height: Int = 1080, memorylessDepth: Bool = true) -> RenderPassSpec {
        RenderPassSpec(
            name: "Forward LDR",
            width: width,
            height: height,
            attachments: [
                AttachmentSpec(name: "color0", role: .color(index: 0), format: .bgra8Unorm, sampleCount: 1,
                               storageMode: .privateDRAM, loadAction: .clear, storeAction: .store),
                AttachmentSpec(name: "depth", role: .depth, format: .depth32Float, sampleCount: 1,
                               storageMode: memorylessDepth ? .memoryless : .privateDRAM,
                               loadAction: .clear, storeAction: memorylessDepth ? .dontCare : .store)
            ]
        )
    }

    public static func forwardHDR(width: Int = 1920, height: Int = 1080, naiveLoadStore: Bool = false) -> RenderPassSpec {
        RenderPassSpec(
            name: naiveLoadStore ? "Forward HDR (Naive)" : "Forward HDR (TBDR)",
            width: width,
            height: height,
            attachments: [
                AttachmentSpec(name: "hdrColor", role: .color(index: 0), format: .rgba16Float, sampleCount: 1,
                               storageMode: .privateDRAM,
                               loadAction: naiveLoadStore ? .load : .clear,
                               storeAction: .store),
                AttachmentSpec(name: "depth", role: .depth, format: .depth32Float, sampleCount: 1,
                               storageMode: naiveLoadStore ? .privateDRAM : .memoryless,
                               loadAction: naiveLoadStore ? .load : .clear,
                               storeAction: naiveLoadStore ? .store : .dontCare)
            ]
        )
    }

    public static func msaa4xHDR(width: Int = 1920, height: Int = 1080, naiveLoadStore: Bool = false) -> RenderPassSpec {
        RenderPassSpec(
            name: naiveLoadStore ? "4x MSAA HDR (Naive)" : "4x MSAA HDR (Memoryless)",
            width: width,
            height: height,
            attachments: [
                AttachmentSpec(name: "msaaColor", role: .color(index: 0), format: .rgba16Float, sampleCount: 4,
                               storageMode: naiveLoadStore ? .privateDRAM : .memoryless,
                               loadAction: naiveLoadStore ? .load : .clear,
                               storeAction: naiveLoadStore ? .storeAndMultisampleResolve : .multisampleResolve),
                AttachmentSpec(name: "msaaDepth", role: .depth, format: .depth32Float, sampleCount: 4,
                               storageMode: naiveLoadStore ? .privateDRAM : .memoryless,
                               loadAction: naiveLoadStore ? .load : .clear,
                               storeAction: naiveLoadStore ? .store : .dontCare)
            ]
        )
    }

    public static func heavyDeferredGBuffer(width: Int = 1920, height: Int = 1080, naiveLoadStore: Bool = false) -> RenderPassSpec {
        let load: AttachmentLoadAction = naiveLoadStore ? .load : .clear
        let depthStore: AttachmentStoreAction = naiveLoadStore ? .store : .dontCare
        return RenderPassSpec(
            name: "Heavy Deferred G-Buffer",
            width: width,
            height: height,
            attachments: [
                AttachmentSpec(name: "albedoSpec", role: .color(index: 0), format: .rgba16Float, loadAction: load, storeAction: .store),
                AttachmentSpec(name: "normalRough", role: .color(index: 1), format: .rgba16Float, loadAction: load, storeAction: .store),
                AttachmentSpec(name: "emissiveAO", role: .color(index: 2), format: .rgba16Float, loadAction: load, storeAction: .store),
                AttachmentSpec(name: "motionMeta", role: .color(index: 3), format: .rgba16Float, loadAction: load, storeAction: .store),
                AttachmentSpec(name: "depth", role: .depth, format: .depth32Float,
                               storageMode: naiveLoadStore ? .privateDRAM : .memoryless,
                               loadAction: load, storeAction: depthStore)
            ]
        )
    }
}
