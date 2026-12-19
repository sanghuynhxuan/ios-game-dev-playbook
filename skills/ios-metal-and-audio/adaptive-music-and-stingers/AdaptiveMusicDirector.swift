import Foundation

public enum MusicState: String, CaseIterable, Equatable, Hashable {
    case explore
    case combat
    case boss
    case victory
}

public enum QuantizeGrid: String, Equatable {
    case immediate
    case nextHalfBeat
    case nextBeat
    case nextBar
}

/// Deterministic musical clock driven explicitly by elapsed `dt`.
public struct MusicalClock: Equatable {
    public let bpm: Double
    public let beatsPerBar: Int
    public private(set) var elapsedSeconds: Double

    public init(bpm: Double = 120.0, beatsPerBar: Int = 4, elapsedSeconds: Double = 0.0) {
        precondition(bpm > 0.0, "BPM must be positive")
        precondition(beatsPerBar >= 1, "beatsPerBar must be >= 1")
        self.bpm = bpm
        self.beatsPerBar = beatsPerBar
        self.elapsedSeconds = max(0.0, elapsedSeconds)
    }

    public var secondsPerBeat: Double { 60.0 / bpm }
    public var secondsPerBar: Double { secondsPerBeat * Double(beatsPerBar) }
    public var totalBeats: Double { elapsedSeconds / secondsPerBeat }

    public var barIndex: Int {
        Int(floor((totalBeats + 1e-9) / Double(beatsPerBar)))
    }

    public var beatInBar: Int {
        let totalWholeBeats = Int(floor(totalBeats + 1e-9))
        return totalWholeBeats % beatsPerBar
    }

    /// Fractional beat position in [0, 1).
    public var beatPhase: Double {
        let raw = totalBeats - floor(totalBeats + 1e-9)
        return max(0.0, min(raw, 1.0 - 1e-12))
    }

    public mutating func advance(dt: Double) {
        guard dt > 0.0 else { return }
        elapsedSeconds += dt
    }

    /// Computes the next boundary timestamp in seconds strictly ahead of `elapsedSeconds`
    /// (except `.immediate`, which returns `elapsedSeconds`).
    public func nextBoundaryTime(for grid: QuantizeGrid) -> Double {
        let stepBeats: Double
        switch grid {
        case .immediate:
            return elapsedSeconds
        case .nextHalfBeat:
            stepBeats = 0.5
        case .nextBeat:
            stepBeats = 1.0
        case .nextBar:
            stepBeats = Double(beatsPerBar)
        }
        let currentSteps = totalBeats / stepBeats
        let nextStepIndex = floor(currentSteps + 1e-9) + 1.0
        return nextStepIndex * stepBeats * secondsPerBeat
    }
}

/// Equal-power crossfade gains: `outGain^2 + inGain^2 == 1.0` (0 dB constant RMS).
public func equalPowerCrossfade(t: Double) -> (outGain: Double, inGain: Double) {
    let u = min(max(t, 0.0), 1.0)
    let angle = u * Double.pi * 0.5
    return (cos(angle), sin(angle))
}

/// Linear crossfade gains for reference comparison (dips -3.01 dB in power at midpoint).
public func linearCrossfade(t: Double) -> (outGain: Double, inGain: Double) {
    let u = min(max(t, 0.0), 1.0)
    return (1.0 - u, u)
}

public func powerToDb(_ power: Double) -> Double {
    10.0 * log10(max(power, 1e-12))
}

/// Vertical music stem that fades in monotonically across an intensity range [fadeInStart, fadeInEnd]
/// using framerate-independent exponential half-life smoothing.
public struct StemLayer: Equatable {
    public let name: String
    public let fadeInStart: Double
    public let fadeInEnd: Double
    public let halfLifeSeconds: Double
    public private(set) var gain: Double

    public init(
        name: String,
        fadeInStart: Double,
        fadeInEnd: Double,
        halfLifeSeconds: Double = 0.35,
        initialGain: Double = 0.0
    ) {
        self.name = name
        self.fadeInStart = fadeInStart
        self.fadeInEnd = fadeInEnd
        self.halfLifeSeconds = max(halfLifeSeconds, 1e-4)
        self.gain = min(max(initialGain, 0.0), 1.0)
    }

    public func targetGain(for intensity: Double) -> Double {
        let x = min(max(intensity, 0.0), 1.0)
        if fadeInEnd <= fadeInStart {
            return x >= fadeInStart ? 1.0 : 0.0
        }
        let u = (x - fadeInStart) / (fadeInEnd - fadeInStart)
        return min(max(u, 0.0), 1.0)
    }

