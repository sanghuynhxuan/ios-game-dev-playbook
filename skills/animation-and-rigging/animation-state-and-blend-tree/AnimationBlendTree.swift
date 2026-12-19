import Foundation
import simd

/// Clip node inside a 1D speed blend tree.
public struct BlendClip1D {
    public let name: String
    public let threshold: Float       // Speed threshold (m/s)
    public let cycleDuration: Float   // Full stride/loop duration (seconds)

    public init(name: String, threshold: Float, cycleDuration: Float) {
        self.name = name
        self.threshold = threshold
        self.cycleDuration = max(cycleDuration, 1e-4)
    }
}

/// Evaluation output from a 1D locomotion blend tree with phase synchronization.
public struct BlendTree1DSample {
    public let weights: [Float]
    public let blendedCycleDuration: Float
    public let cycleFrequencyHz: Float
    public let normalizedPhase: Float
}

/// 1D speed blend tree (Idle -> Walk -> Run) using normalized phase synchronization
/// so clips with different cycle durations stay strictly in-step during speed ramps.
public struct BlendTree1D {
    public let clips: [BlendClip1D]
    public private(set) var phase: Float = 0.0

    public init(clips: [BlendClip1D]) {
        precondition(!clips.isEmpty, "BlendTree1D requires at least one clip")
        self.clips = clips.sorted { $0.threshold < $1.threshold }
    }

    public mutating func reset(phase: Float = 0.0) {
        self.phase = wrapPhase(phase)
    }

    /// Piecewise-linear blend weights across sorted speed thresholds; always sums to 1.0.
    public func evaluateWeights(speed: Float) -> [Float] {
        var weights = [Float](repeating: 0.0, count: clips.count)
        if clips.count == 1 || speed <= clips[0].threshold {
            weights[0] = 1.0
            return weights
        }
        let last = clips.count - 1
        if speed >= clips[last].threshold {
            weights[last] = 1.0
            return weights
        }
        for i in 0..<last {
            let t0 = clips[i].threshold
            let t1 = clips[i + 1].threshold
            if speed >= t0 && speed <= t1 {
                let span = max(t1 - t0, 1e-6)
                let alpha = (speed - t0) / span
                weights[i] = 1.0 - alpha
                weights[i + 1] = alpha
                return weights
            }
        }
        weights[last] = 1.0
        return weights
    }

    /// Computes synchronized cycle duration as the weight-averaged cycle period.
    public func blendedCycleDuration(weights: [Float]) -> Float {
        var dur: Float = 0.0
        for i in 0..<clips.count {
            dur += weights[i] * clips[i].cycleDuration
        }
        return max(dur, 1e-4)
    }

    /// Advances normalized phase by `dt / blendedCycleDuration` and returns weights, phase, and deltaPhase.
    public mutating func step(speed: Float, dt: Float) -> (sample: BlendTree1DSample, prevPhase: Float, deltaPhase: Float) {
        let safeDt = max(dt, 0.0)
        let weights = evaluateWeights(speed: speed)
        let blendedDur = blendedCycleDuration(weights: weights)
        let prev = phase
        let delta = safeDt / blendedDur
        phase = wrapPhase(prev + delta)
        let sample = BlendTree1DSample(
            weights: weights,
            blendedCycleDuration: blendedDur,
            cycleFrequencyHz: 1.0 / blendedDur,
            normalizedPhase: phase
        )
        return (sample, prev, delta)
    }

    @inline(__always)
    private func wrapPhase(_ p: Float) -> Float {
        let m = p.truncatingRemainder(dividingBy: 1.0)
        return m < 0.0 ? m + 1.0 : m
    }
}

/// 2D directional strafe blend weights (Idle + Forward/Back/Left/Right).
public struct DirectionalWeights2D {
    public let idle: Float
    public let forward: Float
    public let back: Float
    public let left: Float
    public let right: Float

    public var sum: Float { idle + forward + back + left + right }
}

/// 2D polar/cardinal locomotion blend space mapping stick input (x, y) in unit disk to 5 weights.
public enum BlendSpace2D {
    /// Evaluates continuous, normalized weights summing to 1.0.
    /// Cardinal directions isolate 100% of their matching clip; (0, 0) isolates 100% Idle.
    public static func evaluate(input: SIMD2<Float>) -> DirectionalWeights2D {
        let rawLen = simd_length(input)
        let r = min(rawLen, 1.0)
        let wIdle = 1.0 - r
        if rawLen <= 1e-6 {
            return DirectionalWeights2D(idle: 1.0, forward: 0, back: 0, left: 0, right: 0)
        }
        let u = input / rawLen
        let ax = abs(u.x)
        let ay = abs(u.y)
        let l1 = max(ax + ay, 1e-6)
        let wx = r * (ax / l1)
        let wy = r * (ay / l1)

        let wRight: Float = u.x > 0 ? wx : 0.0
        let wLeft: Float  = u.x < 0 ? wx : 0.0
        let wFwd: Float   = u.y > 0 ? wy : 0.0
        let wBack: Float  = u.y < 0 ? wy : 0.0
        return DirectionalWeights2D(idle: wIdle, forward: wFwd, back: wBack, left: wLeft, right: wRight)
    }
}

