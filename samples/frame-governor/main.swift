import Foundation

var g = FrameGovernor.defaults(deviceClass: 2, realtimeGame: true)
precondition(g.tier == .high && g.targetFPS == 60 && g.renderScale == 1.0)

// 3 seconds of 30 ms frames on a 60 fps target: must step the scale down.
for _ in 0..<100 { g.frame(dt: 0.030, thermal: .nominal, lowPower: false) }
precondition(g.renderScale < 1.0, "should have stepped down")
let down = g.renderScale

// 12 seconds of smooth 10 ms frames: must give resolution back.
for _ in 0..<1200 { g.frame(dt: 0.010, thermal: .nominal, lowPower: false) }
precondition(g.renderScale > down, "should recover")

// Thermal critical locks 30 and never goes below the 0.6 floor.
for _ in 0..<500 { g.frame(dt: 0.016, thermal: .critical, lowPower: false) }
precondition(g.targetFPS == 30 && g.renderScale >= 0.6)

// A slow game defaults to 30 and the player's tier is untouched by temporary cuts.
let slow = FrameGovernor.defaults(deviceClass: 0, realtimeGame: false)
precondition(slow.targetFPS == 30 && slow.tier == .low)
print("FrameGovernor: all checks PASS")
