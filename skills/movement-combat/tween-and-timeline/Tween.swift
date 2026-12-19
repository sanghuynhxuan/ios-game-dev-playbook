import Foundation

/// A small subset of easing so this folder stands alone (see easing-library for the full set).
enum Ease {
    case linear, quadIn, quadOut, quadInOut, cubicOut
    func callAsFunction(_ x: Double) -> Double {
        let t = min(max(x, 0), 1)
        switch self {
        case .linear: return t
        case .quadIn: return t * t
        case .quadOut: return 1 - (1 - t) * (1 - t)
        case .quadInOut: return t < 0.5 ? 2 * t * t : 1 - pow(-2 * t + 2, 2) / 2
        case .cubicOut: return 1 - pow(1 - t, 3)
        }
    }
}

/// A pure function of time: value(at:) never stores state, so seeking is free and deterministic.
struct Tween {
    var from: Double
    var to: Double
    var duration: Double
    var delay = 0.0
    var ease: Ease = .linear
    var repeatCount = 1          // number of cycles; 0 means forever
    var yoyo = false             // odd cycles play backwards

    /// Time until the last cycle ends (infinite for repeatCount 0).
    var totalDuration: Double { repeatCount == 0 ? .infinity : delay + duration * Double(repeatCount) }

    func value(at time: Double) -> Double {
        let local = time - delay
        if local <= 0 { return from }                              // hold the start value during the delay
        var cycle = Int(local / duration)
        var p = local / duration - Double(cycle)
        if repeatCount > 0, cycle >= repeatCount {                 // finished: land exactly on the end of the last cycle
            cycle = repeatCount - 1; p = 1
        }
        if yoyo && cycle % 2 == 1 { p = 1 - p }
        return from + (to - from) * ease(p)
    }
}

struct Track { var key: String; var start: Double; var tween: Tween }
struct Marker { var time: Double; var name: String }

/// Tracks placed on one time axis. Sequencing and parallelism are just start times.
struct Timeline {
    private(set) var tracks: [Track] = []
    private(set) var markers: [Marker] = []
    private(set) var cursor = 0.0            // where the next append() starts
    private var lastStart = 0.0

    /// Play after everything added so far.
    mutating func append(_ key: String, _ tween: Tween) {
        lastStart = cursor
        tracks.append(Track(key: key, start: cursor, tween: tween))
        cursor += tween.totalDuration.isFinite ? tween.totalDuration : 0
    }
    /// Play together with the previous append().
    mutating func parallel(_ key: String, _ tween: Tween) {
        tracks.append(Track(key: key, start: lastStart, tween: tween))
        cursor = max(cursor, lastStart + (tween.totalDuration.isFinite ? tween.totalDuration : 0))
    }
    /// Pause before the next append().
    mutating func wait(_ seconds: Double) { cursor += seconds }
    mutating func mark(_ name: String, at time: Double? = nil) { markers.append(Marker(time: time ?? cursor, name: name)) }

    var duration: Double { cursor }

    /// Every key's value at `time`. For a key with several tracks, the latest one that has started wins;
    /// before any has started, the first track's `from` value is shown.
    func sample(at time: Double) -> [String: Double] {
        var out: [String: Double] = [:]
        var startOf: [String: Double] = [:]
        for tr in tracks {
            if out[tr.key] == nil { out[tr.key] = tr.tween.from; startOf[tr.key] = -Double.infinity }
            if time >= tr.start, tr.start >= startOf[tr.key]! {
                out[tr.key] = tr.tween.value(at: time - tr.start)
                startOf[tr.key] = tr.start
            }
        }
        return out
    }
}

/// Plays a timeline. update() returns the markers crossed this frame (once each, in order).
struct TimelinePlayer {
    let timeline: Timeline
    var speed = 1.0
    private(set) var time = 0.0

    init(_ t: Timeline) { timeline = t }

    var isFinished: Bool { speed >= 0 ? time >= timeline.duration : time <= 0 }

    mutating func seek(to t: Double) { time = min(max(t, 0), timeline.duration) }   // no markers fire on seek

    mutating func update(dt: Double) -> [String] {
        let prev = time
        time = min(max(time + dt * speed, 0), timeline.duration)
        guard speed > 0 else { return [] }
        return timeline.markers.filter { $0.time > prev && $0.time <= time }.sorted { $0.time < $1.time }.map { $0.name }
    }
}
