# crash-and-hang-watchdog-design

## What it is

The pure, dependency-free Swift logic core of a mobile game crash-context recorder and main-thread hang watchdog. It combines a pre-allocated, fixed-capacity circular breadcrumb ring buffer (O(1) zero-resize overwrite), a live `GameContext` snapshot (`scene`, `level`, `qualityTier`, `memoryMB`, `thermalState`), and a deterministic watchdog state machine driven by main-thread heartbeats and explicit watchdog timestamps that cleanly distinguishes `.healthy`, `.hitch` (>50 ms), `.softHang` (>=2.0 s), and `.fatalHang` (>=5.0 s) while suspending timing during `.backgrounded` and `.debuggerPaused` states so app switching never triggers false-positive hang alerts.

## When to use / when not

Use this to capture actionable crash and ANR/hang telemetry in shipping mobile games. Raw stack traces alone rarely explain why a frame stalled; pairing the hang detector with the last 32 gameplay breadcrumbs and live thermal/memory/scene state tells engineers immediately whether the freeze happened during shader compilation in `boss_arena` under `.serious` thermal pressure.

Do not use pure Swift heap types directly inside a POSIX `SIGSEGV`/`SIGBUS` signal handler. Signal handlers must only touch async-signal-safe primitives (pre-allocated C structs/buffers). In production, use this state machine on a dedicated watchdog thread (polling every ~100 ms) and flush the latest pre-formatted snapshot to a memory-mapped file whenever context changes or a hang fires.

## How it works

The watchdog separates **recording** (main thread) from **detection** (background watchdog ticker):

1. **Fixed-capacity ring buffer (`BreadcrumbRingBuffer`)**: Pre-allocates `Array(repeating: .empty, count: capacity)` once at init. `push(...)` overwrites `storage[writeIndex]` in place and advances `writeIndex = (writeIndex + 1) % capacity`, preserving exact chronological order (`oldest -> newest`) with constant memory and zero array shifting.
2. **Main-thread heartbeat (`recordHeartbeat(now:)`)**: Called once per frame. Computes `gap = now - lastHeartbeatTime`. If `gap` lies in `(hitchThreshold, softHangThreshold)`, increments `hitchCount`. If recovering from `.softHang`, logs a `"recovered_from_soft_hang"` breadcrumb and resets state to `.healthy`.
3. **Watchdog poll (`tickWatchdog(now:)`)**: Called periodically on a watchdog timer (for example every 100 ms) with monotonic uptime.
   - If `lifecycle != .active` (`.backgrounded` or `.debuggerPaused`), returns `nil` immediately without advancing stall state.
   - Otherwise computes `elapsed = now - lastHeartbeatTime`:
     - `elapsed <= 50 ms`: `.healthy`
     - `50 ms < elapsed < 2.0 s`: `.hitch` (transient, no report)
     - `2.0 s <= elapsed < 5.0 s`: `.softHang`, captures `HangReport` **once** for this stall
     - `elapsed >= 5.0 s`: `.fatalHang`, captures `HangReport` **once** with full ordered breadcrumbs + live `GameContext`
4. **Lifecycle baseline resync (`setLifecycle(_:now:)`)**: On transitioning back to `.active`, resets `lastHeartbeatTime = now` and clears transient stall flags so a 30-second background stay or 15-second debugger breakpoint produces zero false positives.

Thresholds and measured behavior (Apple Silicon laptop class):

| Parameter / Metric | Value | Status | Notes |
|---|---|---|---|
| `hitchThreshold` | `0.050 s` (50 ms) | GUESS | ~3 dropped frames at 60 Hz; noticeable frame stutter |
| `softHangThreshold` | `2.0 s` | GUESS | Long enough to ignore rare OS spikes; flags real player-visible freezes |
| `fatalHangThreshold` | `5.0 s` | GUESS | Matches mobile ANR / watchdog kill territory; captures full trail |
| `breadcrumbCapacity` | `32` to `64` entries | GUESS | Holds ~30-60 seconds of scene/gameplay transitions in a few KB |
| 600 frames at 16.6 ms (60 Hz) | `0` hitches, `0` hang reports | MEASURED | Stays `.healthy` across 10 s of simulated 60 fps gameplay |
| 30 s background + 15 s debugger pause | `0` false hangs, `0` false hitches | MEASURED | Lifecycle suspension + resume baseline resync eliminates false alarms |
| 100,000 ring-buffer `push` calls | `10.29 ms` (~9.7M pushes/s; ~0.74 ms hot cache) | MEASURED | Constant O(1) overwrite with fixed backing capacity (Apple Silicon laptop class) |

## Code walk-through

The O(1) ring-buffer overwrite and watchdog threshold state machine in `CrashHangWatchdog.swift`:

