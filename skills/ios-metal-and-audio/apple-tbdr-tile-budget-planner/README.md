# Apple TBDR Tile Budget Planner

![TBDR tile memory and DRAM bandwidth chart](media/tbdr-budget.png)

## What it is

A pure-Swift render-pass analyzer and DRAM memory-bandwidth calculator built around Apple Silicon Tile-Based Deferred Rendering (TBDR). Given a render pass's resolution, attachment pixel formats, MSAA sample counts (`1x`, `2x`, `4x`), storage modes (`.privateDRAM` vs `.memoryless`), and load/store actions, it computes exact per-pixel on-chip tile memory, predicts `32x32` vs `16x16` tile-size step-downs against Apple GPU tile budgets (32 KB classic / 64 KB newer families), flags wasteful DRAM round-trips (`.load` on fullscreen passes, storing MSAA buffers, missing `.memoryless` opportunities), and calculates exact frame DRAM traffic in MB/frame and GB/s at 60 Hz and 120 Hz.

## When to use / when not

Use this planner during renderer architecture design, G-buffer layout reviews, and mobile thermal/battery optimization before writing Metal render-pass descriptors. Catching an accidental 4x MSAA `.store` or a `36 B/px` G-buffer step-down on paper takes seconds instead of hours in Xcode Metal System Trace.

Do not use this static calculator as a replacement for real GPU profiling on target iPhones and iPads. Hardware lossless framebuffer compression (AFBC/DCC), texture cache hit rates, and shader ALU bottlenecks all affect real wall-clock frame time beyond raw attachment load/store bandwidth.

## How it works

Apple Silicon GPUs split the framebuffer into small screen-space tiles (typically `32x32` = 1,024 pixels, stepping down to `16x16` = 256 pixels when per-pixel attachment bytes exceed on-chip tile memory). Every color, depth, stencil, and MSAA sample active in the pass shares that fast on-chip tile SRAM:

1. **Tile memory footprint:** `tileBytesPerPixel = sum(att.format.tileBytesPerSample * att.sampleCount)`. A `32x32` tile consumes `1024 * tileBytesPerPixel` bytes, so `1 B/px == 1 KB` per `32x32` tile. Exceeding the 32 KB budget (`> 32 B/px`) forces a step-down to `16x16` tiles (`256 * tileBytesPerPixel`, fitting up to `128 B/px` in 32 KB).
2. **DRAM read/write traffic:**
   - `.memoryless` attachments never allocate external DRAM and transfer `0` bytes for reads/writes (except a `1x` resolved output when paired with `.multisampleResolve`).
   - `.clear` and `.dontCare` load actions transfer `0` DRAM read bytes; `.load` reads `width * height * dramBytesPerSample * sampleCount`.
   - `.dontCare` store action writes `0` bytes; `.multisampleResolve` writes only `1x` resolved bytes; `.store` writes full `sampleCount` bytes.
3. **Bandwidth scaling:** `GB/s = totalDRAMBytes * refreshHz / 1e9`, so 120 Hz ProMotion consumes exact `2.0x` the DRAM bandwidth of 60 Hz.

At `1920x1080` (2,073,600 px), converting a naive 4x MSAA HDR pass (`.load` + `.storeAndMultisampleResolve` + `.store` depth) to Apple TBDR `.memoryless` + `.clear` + `.multisampleResolve` / `.dontCare` cuts DRAM traffic from `215.65 MB/frame` (`25.88 GB/s` at 120 Hz) down to `16.59 MB/frame` (`1.99 GB/s` at 120 Hz), a `92.3%` reduction.

| Scenario or Parameter (`1920x1080`) | Value | Kind | Notes |
|---|---|---|---|
| Classic / Newer GPU tile budget | `32 KB` / `64 KB` | GUESS (ref) | Architectural planning tiers (Apple7 classic vs Apple8+ newer; varies by SKU) |
| Target resolution | `1920x1080` | GUESS | Starting reference resolution; scale linearly for iPhone 3x (`2556x1179`) |
| Forward LDR (`BGRA8` + `D32`, TBDR) | `8 B/px`, `8.0 KB` (`32x32`) | MEASURED | `8.29 MB/frame` (`0.50 GB/s` @60 Hz, `1.00 GB/s` @120 Hz) |
| Forward HDR (`RGBA16F` + `D32`, Naive) | `12 B/px`, `12.0 KB` (`32x32`) | MEASURED | `49.77 MB/frame` (`2.99 GB/s` @60 Hz, `5.97 GB/s` @120 Hz) |
| Forward HDR (`RGBA16F` + `D32`, TBDR) | `12 B/px`, `12.0 KB` (`32x32`) | MEASURED | `16.59 MB/frame` (`1.00 GB/s` @60 Hz, `1.99 GB/s` @120 Hz), `-66.7%` DRAM |
| Heavy Deferred G-Buffer (`4x RGBA16F + D32`) | `36 B/px`, `36.0 KB` -> `16x16` | MEASURED | Exceeds 32 KB at 32x32; steps down to `16x16` (`9.0 KB`); `66.36 MB/f` (`7.96 GB/s` @120 Hz) |
| 4x MSAA HDR (Naive Load+Store) | `48 B/px`, `48.0 KB` -> `16x16` | MEASURED | `215.65 MB/frame` (`12.94 GB/s` @60 Hz, `25.88 GB/s` @120 Hz) |
| 4x MSAA HDR (Memoryless TBDR) | `48 B/px`, `48.0 KB` (`32x32` on 64 KB) | MEASURED | `16.59 MB/frame` (`1.00 GB/s` @60 Hz, `1.99 GB/s` @120 Hz), `-92.3%` DRAM |

