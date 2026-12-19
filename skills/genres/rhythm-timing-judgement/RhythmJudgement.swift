import Foundation

public struct SplitMix64 {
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

    public mutating func nextUnitDouble() -> Double {
        return Double(nextUInt64() >> 11) * (1.0 / Double(1 << 53))
    }

    public mutating func nextGaussian(mean: Double = 0.0, stdDev: Double = 1.0) -> Double {
        let u1 = max(1e-12, nextUnitDouble())
        let u2 = nextUnitDouble()
        let z0 = sqrt(-2.0 * log(u1)) * cos(2.0 * Double.pi * u2)
        return mean + z0 * stdDev
    }
}

public enum Judgement: String, CaseIterable, Equatable {
    case marvelous
    case perfect
    case great
    case good
    case miss

    public var accuracyWeight: Double {
        switch self {
        case .marvelous: return 1.00
        case .perfect:   return 0.90
        case .great:     return 0.65
        case .good:      return 0.35
        case .miss:      return 0.00
        }
    }

    public var baseScore: Int {
        switch self {
        case .marvelous: return 1000
        case .perfect:   return 850
        case .great:     return 500
        case .good:      return 250
        case .miss:      return 0
        }
    }

    public var breaksCombo: Bool {
        return self == .miss
    }
}

public enum LetterGrade: String, Equatable {
    case S
    case A
    case B
    case C
    case D

    public static func from(accuracyPercent: Double) -> LetterGrade {
        if accuracyPercent >= 95.0 { return .S }
        if accuracyPercent >= 88.0 { return .A }
        if accuracyPercent >= 75.0 { return .B }
        if accuracyPercent >= 60.0 { return .C }
        return .D
    }
}

public struct TimingWindows {
    public var marvelousMs: Double = 22.0
    public var perfectMs: Double = 45.0
    public var greatMs: Double = 90.0
    public var goodMs: Double = 135.0

    public init(marvelousMs: Double = 22.0, perfectMs: Double = 45.0, greatMs: Double = 90.0, goodMs: Double = 135.0) {
        self.marvelousMs = marvelousMs
        self.perfectMs = perfectMs
        self.greatMs = greatMs
        self.goodMs = goodMs
    }

    public func classify(absErrorMs: Double) -> Judgement {
        if absErrorMs <= marvelousMs { return .marvelous }
        if absErrorMs <= perfectMs { return .perfect }
        if absErrorMs <= greatMs { return .great }
        if absErrorMs <= goodMs { return .good }
        return .miss
    }
}

public struct Note: Equatable {
    public let id: Int
    public let lane: Int
    public let hitTimeMs: Double
    public let holdDurationMs: Double

    public var isHold: Bool { holdDurationMs > 0.0 }
    public var tailTimeMs: Double { hitTimeMs + holdDurationMs }

    public init(id: Int, lane: Int, hitTimeMs: Double, holdDurationMs: Double = 0.0) {
        self.id = id
        self.lane = lane
        self.hitTimeMs = hitTimeMs
        self.holdDurationMs = holdDurationMs
    }
}

public enum NoteStatus: Equatable {
    case pending
    case holding
    case completed
    case missed
}

public struct JudgementEvent: Equatable {
    public let noteId: Int
    public let isHoldTail: Bool
    public let judgement: Judgement
    /// Signed error in ms: negative = early, positive = late.
    public let signedErrorMs: Double
    public let comboAfter: Int
}

public struct LatencyCalibrator {
    /// Estimates hardware/audio latency offset using a symmetric trimmed mean,
    /// discarding extreme early/late outlier taps.
    public static func estimateOffsetMs(rawErrorsMs: [Double], trimFraction: Double = 0.20) -> Double {
        guard !rawErrorsMs.isEmpty else { return 0.0 }
        let sorted = rawErrorsMs.sorted()
        let n = sorted.count
        let trimCount = min((n - 1) / 2, Int(floor(Double(n) * max(0.0, min(0.45, trimFraction)))))
        let slice = sorted[trimCount..<(n - trimCount)]
        let sum = slice.reduce(0.0, +)
        return sum / Double(slice.count)
    }
}

public struct RhythmEngine {
    public let chart: [Note]
    public let windows: TimingWindows
    public var audioOffsetMs: Double

    public private(set) var noteStates: [NoteStatus]
    public private(set) var events: [JudgementEvent] = []
    public private(set) var counts: [Judgement: Int] = [
        .marvelous: 0, .perfect: 0, .great: 0, .good: 0, .miss: 0
    ]
    public private(set) var combo: Int = 0
    public private(set) var maxCombo: Int = 0
    public private(set) var score: Int = 0
    public private(set) var earlyCount: Int = 0
    public private(set) var lateCount: Int = 0

