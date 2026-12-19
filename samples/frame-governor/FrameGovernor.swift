// FrameGovernor: locked fps + graphics tiers + automatic step-down. Pure logic, no UIKit,
// so it can be unit tested. Wire it to CADisplayLink / MTKView in your own renderer.
// Test: swiftc FrameGovernor.swift test_main.swift -o fg && ./fg
import Foundation

enum Tier: Int, Comparable { case low = 0, medium, high
    static func < (a: Tier, b: Tier) -> Bool { a.rawValue < b.rawValue }
    /// Base render scale of each tier (fraction of native pixel resolution).
    var baseScale: Double { [0.6, 0.8, 1.0][rawValue] } }

enum Thermal { case nominal, fair, serious, critical }

struct FrameGovernor {
    var tier: Tier
    var targetFPS: Int                 // locked, never "uncapped"
    private(set) var scaleCut = 0.0    // temporary cut, does not overwrite the player's tier
    private var slowSeconds = 0.0
    private var fastSeconds = 0.0

    /// Default tier by device class, default fps by game type.
    static func defaults(deviceClass: Int, realtimeGame: Bool) -> FrameGovernor {
        FrameGovernor(tier: deviceClass >= 2 ? .high : (deviceClass == 1 ? .medium : .low),
                      targetFPS: realtimeGame ? 60 : 30)
    }

    var renderScale: Double { max(0.6, tier.baseScale - scaleCut) }

    /// Call once per rendered frame with its duration in seconds.
    mutating func frame(dt: Double, thermal: Thermal, lowPower: Bool) {
        let budget = 1.0 / Double(targetFPS)
        if dt > budget * 1.25 { slowSeconds += dt; fastSeconds = 0 }
        else if dt < budget * 0.85 { fastSeconds += dt; slowSeconds = max(0, slowSeconds - dt) }

        let forceDown = thermal == .serious || thermal == .critical || lowPower
        if forceDown || slowSeconds > 2.0 {          // slow for ~2 s: step down
            scaleCut = min(0.4, scaleCut + 0.1); slowSeconds = 0
        } else if fastSeconds > 10.0 && scaleCut > 0 { // comfortably fast for 10 s: give it back
            scaleCut = max(0, scaleCut - 0.1); fastSeconds = 0
        }
        if thermal == .critical || lowPower { targetFPS = min(targetFPS, 30) }
    }
}

#if canImport(UIKit)
import UIKit
extension FrameGovernor {
    /// Apply the lock to a CADisplayLink (iOS 15+). Min = max = preferred means a steady rate.
    func apply(to link: CADisplayLink) {
        let f = Float(targetFPS)
        link.preferredFrameRateRange = CAFrameRateRange(minimum: f, maximum: f, preferred: f)
    }
    static func currentThermal() -> Thermal {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return .nominal
        case .fair: return .fair
        case .serious: return .serious
        default: return .critical }
    }
}
#endif