(All numbers computed by `TBDRBudgetPlanner.swift` on an Apple Silicon laptop class machine.)

## Code walk-through

The analyzer sums per-pixel tile bytes across all attachments, calculates DRAM traffic per load/store/storage combination, and chooses the largest tile size that fits the target GPU tier:

```swift
let sampleDramBytes = Int64(att.format.dramBytesPerSample * att.sampleCount)
let resolveDramBytes = Int64((att.resolveFormat ?? att.format).dramBytesPerSample)

let readBytes: Int64
if att.storageMode == .memoryless {
    readBytes = 0
} else if att.loadAction == .load {
    readBytes = pixels * sampleDramBytes
    if pass.isFullscreenPass {
        warnings.append(.unnecessaryLoad(
            attachment: att.name, wastedMB: Double(readBytes) / 1_000_000.0
        ))
    }
} else {
    readBytes = 0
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
        from: .tile32x32, to: .tile16x16,
        tile32KB: Double(tile32Bytes) / 1024.0, budgetKB: Double(budget) / 1024.0
    ))
} else {
    selectedTile = .spillExceeded
}
```

Notice why `4x MSAA HDR` (`48 B/px`) is almost free in DRAM bandwidth on Apple Silicon when configured correctly: the 4x color and 4x depth buffers stay completely inside tile memory (`.memoryless`), resolve to a 1x `RGBA16F` target on chip, and write only `8 B/px` (`16.59 MB`) out to DRAM.

## Pitfalls

1. **Leaving `loadAction = .load` on fullscreen passes.** Defaulting render-pass descriptors to `.load` forces the TBDR GPU to fetch the entire previous frame's color and depth buffers from DRAM into every tile before shading a single pixel, wasting `33 MB/frame` (`4 GB/s` at 120 Hz) on Forward HDR.
2. **Storing single-pass depth buffers to DRAM.** If depth is only needed during the main geometry pass (not sampled later by SSAO or water refraction), forgetting `storageMode = .memoryless` and `storeAction = .dontCare` burns `8.29 MB/frame` of DRAM writes and keeps an unnecessary 8 MB depth texture resident in RAM.
3. **Using `.storeAndMultisampleResolve` instead of `.multisampleResolve`.** Storing the full 4x MSAA texture alongside the 1x resolve writes `5x` the bytes (`82.9 MB` instead of `16.6 MB` at 1080p HDR) and destroys battery life on 120 Hz ProMotion displays.
4. **Packing desktop-style 4x `RGBA16F` G-buffers blindly on mobile.** Four `RGBA16F` render targets plus `depth32Float` hits `36 B/px` (`36 KB` at `32x32`), crossing the 32 KB tile limit and forcing smaller tiles. Pack albedo + roughness into `RGBA8` (`4 B`), normals into `RGB10A2` (`4 B`), and do lighting inside a single TBDR tile-shader pass with `.memoryless` G-buffer targets so G-buffer DRAM writes drop to zero.
5. **Pairing `.memoryless` with `.load` or `.store`.** Memoryless textures have no DRAM backing on iOS/Apple Silicon; requesting `.load` or `.store` triggers Metal API validation failures at runtime.

## How we test it

Compile and run all 12 checks:

```bash
swiftc -O -swift-version 5 TBDRBudgetPlanner.swift main.swift -o /tmp/t_tbdr && /tmp/t_tbdr && rm -f /tmp/t_tbdr
```

Regenerate the chart from live Swift `--dump` data:

```bash
python3 -B render.py
```

The test suite verifies exact Metal pixel format sizes (`r8`, `depth16`, `bgra8`, `depth32`, `rgba16f`, `depth32_stencil8`), exact `8 B/px` Forward LDR tile footprint, 4x MSAA scaling and `32x32 -> 16x16` step-down behavior across 32 KB vs 64 KB tiers, `0`-byte DRAM traffic for `.memoryless` + `.dontCare` depth, `>60%` (`92.3%`) DRAM reduction from memoryless MSAA resolve, `.unnecessaryLoad` diagnostics, `36 B/px` G-buffer step-down, exact `2x` 120 Hz vs 60 Hz scaling, `.memorylessOpportunity` and `.invalidMemorylessAction` diagnostics, `144 B/px` tile overflow detection, and strict determinism.

## Try this

1. **Compact the Deferred G-Buffer into 32 KB at `32x32`:** Replace two of the `rgba16Float` attachments in `heavyDeferredGBuffer` with `rgba8Unorm` (`4 B`) and `rgb10a2Unorm` (`4 B`), mark the G-buffer targets `.memoryless` + `.dontCare` (modeling an Apple TBDR single-pass tile-shader deferred pipeline), and verify both `selectedTileSize == .tile32x32` and total DRAM dropping to only the final resolved color output.
2. **Test iPhone 3x ProMotion resolution:** Change `width = 2556, height = 1179` in `main.swift` and compare 120 Hz GB/s for `4x MSAA HDR (Naive)` vs `4x MSAA HDR (Memoryless)` against typical mobile LPDDR5 sustained budgets.
3. **Evaluate `depth16Unorm` vs `depth32Float`:** Switch `msaa4xHDR` depth from `.depth32Float` (`4 B`) to `.depth16Unorm` (`2 B`) and measure how much tile SRAM is freed per pixel (`48 B/px -> 40 B/px`).