    public init(chart: [Note], windows: TimingWindows = TimingWindows(), audioOffsetMs: Double = 0.0) {
        self.chart = chart.sorted { $0.hitTimeMs < $1.hitTimeMs }
        self.windows = windows
        self.audioOffsetMs = audioOffsetMs
        self.noteStates = Array(repeating: .pending, count: self.chart.count)
    }

    public var totalJudgements: Int { events.count }

    public var comboMultiplier: Double {
        let tier = min(12, combo / 10)
        return 1.0 + Double(tier) * 0.25
    }

    public var accuracyPercent: Double {
        guard !events.isEmpty else { return 100.0 }
        let weightSum = events.reduce(0.0) { $0 + $1.judgement.accuracyWeight }
        return (weightSum / Double(events.count)) * 100.0
    }

    public var grade: LetterGrade {
        return LetterGrade.from(accuracyPercent: accuracyPercent)
    }

    public var meanSignedErrorMs: Double {
        let hits = events.filter { $0.judgement != .miss }
        guard !hits.isEmpty else { return 0.0 }
        return hits.reduce(0.0) { $0 + $1.signedErrorMs } / Double(hits.count)
    }

    private mutating func record(noteId: Int, isHoldTail: Bool, judgement: Judgement, signedErrorMs: Double) -> JudgementEvent {
        if judgement.breaksCombo {
            combo = 0
        } else {
            combo += 1
            if combo > maxCombo { maxCombo = combo }
            if signedErrorMs < -1e-6 { earlyCount += 1 }
            else if signedErrorMs > 1e-6 { lateCount += 1 }
        }
        let gained = Int((Double(judgement.baseScore) * comboMultiplier).rounded())
        score += gained
        counts[judgement, default: 0] += 1
        let ev = JudgementEvent(noteId: noteId, isHoldTail: isHoldTail, judgement: judgement, signedErrorMs: signedErrorMs, comboAfter: combo)
        events.append(ev)
        return ev
    }

    /// Advances song clock and auto-misses any pending notes or un-released holds past the outer window.
    public mutating func advanceClock(rawTimeMs: Double) {
        let songTime = rawTimeMs - audioOffsetMs
        for i in chart.indices {
            if noteStates[i] == .pending {
                let lateDelta = songTime - chart[i].hitTimeMs
                if lateDelta > windows.goodMs {
                    noteStates[i] = .missed
                    _ = record(noteId: chart[i].id, isHoldTail: false, judgement: .miss, signedErrorMs: lateDelta)
                    if chart[i].isHold {
                        // Missing the head also forfeits the hold tail
                        _ = record(noteId: chart[i].id, isHoldTail: true, judgement: .miss, signedErrorMs: lateDelta)
                    }
                }
            } else if noteStates[i] == .holding {
                let tailLate = songTime - chart[i].tailTimeMs
                if tailLate > windows.goodMs {
                    noteStates[i] = .completed
                    _ = record(noteId: chart[i].id, isHoldTail: true, judgement: .miss, signedErrorMs: tailLate)
                }
            }
        }
    }

    @discardableResult
    public mutating func processTap(lane: Int, rawTimeMs: Double) -> JudgementEvent? {
        advanceClock(rawTimeMs: rawTimeMs)
        let songTime = rawTimeMs - audioOffsetMs

        // Find the earliest pending note in this lane within the outer judgement window
        var bestIdx: Int? = nil
        for i in chart.indices {
            if noteStates[i] != .pending || chart[i].lane != lane { continue }
            let err = songTime - chart[i].hitTimeMs
            if abs(err) <= windows.goodMs {
                bestIdx = i
                break
            }
            if chart[i].hitTimeMs > songTime + windows.goodMs {
                break
            }
        }

        guard let idx = bestIdx else { return nil }
        let note = chart[idx]
        let signedErr = songTime - note.hitTimeMs
        let j = windows.classify(absErrorMs: abs(signedErr))

        if note.isHold {
            noteStates[idx] = .holding
        } else {
            noteStates[idx] = .completed
        }
        return record(noteId: note.id, isHoldTail: false, judgement: j, signedErrorMs: signedErr)
    }

