import Foundation

/// Deterministic SplitMix64 PRNG for reproducible pitch/gain micro-variation.
public struct SplitMix64: Sendable {
    private var state: UInt64

    public init(seed: UInt64) {
        self.state = seed
    }

    public mutating func nextUInt64() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }

    /// Returns a uniform Double in [-1.0, 1.0].
    public mutating func nextSignedUnit() -> Double {
        let u = Double(nextUInt64() >> 11) / Double(1 << 53)
        return u * 2.0 - 1.0
    }
}

/// Semantic gameplay feedback events decoupled from raw sound files or haptic hardware patterns.
public enum GameFeedbackEvent: String, CaseIterable, Codable, Sendable {
    case footstep
    case coin
    case uiTap
    case hitLight
    case hitHeavy
    case crit
    case bossDeath
    case levelUp
    case error
}

/// Feedback intensity tier used for designer balance and budgeting.
public enum JuiceTier: Int, Comparable, Codable, Sendable {
    case subtle = 0
    case tactile = 1
    case punchy = 2
    case signature = 3

    public static func < (lhs: JuiceTier, rhs: JuiceTier) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// Abstract haptic waveform token mapped onto platform haptics at the engine boundary.
public enum HapticPattern: String, Codable, Sendable {
    case none
    case lightTick
    case mediumImpact
    case heavyThud
    case doubleTap
    case successRamp
    case errorBuzz
}

public struct SoundSpec: Equatable, Sendable {
    public let cueID: String
    public let baseGain: Double
    public let pitchJitterSemitones: Double
    public let gainJitterDb: Double
    public let durationSec: Double
    public let priority: Int
}

public struct HapticSpec: Equatable, Sendable {
    public let pattern: HapticPattern
    public let intensity: Double
    public let sharpness: Double
    public let priority: Int
}

public struct VisualHintSpec: Equatable, Sendable {
    public let flashAlpha: Double
    public let shakeAmplitude: Double
    public let hitstopSec: Double
}

/// Complete multimodal recipe for one semantic gameplay event.
public struct FeedbackBundle: Equatable, Sendable {
    public let event: GameFeedbackEvent
    public let tier: JuiceTier
    public let cooldownSec: Double
    public let sound: SoundSpec
    public let haptic: HapticSpec
    public let visual: VisualHintSpec
}

/// Player accessibility and audio/haptic preferences.
public struct FeedbackUserToggles: Equatable, Codable, Sendable {
    public var muteSFX: Bool
    public var hapticsEnabled: Bool
    public var reduceMotion: Bool

    public init(muteSFX: Bool = false, hapticsEnabled: Bool = true, reduceMotion: Bool = false) {
        self.muteSFX = muteSFX
        self.hapticsEnabled = hapticsEnabled
        self.reduceMotion = reduceMotion
    }
}

/// Rate-limit and voice-budget settings for the feedback dispatcher.
public struct FeedbackDispatcherConfig: Sendable {
    public var hapticMinIntervalSec: Double
    public var hapticMaxPerSecond: Int
    public var maxActiveAudioVoices: Int

