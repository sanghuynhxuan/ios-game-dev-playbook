import Foundation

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

// 1. Every semantic GameFeedbackEvent maps to a valid FeedbackBundle
do {
    let catalog = defaultFeedbackCatalog()
    let allMapped = GameFeedbackEvent.allCases.allSatisfy { event in
        guard let b = catalog[event] else { return false }
        return !b.sound.cueID.isEmpty && b.sound.durationSec > 0 && b.cooldownSec > 0 &&
               b.sound.baseGain > 0 && b.sound.baseGain <= 1.0
    }
    check(allMapped && catalog.count == GameFeedbackEvent.allCases.count,
          "every semantic event (\(GameFeedbackEvent.allCases.count) total) maps to a valid FeedbackBundle")
}

// 2. muteSFX strips sound cues while keeping haptics and visual hints
do {
    var d = FeedbackDispatcher(toggles: FeedbackUserToggles(muteSFX: true, hapticsEnabled: true, reduceMotion: false))
    let out = d.trigger(.hitHeavy)
    check(out.accepted && out.sound == nil && out.haptic != nil && (out.visual?.shakeAmplitude ?? 0) > 0,
          "muteSFX strips audio cue while preserving haptic and visual cues")
}

// 3. hapticsEnabled=false strips haptics while keeping audio
do {
    var d = FeedbackDispatcher(toggles: FeedbackUserToggles(muteSFX: false, hapticsEnabled: false, reduceMotion: false))
    let out = d.trigger(.crit)
    check(out.accepted && out.sound != nil && out.haptic == nil,
          "hapticsEnabled=false suppresses haptics while emitting audio")
}

// 4. reduceMotion zeroes flash and shake hints while preserving audio, haptics, and hitstop timing
do {
    var d = FeedbackDispatcher(toggles: FeedbackUserToggles(muteSFX: false, hapticsEnabled: true, reduceMotion: true))
    let out = d.trigger(.bossDeath)
    check(out.accepted && out.sound != nil && out.haptic != nil &&
          out.visual?.flashAlpha == 0.0 && out.visual?.shakeAmplitude == 0.0 &&
          abs((out.visual?.hitstopSec ?? 0.0) - 0.10) < 1e-9,
          "reduceMotion zeroes flashAlpha and shakeAmplitude while keeping hitstopSec intact")
}

// 5. Rapid coin pickups obey per-event cooldown (60ms)
do {
    var d = FeedbackDispatcher()
    let first = d.trigger(.coin)
    d.step(dt: 0.02)
    let second = d.trigger(.coin) // 20ms < 60ms cooldown
    d.step(dt: 0.05)              // 70ms >= 60ms cooldown
    let third = d.trigger(.coin)
    check(first.accepted && !second.accepted && second.droppedReason == "cooldown" && third.accepted && d.stats.droppedCooldown == 1,
          "rapid coin pickup inside 60ms cooldown is dropped and re-enabled after cooldown")
}

// 6. Global haptic min-interval prevents muddy back-to-back buzzes across different events
do {
    var d = FeedbackDispatcher(config: FeedbackDispatcherConfig(hapticMinIntervalSec: 0.05, hapticMaxPerSecond: 20, maxActiveAudioVoices: 8))
    let o1 = d.trigger(.coin)
    d.step(dt: 0.01) // 10ms < 50ms global min interval
    let o2 = d.trigger(.hitLight)
    d.step(dt: 0.05) // 60ms >= 50ms global min interval
    let o3 = d.trigger(.uiTap)
    check(o1.haptic != nil && o2.sound != nil && o2.haptic == nil && o3.haptic != nil && d.stats.hapticsRateLimited == 1,
          "global haptic min-interval drops dense cross-event buzz while still allowing audio")
}

// 7. Global haptic per-second sliding cap bounds sustained bursts
do {
    var d = FeedbackDispatcher(config: FeedbackDispatcherConfig(hapticMinIntervalSec: 0.02, hapticMaxPerSecond: 5, maxActiveAudioVoices: 16))
    let events: [GameFeedbackEvent] = [.coin, .uiTap, .hitLight, .hitHeavy, .crit, .levelUp, .error]
    var emitted = 0
    for i in 0..<10 {
        let ev = events[i % events.count]
        let out = d.trigger(ev)
        if out.haptic != nil { emitted += 1 }
        d.step(dt: 0.08) // Total span = 0.80s (< 1.0s window)
    }
    let capped = (emitted == 5 && d.stats.hapticsEmitted == 5)
    // Advance past 1.0s so the earliest timestamps slide out of the window.
    d.step(dt: 0.35)
    let afterWindow = d.trigger(.bossDeath)
    check(capped && afterWindow.haptic != nil,
          "sliding 1-second haptic rate cap stops burst at 5/sec and recovers after window slides")
}