    @discardableResult
    public mutating func processRelease(lane: Int, rawTimeMs: Double) -> JudgementEvent? {
        advanceClock(rawTimeMs: rawTimeMs)
        let songTime = rawTimeMs - audioOffsetMs

        guard let idx = chart.indices.first(where: { noteStates[$0] == .holding && chart[$0].lane == lane }) else {
            return nil
        }
        let note = chart[idx]
        let signedErr = songTime - note.tailTimeMs
        let j: Judgement
        if signedErr < -windows.goodMs {
            // Released hold far too early: breaks combo
            j = .miss
        } else {
            j = windows.classify(absErrorMs: abs(signedErr))
        }
        noteStates[idx] = .completed
        return record(noteId: note.id, isHoldTail: true, judgement: j, signedErrorMs: signedErr)
    }

    public mutating func finishChart() {
        let maxEnd = chart.map { $0.tailTimeMs }.max() ?? 0.0
        advanceClock(rawTimeMs: maxEnd + audioOffsetMs + windows.goodMs + 50.0)
    }
}

public func makeShowcaseChart(noteCount: Int = 120) -> [Note] {
    var notes: [Note] = []
    var t = 1000.0
    for i in 0..<noteCount {
        let lane = i % 4
        let isHold = (i % 6 == 5)
        let holdDur = isHold ? 320.0 : 0.0
        notes.append(Note(id: i + 1, lane: lane, hitTimeMs: t, holdDurationMs: holdDur))
        t += isHold ? 560.0 : 380.0
    }
    return notes
}

public struct PlayerSimOutput {
    public let engine: RhythmEngine
    public let calibrationEstimatedOffsetMs: Double
}

/// Runs a seeded noisy player (with true audio latency bias and timing jitter)
/// across a chart, returning both uncalibrated and calibrated engine outcomes.
public func simulateNoisyPlayer(
    chart: [Note],
    seed: UInt64,
    trueLatencyMs: Double = 42.0,
    jitterStdDevMs: Double = 16.0
) -> (uncalibrated: RhythmEngine, calibrated: RhythmEngine, estimatedOffsetMs: Double) {
    var rng = SplitMix64(seed: seed)

    // 1. Calibration phase: 24 beat taps with true latency + jitter + 3 wild outliers
    var calErrors: [Double] = []
    for i in 0..<24 {
        if i == 4 {
            calErrors.append(trueLatencyMs - 140.0) // extreme early misfire
        } else if i == 11 {
            calErrors.append(trueLatencyMs + 165.0) // extreme late misfire
        } else if i == 19 {
            calErrors.append(trueLatencyMs + 130.0) // distracted late tap
        } else {
            calErrors.append(trueLatencyMs + rng.nextGaussian(mean: 0.0, stdDev: jitterStdDevMs))
        }
    }
    let estOffset = LatencyCalibrator.estimateOffsetMs(rawErrorsMs: calErrors, trimFraction: 0.20)

    // 2. Generate one deterministic stream of raw player input events (taps + hold releases)
    struct RawInput {
        let timeMs: Double
        let lane: Int
        let isRelease: Bool
    }
    var inputs: [RawInput] = []
    for note in chart {
        let tapNoise = rng.nextGaussian(mean: 0.0, stdDev: jitterStdDevMs)
        let rawTapTime = note.hitTimeMs + trueLatencyMs + tapNoise
        inputs.append(RawInput(timeMs: rawTapTime, lane: note.lane, isRelease: false))
        if note.isHold {
            let relNoise = rng.nextGaussian(mean: 0.0, stdDev: jitterStdDevMs)
            let rawRelTime = note.tailTimeMs + trueLatencyMs + relNoise
            inputs.append(RawInput(timeMs: max(rawTapTime + 20.0, rawRelTime), lane: note.lane, isRelease: true))
        }
    }
    inputs.sort { $0.timeMs < $1.timeMs }

    // 3. Replay identical player inputs into uncalibrated (0ms) vs calibrated (estOffset) engines
    var engUncal = RhythmEngine(chart: chart, audioOffsetMs: 0.0)
    var engCal = RhythmEngine(chart: chart, audioOffsetMs: estOffset)

    for inp in inputs {
        if inp.isRelease {
            _ = engUncal.processRelease(lane: inp.lane, rawTimeMs: inp.timeMs)
            _ = engCal.processRelease(lane: inp.lane, rawTimeMs: inp.timeMs)
        } else {
            _ = engUncal.processTap(lane: inp.lane, rawTimeMs: inp.timeMs)
            _ = engCal.processTap(lane: inp.lane, rawTimeMs: inp.timeMs)
        }
    }
    engUncal.finishChart()
    engCal.finishChart()

    return (engUncal, engCal, estOffset)
}