    public init(
        hapticMinIntervalSec: Double = 0.045,
        hapticMaxPerSecond: Int = 12,
        maxActiveAudioVoices: Int = 6
    ) {
        self.hapticMinIntervalSec = max(0.0, hapticMinIntervalSec)
        self.hapticMaxPerSecond = max(1, hapticMaxPerSecond)
        self.maxActiveAudioVoices = max(1, maxActiveAudioVoices)
    }
}

public struct ScheduledSoundCue: Equatable, Sendable {
    public let time: Double
    public let event: GameFeedbackEvent
    public let cueID: String
    public let pitchSemitones: Double
    public let gain: Double
    public let priority: Int
    public let endTime: Double
    public let stoleVoiceFrom: String?
}

public struct ScheduledHapticCue: Equatable, Sendable {
    public let time: Double
    public let event: GameFeedbackEvent
    public let pattern: HapticPattern
    public let intensity: Double
    public let sharpness: Double
    public let priority: Int
}

public struct ScheduledVisualHint: Equatable, Sendable {
    public let time: Double
    public let event: GameFeedbackEvent
    public let flashAlpha: Double
    public let shakeAmplitude: Double
    public let hitstopSec: Double
}

public struct DispatchOutcome: Equatable, Sendable {
    public let accepted: Bool
    public let droppedReason: String?
    public let sound: ScheduledSoundCue?
    public let haptic: ScheduledHapticCue?
    public let visual: ScheduledVisualHint?
    public let voiceStolen: Bool
}

public struct FeedbackStats: Equatable, Sendable {
    public var triggered: Int = 0
    public var droppedCooldown: Int = 0
    public var soundsEmitted: Int = 0
    public var soundsDroppedBudget: Int = 0
    public var voicesStolen: Int = 0
    public var hapticsEmitted: Int = 0
    public var hapticsRateLimited: Int = 0
}

/// Default semantic feedback catalog tuned for mobile action games.
public func defaultFeedbackCatalog() -> [GameFeedbackEvent: FeedbackBundle] {
    let bundles: [FeedbackBundle] = [
        FeedbackBundle(
            event: .footstep, tier: .subtle, cooldownSec: 0.14,
            sound: SoundSpec(cueID: "sfx_footstep", baseGain: 0.30, pitchJitterSemitones: 1.5, gainJitterDb: 1.5, durationSec: 0.12, priority: 10),
            haptic: HapticSpec(pattern: .none, intensity: 0.0, sharpness: 0.0, priority: 0),
            visual: VisualHintSpec(flashAlpha: 0.0, shakeAmplitude: 0.0, hitstopSec: 0.0)
        ),
        FeedbackBundle(
            event: .coin, tier: .tactile, cooldownSec: 0.06,
            sound: SoundSpec(cueID: "sfx_coin", baseGain: 0.65, pitchJitterSemitones: 2.0, gainJitterDb: 1.0, durationSec: 0.22, priority: 30),
            haptic: HapticSpec(pattern: .lightTick, intensity: 0.45, sharpness: 0.85, priority: 25),
            visual: VisualHintSpec(flashAlpha: 0.08, shakeAmplitude: 0.0, hitstopSec: 0.0)
        ),
        FeedbackBundle(
            event: .uiTap, tier: .tactile, cooldownSec: 0.04,
            sound: SoundSpec(cueID: "sfx_ui_tap", baseGain: 0.55, pitchJitterSemitones: 0.5, gainJitterDb: 0.5, durationSec: 0.08, priority: 40),
            haptic: HapticSpec(pattern: .lightTick, intensity: 0.35, sharpness: 0.90, priority: 35),
            visual: VisualHintSpec(flashAlpha: 0.0, shakeAmplitude: 0.0, hitstopSec: 0.0)
        ),
        FeedbackBundle(
            event: .hitLight, tier: .tactile, cooldownSec: 0.05,
            sound: SoundSpec(cueID: "sfx_hit_light", baseGain: 0.72, pitchJitterSemitones: 1.2, gainJitterDb: 1.2, durationSec: 0.18, priority: 50),
            haptic: HapticSpec(pattern: .mediumImpact, intensity: 0.55, sharpness: 0.60, priority: 50),
            visual: VisualHintSpec(flashAlpha: 0.14, shakeAmplitude: 2.5, hitstopSec: 0.015)
        ),
        FeedbackBundle(
            event: .hitHeavy, tier: .punchy, cooldownSec: 0.08,
            sound: SoundSpec(cueID: "sfx_hit_heavy", baseGain: 0.90, pitchJitterSemitones: 1.0, gainJitterDb: 1.0, durationSec: 0.32, priority: 70),
            haptic: HapticSpec(pattern: .heavyThud, intensity: 0.85, sharpness: 0.45, priority: 75),
            visual: VisualHintSpec(flashAlpha: 0.25, shakeAmplitude: 7.0, hitstopSec: 0.04)
        ),
        FeedbackBundle(
            event: .crit, tier: .punchy, cooldownSec: 0.08,
            sound: SoundSpec(cueID: "sfx_crit", baseGain: 0.95, pitchJitterSemitones: 0.8, gainJitterDb: 0.8, durationSec: 0.40, priority: 85),
            haptic: HapticSpec(pattern: .doubleTap, intensity: 0.95, sharpness: 0.80, priority: 85),
            visual: VisualHintSpec(flashAlpha: 0.38, shakeAmplitude: 10.0, hitstopSec: 0.06)
        ),
        FeedbackBundle(
            event: .bossDeath, tier: .signature, cooldownSec: 0.50,
            sound: SoundSpec(cueID: "sfx_boss_death", baseGain: 1.00, pitchJitterSemitones: 0.3, gainJitterDb: 0.5, durationSec: 1.40, priority: 100),
            haptic: HapticSpec(pattern: .heavyThud, intensity: 1.00, sharpness: 0.35, priority: 100),
            visual: VisualHintSpec(flashAlpha: 0.55, shakeAmplitude: 16.0, hitstopSec: 0.10)
        ),
        FeedbackBundle(
            event: .levelUp, tier: .signature, cooldownSec: 0.40,
            sound: SoundSpec(cueID: "sfx_level_up", baseGain: 0.92, pitchJitterSemitones: 0.0, gainJitterDb: 0.0, durationSec: 0.95, priority: 90),
            haptic: HapticSpec(pattern: .successRamp, intensity: 0.80, sharpness: 0.70, priority: 90),
            visual: VisualHintSpec(flashAlpha: 0.30, shakeAmplitude: 4.0, hitstopSec: 0.0)
        ),
        FeedbackBundle(
            event: .error, tier: .tactile, cooldownSec: 0.15,
            sound: SoundSpec(cueID: "sfx_error", baseGain: 0.65, pitchJitterSemitones: 0.0, gainJitterDb: 0.0, durationSec: 0.20, priority: 60),
            haptic: HapticSpec(pattern: .errorBuzz, intensity: 0.70, sharpness: 0.95, priority: 60),
            visual: VisualHintSpec(flashAlpha: 0.15, shakeAmplitude: 3.0, hitstopSec: 0.0)
        )
    ]
    var map: [GameFeedbackEvent: FeedbackBundle] = [:]
    for b in bundles { map[b.event] = b }
    return map
}

/// Pure, deterministic multimodal feedback dispatcher with cooldowns, haptic rate limiting, and voice stealing.
public struct FeedbackDispatcher: Sendable {
    public let catalog: [GameFeedbackEvent: FeedbackBundle]
    public let config: FeedbackDispatcherConfig
    public var toggles: FeedbackUserToggles