    public mutating func step(intensity: Double, dt: Double) {
        let target = targetGain(for: intensity)
        guard dt > 0.0 else { return }
        let alpha = 1.0 - pow(0.5, dt / halfLifeSeconds)
        gain += (target - gain) * alpha
        gain = min(max(gain, 0.0), 1.0)
    }
}

public struct PendingTransition: Equatable {
    public let targetState: MusicState
    public let requestedAt: Double
    public let triggerTime: Double
    public let fadeDuration: Double
}

public struct ActiveCrossfade: Equatable {
    public let fromState: MusicState
    public let toState: MusicState
    public let startTime: Double
    public let duration: Double
    public var elapsed: Double

    public var progress: Double {
        duration <= 1e-9 ? 1.0 : min(max(elapsed / duration, 0.0), 1.0)
    }
}

public struct PendingStinger: Equatable {
    public let id: String
    public let requestedAt: Double
    public let scheduledTime: Double
    public let cooldownSeconds: Double
}

public struct FiredStingerEvent: Equatable {
    public let id: String
    public let requestedAt: Double
    public let scheduledTime: Double
    public let firedTime: Double
    public let barIndex: Int
    public let beatInBar: Int
}

public struct DirectorSnapshot: Equatable {
    public let time: Double
    public let barIndex: Int
    public let beatInBar: Int
    public let beatPhase: Double
    public let activeState: MusicState
    public let stateGains: [MusicState: Double]
    public let combinedPower: Double
    public let intensity: Double
    public let stemGains: [String: Double]
    public let firedStingers: [FiredStingerEvent]
}

/// Interactive adaptive music director combining a musical clock, quantized
/// horizontal state crossfades, vertical intensity stem mixing, and quantized stingers.
public final class AdaptiveMusicDirector {
    public private(set) var clock: MusicalClock
    public private(set) var activeState: MusicState
    public private(set) var pendingTransition: PendingTransition?
    public private(set) var activeCrossfade: ActiveCrossfade?
    public private(set) var intensity: Double
    public private(set) var stems: [StemLayer]
    public private(set) var pendingStingers: [PendingStinger] = []
    public private(set) var firedHistory: [FiredStingerEvent] = []
    public private(set) var suppressedStingerCount: Int = 0
    public private(set) var canceledTransitionCount: Int = 0

    private var lastStingerFireTime: [String: Double] = [:]

    public static func defaultStems() -> [StemLayer] {
        [
            StemLayer(name: "pad", fadeInStart: 0.0, fadeInEnd: 0.0, halfLifeSeconds: 0.35, initialGain: 1.0),
            StemLayer(name: "bass", fadeInStart: 0.15, fadeInEnd: 0.45, halfLifeSeconds: 0.35, initialGain: 0.0),
            StemLayer(name: "drums", fadeInStart: 0.35, fadeInEnd: 0.70, halfLifeSeconds: 0.35, initialGain: 0.0),
            StemLayer(name: "lead", fadeInStart: 0.65, fadeInEnd: 0.95, halfLifeSeconds: 0.35, initialGain: 0.0),
        ]
    }

    public init(
        bpm: Double = 120.0,
        beatsPerBar: Int = 4,
        initialState: MusicState = .explore,
        initialIntensity: Double = 0.0,
        stems: [StemLayer]? = nil
    ) {
        self.clock = MusicalClock(bpm: bpm, beatsPerBar: beatsPerBar, elapsedSeconds: 0.0)
        self.activeState = initialState
        self.intensity = min(max(initialIntensity, 0.0), 1.0)
        self.stems = stems ?? AdaptiveMusicDirector.defaultStems()
    }

    public func setIntensity(_ newIntensity: Double) {
        intensity = min(max(newIntensity, 0.0), 1.0)
    }

    /// Requests a musical state change quantized to the chosen grid.
    /// Any previously queued pending transition is cleanly superseded or canceled.
    public func requestState(
        _ target: MusicState,
        quantize: QuantizeGrid = .nextBar,
        fadeDuration: Double = 2.0
    ) {
        if pendingTransition != nil {
            pendingTransition = nil
            canceledTransitionCount += 1
        }

        // If already in target state and not actively crossfading elsewhere, nothing to schedule.
        if activeCrossfade == nil && target == activeState {
            return
        }

        let triggerAt = clock.nextBoundaryTime(for: quantize)
        pendingTransition = PendingTransition(
            targetState: target,
            requestedAt: clock.elapsedSeconds,
            triggerTime: triggerAt,
            fadeDuration: max(0.0, fadeDuration)
        )
    }