// 8. Audio voice budget steals lowest-priority voice for high-priority boss death
do {
    var d = FeedbackDispatcher(config: FeedbackDispatcherConfig(hapticMinIntervalSec: 0.0, hapticMaxPerSecond: 100, maxActiveAudioVoices: 3))
    // Fill all 3 voices with low/medium priority long-ish sounds
    _ = d.trigger(.footstep) // priority 10, dur 0.12
    d.step(dt: 0.01)
    _ = d.trigger(.coin)     // priority 30, dur 0.22
    d.step(dt: 0.01)
    _ = d.trigger(.hitLight) // priority 50, dur 0.18
    check(d.activeVoices.count == 3, "audio voice pool fills to exact cap of 3")

    // Trigger bossDeath (priority 100) -> must steal footstep (priority 10)
    let bossOut = d.trigger(.bossDeath)
    let hasBoss = d.activeVoices.contains { $0.cueID == "sfx_boss_death" }
    let lostFootstep = !d.activeVoices.contains { $0.cueID == "sfx_footstep" }
    check(bossOut.voiceStolen && bossOut.sound?.stoleVoiceFrom == "sfx_footstep" &&
          d.activeVoices.count == 3 && hasBoss && lostFootstep,
          "high-priority bossDeath steals lowest-priority voice (sfx_footstep) when pool is full")
}

// 9. Low-priority sound is dropped when voice pool is filled with higher-priority sounds
do {
    var d = FeedbackDispatcher(config: FeedbackDispatcherConfig(maxActiveAudioVoices: 2))
    _ = d.trigger(.bossDeath) // prio 100
    _ = d.trigger(.levelUp)   // prio 90
    let low = d.trigger(.footstep) // prio 10
    check(low.accepted && low.sound == nil && !low.voiceStolen && d.stats.soundsDroppedBudget == 1,
          "low-priority footstep is dropped without stealing higher-priority voices")
}

// 10. Seeded pitch jitter stays strictly within declared semitone range and shows real variance
do {
    var d = FeedbackDispatcher(seed: 0x1234_5678)
    let maxRange = defaultFeedbackCatalog()[.coin]!.sound.pitchJitterSemitones
    var pitches: [Double] = []
    for _ in 0..<40 {
        let out = d.trigger(.coin)
        if let p = out.sound?.pitchSemitones { pitches.append(p) }
        d.step(dt: 0.10)
    }
    let withinBounds = pitches.allSatisfy { abs($0) <= maxRange + 1e-9 }
    let spread = (pitches.max() ?? 0) - (pitches.min() ?? 0)
    check(pitches.count == 40 && withinBounds && spread > maxRange,
          "seeded pitch jitter stays within +/-\(maxRange) semitones (spread=\(String(format: "%.2f", spread)))")
}

// 11. Determinism across identical seeded runs
func runCombatBurst() -> (FeedbackStats, [Double]) {
    var d = FeedbackDispatcher(seed: 0xCAFE_BABE_42)
    let script: [(Double, GameFeedbackEvent)] = [
        (0.00, .footstep), (0.03, .hitLight), (0.03, .coin),
        (0.04, .hitHeavy), (0.04, .crit), (0.05, .coin),
        (0.06, .bossDeath), (0.10, .levelUp)
    ]
    var pitches: [Double] = []
    for (dt, ev) in script {
        d.step(dt: dt)
        let out = d.trigger(ev)
        if let p = out.sound?.pitchSemitones { pitches.append(p) }
    }
    return (d.stats, pitches)
}

do {
    let a = runCombatBurst()
    let b = runCombatBurst()
    check(a.0 == b.0 && a.1 == b.1 && !a.1.isEmpty,
          "identical seeded runs produce bit-identical stats and pitch jitter sequences")
}

// Benchmark for README
do {
    let start = ProcessInfo.processInfo.systemUptime
    var d = FeedbackDispatcher(seed: 42)
    let all = GameFeedbackEvent.allCases
    let iterations = 20_000
    for i in 0..<iterations {
        d.step(dt: 0.016)
        _ = d.trigger(all[i % all.count])
    }
    let ms = (ProcessInfo.processInfo.systemUptime - start) * 1000.0
    print(String(format: "benchmark: %d trigger+step ops in %.2f ms (sounds=%d haptics=%d stolen=%d rateLimited=%d)",
                 iterations, ms, d.stats.soundsEmitted, d.stats.hapticsEmitted,
                 d.stats.voicesStolen, d.stats.hapticsRateLimited))
}

print("checks: \(passed) passed, \(failed) failed")
if failed > 0 {
    exit(1)
}
print("all checks PASS")