/// Deterministic event placed on a normalized clip timeline `[0, 1)`.
public struct AnimationEvent: Equatable {
    public let name: String
    public let normalizedTime: Float

    public init(name: String, normalizedTime: Float) {
        let wrapped = normalizedTime.truncatingRemainder(dividingBy: 1.0)
        self.name = name
        self.normalizedTime = wrapped < 0.0 ? wrapped + 1.0 : wrapped
    }
}

/// Triggered event instance with exact phase offset within the triggering step.
public struct FiredAnimationEvent: Equatable {
    public let name: String
    public let normalizedTime: Float
    public let stepFraction: Float
}

/// Evaluates normalized clip events cleanly across loop wrap-arounds and multi-loop steps.
public struct EventRail {
    public let events: [AnimationEvent]

    public init(events: [AnimationEvent]) {
        self.events = events
    }

    /// Fires all events falling in the half-open unwrapped interval `(prevPhase, prevPhase + deltaPhase]`.
    /// Example: prevPhase = 0.95, deltaPhase = 0.10 (wraps to 0.05) cleanly fires an event at 0.02.
    public func evaluate(prevPhase: Float, deltaPhase: Float) -> [FiredAnimationEvent] {
        guard deltaPhase > 0.0, !events.isEmpty else { return [] }
        let start = Double(prevPhase)
        let end = start + Double(deltaPhase)
        var hits: [(offset: Double, event: AnimationEvent)] = []

        for ev in events {
            let e = Double(ev.normalizedTime)
            // Find smallest integer k such that e + k > start
            let eps = 1e-9
            let kStart = Int(floor(start - e + eps)) + 1
            var k = kStart
            while true {
                let triggerPos = e + Double(k)
                if triggerPos > end + eps {
                    break
                }
                if triggerPos > start + eps {
                    hits.append((offset: triggerPos - start, event: ev))
                }
                k += 1
            }
        }

        hits.sort {
            if abs($0.offset - $1.offset) > 1e-9 {
                return $0.offset < $1.offset
            }
            return $0.event.name < $1.event.name
        }

        return hits.map { hit in
            let frac = Float(min(max(hit.offset / Double(deltaPhase), 0.0), 1.0))
            return FiredAnimationEvent(name: hit.event.name, normalizedTime: hit.event.normalizedTime, stepFraction: frac)
        }
    }
}

/// Named animation state identifiers for the crossfade state machine.
public enum AnimState: String, CaseIterable, Hashable {
    case idle
    case locomotion
    case jump
    case attack
    case roll
}

/// Active weighted layer snapshot in a crossfading state machine.
public struct StateWeight: Equatable {
    public let state: AnimState
    public var weight: Float
}

/// Crossfade animation state machine supporting smooth 0->1 blends and snap-free mid-transition interrupts.
public struct CrossfadeStateMachine {
    public private(set) var targetState: AnimState
    private var sourceLayers: [StateWeight] = []
    private var transitionElapsed: Float = 0.0
    private var transitionDuration: Float = 0.0
    public private(set) var isTransitioning: Bool = false

    public init(initialState: AnimState) {
        self.targetState = initialState
    }

    /// Current blend progress in [0, 1] toward `targetState`.
    public var transitionProgress: Float {
        guard isTransitioning, transitionDuration > 1e-6 else { return 1.0 }
        return min(max(transitionElapsed / transitionDuration, 0.0), 1.0)
    }

    /// Returns normalized per-state blend weights summing to 1.0.
    public func activeWeights() -> [AnimState: Float] {
        if !isTransitioning {
            return [targetState: 1.0]
        }
        let alpha = transitionProgress
        let invAlpha = 1.0 - alpha
        var map: [AnimState: Float] = [:]
        for layer in sourceLayers {
            map[layer.state, default: 0.0] += layer.weight * invAlpha
        }
        map[targetState, default: 0.0] += alpha
        return map
    }

    /// Initiates a crossfade to `newState`. If already transitioning, snapshots current blended weights
    /// so interrupting mid-fade produces zero pose snap.
    public mutating func transition(to newState: AnimState, duration: Float) {
        if newState == targetState && !isTransitioning {
            return
        }
        let current = activeWeights()
        if duration <= 1e-6 {
            targetState = newState
            sourceLayers = []
            transitionElapsed = 0.0
            transitionDuration = 0.0
            isTransitioning = false
            return
        }
        // Snapshot current active state weights as the outgoing source layers.
        sourceLayers = current
            .filter { $0.value > 1e-5 }
            .sorted { $0.key.rawValue < $1.key.rawValue }
            .map { StateWeight(state: $0.key, weight: $0.value) }
        targetState = newState
        transitionElapsed = 0.0
        transitionDuration = duration
        isTransitioning = true
    }

    /// Advances the active transition timer by `dt`.
    public mutating func step(dt: Float) {
        guard isTransitioning else { return }
        transitionElapsed += max(dt, 0.0)
        if transitionElapsed >= transitionDuration {
            isTransitioning = false
            sourceLayers = []
            transitionElapsed = 0.0
            transitionDuration = 0.0
        }
    }
}