    public private(set) var now: Double = 0.0
    public private(set) var activeVoices: [ScheduledSoundCue] = []
    public private(set) var stats = FeedbackStats()

    private var rng: SplitMix64
    private var lastEventTime: [GameFeedbackEvent: Double] = [:]
    private var lastHapticTime: Double = -.infinity
    private var hapticWindow: [Double] = []

    public init(
        catalog: [GameFeedbackEvent: FeedbackBundle] = defaultFeedbackCatalog(),
        config: FeedbackDispatcherConfig = FeedbackDispatcherConfig(),
        toggles: FeedbackUserToggles = FeedbackUserToggles(),
        seed: UInt64 = 0x5EED_F33D_BA5E_0001
    ) {
        self.catalog = catalog
        self.config = config
        self.toggles = toggles
        self.rng = SplitMix64(seed: seed)
    }

    /// Advances dispatcher clock, retiring finished audio voices and pruning the 1-second haptic window.
    public mutating func step(dt: Double) {
        now += max(0.0, dt)
        activeVoices.removeAll { $0.endTime <= now + 1e-9 }
        hapticWindow.removeAll { (now - $0) >= 1.0 - 1e-9 }
    }

    /// Dispatches one semantic event, returning concrete audio, haptic, and visual cues to schedule.
    @discardableResult
    public mutating func trigger(_ event: GameFeedbackEvent) -> DispatchOutcome {
        guard let bundle = catalog[event] else {
            return DispatchOutcome(accepted: false, droppedReason: "unmapped", sound: nil, haptic: nil, visual: nil, voiceStolen: false)
        }

        // 1. Per-event cooldown gate
        if let prev = lastEventTime[event], (now - prev) + 1e-9 < bundle.cooldownSec {
            stats.droppedCooldown += 1
            return DispatchOutcome(accepted: false, droppedReason: "cooldown", sound: nil, haptic: nil, visual: nil, voiceStolen: false)
        }
        lastEventTime[event] = now
        stats.triggered += 1

        // 2. Audio cue with seeded micro-jitter + voice budget / priority stealing
        var emittedSound: ScheduledSoundCue? = nil
        var voiceStolen = false
        if !toggles.muteSFX {
            let pitchJitter = rng.nextSignedUnit() * bundle.sound.pitchJitterSemitones
            let gainDbJitter = rng.nextSignedUnit() * bundle.sound.gainJitterDb
            let gainScale = pow(10.0, gainDbJitter / 20.0)
            let finalGain = min(1.0, max(0.0, bundle.sound.baseGain * gainScale))

            var stolenFrom: String? = nil
            var canPlay = true
            if activeVoices.count >= config.maxActiveAudioVoices {
                // Find lowest-priority active voice (tie-break oldest start time).
                var victimIdx: Int? = nil
                for i in 0..<activeVoices.count {
                    let v = activeVoices[i]
                    if v.priority < bundle.sound.priority {
                        if let best = victimIdx {
                            let b = activeVoices[best]
                            if v.priority < b.priority || (v.priority == b.priority && v.time < b.time) {
                                victimIdx = i
                            }
                        } else {
                            victimIdx = i
                        }
                    }
                }
                if let idx = victimIdx {
                    stolenFrom = activeVoices[idx].cueID
                    activeVoices.remove(at: idx)
                    voiceStolen = true
                    stats.voicesStolen += 1
                } else {
                    canPlay = false
                    stats.soundsDroppedBudget += 1
                }
            }

            if canPlay {
                let cue = ScheduledSoundCue(
                    time: now,
                    event: event,
                    cueID: bundle.sound.cueID,
                    pitchSemitones: pitchJitter,
                    gain: finalGain,
                    priority: bundle.sound.priority,
                    endTime: now + bundle.sound.durationSec,
                    stoleVoiceFrom: stolenFrom
                )
                activeVoices.append(cue)
                emittedSound = cue
                stats.soundsEmitted += 1
            }
        }

        // 3. Haptic cue with global min-interval and per-second sliding cap
        var emittedHaptic: ScheduledHapticCue? = nil
        if toggles.hapticsEnabled && bundle.haptic.pattern != .none {
            let intervalOK = (now - lastHapticTime) + 1e-9 >= config.hapticMinIntervalSec
            let rateOK = hapticWindow.count < config.hapticMaxPerSecond
            if intervalOK && rateOK {
                emittedHaptic = ScheduledHapticCue(
                    time: now,
                    event: event,
                    pattern: bundle.haptic.pattern,
                    intensity: bundle.haptic.intensity,
                    sharpness: bundle.haptic.sharpness,
                    priority: bundle.haptic.priority
                )
                lastHapticTime = now
                hapticWindow.append(now)
                stats.hapticsEmitted += 1
            } else {
                stats.hapticsRateLimited += 1
            }
        }

        // 4. Visual hint respecting Reduce Motion
        let visual = ScheduledVisualHint(
            time: now,
            event: event,
            flashAlpha: toggles.reduceMotion ? 0.0 : bundle.visual.flashAlpha,
            shakeAmplitude: toggles.reduceMotion ? 0.0 : bundle.visual.shakeAmplitude,
            hitstopSec: bundle.visual.hitstopSec
        )

        return DispatchOutcome(
            accepted: true,
            droppedReason: nil,
            sound: emittedSound,
            haptic: emittedHaptic,
            visual: visual,
            voiceStolen: voiceStolen
        )
    }
}