```swift
public mutating func push(
    timestamp: Double,
    category: BreadcrumbCategory,
    message: String,
    payload: Double = 0.0
) {
    storage[writeIndex] = Breadcrumb(
        timestamp: timestamp, category: category, message: message, payload: payload
    )
    writeIndex = (writeIndex + 1) % capacity
    if count < capacity { count += 1 }
    totalWritten += 1
}

@discardableResult
public mutating func tickWatchdog(now: Double) -> HangReport? {
    guard lifecycle == .active else { return nil }
    let elapsed = max(0.0, now - lastHeartbeatTime)

    if elapsed >= config.fatalHangThreshold {
        state = .fatalHang
        if !fatalHangCapturedForCurrentStall {
            fatalHangCapturedForCurrentStall = true
            fatalHangCount += 1
            return makeReport(severity: .fatalHang, now: now, stallDuration: elapsed)
        }
        return nil
    }
    if elapsed >= config.softHangThreshold {
        state = .softHang
        if !softHangCapturedForCurrentStall {
            softHangCapturedForCurrentStall = true
            softHangCount += 1
            return makeReport(severity: .softHang, now: now, stallDuration: elapsed)
        }
        return nil
    }
    state = elapsed > config.hitchThreshold ? .hitch : .healthy
    return nil
}
```

Separating `softHangCapturedForCurrentStall` and `fatalHangCapturedForCurrentStall` ensures a 6-second stall emits exactly one `.softHang` snapshot at 2.0 s and one `.fatalHang` snapshot at 5.0 s instead of flooding telemetry on every 100 ms watchdog poll.

## Pitfalls

1. **Forgetting to suspend the watchdog on app backgrounding.** iOS suspends your main thread the moment the player swipes home or answers a phone call. If you do not pause timing on `.backgrounded` and resync `lastHeartbeatTime = now` on `.active`, every player who returns after 10 seconds triggers a fake `.fatalHang`.
2. **Leaving the watchdog active under an attached debugger.** Pausing at an Xcode breakpoint freezes the main thread for minutes. Detect or enter `.debuggerPaused` so developer sessions never spam crash dashboards.
3. **Using wall-clock `Date()` instead of monotonic uptime.** NTP clock adjustments, timezone changes during flights, or manual device clock edits jump `Date()` forward or backward and create bogus multi-hour hang durations. Always feed monotonic uptime (such as `ProcessInfo.processInfo.systemUptime` or `mach_continuous_time`).
4. **Using `Array.removeFirst()` for breadcrumbs.** Shifting an array on every gameplay event turns O(1) logging into O(N) memory copies and can itself cause main-thread hitches when capacity is large. Use a fixed-capacity circular index.
5. **Capturing duplicate hang reports on every poll tick.** Polling at 100 ms during a 4-second stall without a per-stall latch produces 20 redundant snapshots for the exact same freeze and skews hang-rate KPIs.
6. **Allocating or locking heavily on the main thread when reading context.** In multi-threaded integration, protect `GameContext` and `BreadcrumbRingBuffer` with a lightweight non-blocking copy or `os_unfair_lock` kept strictly under a few microseconds so the watchdog never causes the stall it is trying to measure.

## How we test it

Compile and run the 12 self-contained checks with:

```sh
swiftc -O -swift-version 5 CrashHangWatchdog.swift main.swift -o /tmp/t_wd && /tmp/t_wd && rm -f /tmp/t_wd
```

The test suite verifies:
- `BreadcrumbRingBuffer` preserves exact chronological order up to capacity and overwrites oldest entries cleanly past capacity with constant `count`.
- 600 frames of 16.6 ms (60 Hz) heartbeats stay `.healthy` with 0 hitches and 0 hang reports.
- An 80 ms frame stall records 1 hitch without firing `.softHang`.
- A 2.5 s stall transitions to `.softHang` and captures a snapshot exactly once; heartbeat recovery resets cleanly to `.healthy`.
- A 5.5 s stall transitions to `.fatalHang` with the complete ordered breadcrumb trail and live `GameContext`.
- 30 s `.backgrounded` and 15 s `.debuggerPaused` periods produce zero false-positive hangs or hitches on resume.
- Text and JSON snapshot serializations contain exact scene/thermal/memory metadata and chronological breadcrumbs, and full replays are deterministic.

## Try this

1. Add a rolling histogram of hitch buckets (`50-100 ms`, `100-250 ms`, `250-500 ms`, `500 ms-2 s`) to `HangWatchdog` and assert exact bucket counts across a mixed frame-time trace.
2. Add a `sceneChange` convenience helper that simultaneously updates `context.scene`, `context.level`, and pushes a `.scene` breadcrumb, then verify the order of entries in `serializeJSON()`.
3. Simulate a loading screen where `softHangThreshold` temporarily relaxes from `2.0 s` to `4.0 s` (or logs a `.loading` context flag) and verify that a `2.8 s` synchronous asset load does not alert during boot while still alerting during gameplay.