    /// Schedules a beat-quantized one-shot stinger (e.g., combo fanfare or boss warning).
    /// Returns `false` if suppressed by per-stinger cooldown or an identical already-queued stinger.
    @discardableResult
    public func scheduleStinger(
        id: String,
        quantize: QuantizeGrid = .nextBeat,
        cooldownSeconds: Double = 0.75
    ) -> Bool {
        let now = clock.elapsedSeconds
        let scheduled = clock.nextBoundaryTime(for: quantize)

        if let lastTime = lastStingerFireTime[id], (scheduled - lastTime) < cooldownSeconds - 1e-9 {
            suppressedStingerCount += 1
            return false
        }
        if pendingStingers.contains(where: { $0.id == id && abs($0.scheduledTime - scheduled) < cooldownSeconds - 1e-9 }) {
            suppressedStingerCount += 1
            return false
        }

        pendingStingers.append(
            PendingStinger(
                id: id,
                requestedAt: now,
                scheduledTime: scheduled,
                cooldownSeconds: cooldownSeconds
            )
        )
        return true
    }

    /// Advances the musical clock, triggers quantized transitions and stingers,
    /// updates equal-power crossfades, and smooths vertical intensity stems.
    @discardableResult
    public func step(dt: Double) -> DirectorSnapshot {
        let prevTime = clock.elapsedSeconds
        clock.advance(dt: dt)
        let now = clock.elapsedSeconds

        // 1. Trigger quantized state transition if boundary was reached.
        if let pending = pendingTransition, now + 1e-9 >= pending.triggerTime {
            pendingTransition = nil
            let overshoot = max(0.0, now - pending.triggerTime)
            if pending.fadeDuration <= 1e-9 {
                activeState = pending.targetState
                activeCrossfade = nil
            } else {
                activeCrossfade = ActiveCrossfade(
                    fromState: activeState,
                    toState: pending.targetState,
                    startTime: pending.triggerTime,
                    duration: pending.fadeDuration,
                    elapsed: overshoot
                )
            }
        } else if var fade = activeCrossfade {
            fade.elapsed += max(0.0, now - prevTime)
            activeCrossfade = fade
        }

        // Complete crossfade if finished.
        if let fade = activeCrossfade, fade.elapsed + 1e-9 >= fade.duration {
            activeState = fade.toState
            activeCrossfade = nil
        }

        // 2. Fire any quantized stingers whose scheduled beat boundary was crossed.
        var firedThisStep: [FiredStingerEvent] = []
        var remaining: [PendingStinger] = []
        for req in pendingStingers {
            if now + 1e-9 >= req.scheduledTime {
                let fireClock = MusicalClock(bpm: clock.bpm, beatsPerBar: clock.beatsPerBar, elapsedSeconds: req.scheduledTime)
                let evt = FiredStingerEvent(
                    id: req.id,
                    requestedAt: req.requestedAt,
                    scheduledTime: req.scheduledTime,
                    firedTime: now,
                    barIndex: fireClock.barIndex,
                    beatInBar: fireClock.beatInBar
                )
                firedThisStep.append(evt)
                firedHistory.append(evt)
                lastStingerFireTime[req.id] = req.scheduledTime
            } else {
                remaining.append(req)
            }
        }
        pendingStingers = remaining

        // 3. Smooth vertical stems toward intensity targets.
        for i in 0..<stems.count {
            stems[i].step(intensity: intensity, dt: dt)
        }

        let gains = currentStateGains()
        let power = gains.values.reduce(0.0) { $0 + $1 * $1 }
        var stemMap: [String: Double] = [:]
        for s in stems {
            stemMap[s.name] = s.gain
        }

        return DirectorSnapshot(
            time: now,
            barIndex: clock.barIndex,
            beatInBar: clock.beatInBar,
            beatPhase: clock.beatPhase,
            activeState: activeState,
            stateGains: gains,
            combinedPower: power,
            intensity: intensity,
            stemGains: stemMap,
            firedStingers: firedThisStep
        )
    }

    public func currentStateGains() -> [MusicState: Double] {
        var result: [MusicState: Double] = [:]
        for st in MusicState.allCases {
            result[st] = 0.0
        }
        if let fade = activeCrossfade {
            let (outG, inG) = equalPowerCrossfade(t: fade.progress)
            result[fade.fromState] = outG
            result[fade.toState] = inG
        } else {
            result[activeState] = 1.0
        }
        return result
    }

    public func stemGain(named name: String) -> Double {
        stems.first(where: { $0.name == name })?.gain ?? 0.0
    }
}
