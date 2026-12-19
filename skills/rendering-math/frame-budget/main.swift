import Foundation

var failures = 0
func check(_ ok: Bool, _ name: String) {
    if ok { print("PASS  \(name)") } else { print("FAIL  \(name)"); failures += 1 }
}
check(abs(budgetMs(fps: 60) - 16.667) < 0.01 && abs(budgetMs(fps: 120) - 8.333) < 0.01 && budgetMs(fps: 30) > 33.3, "budgets: 60 fps 16.67 ms, 120 fps 8.33 ms, 30 fps 33.33 ms")

var r = FrameRecorder(capacity: 100)
for i in 1...100 { r.record(Float(i)) }
check(r.percentile(50) == 50 && r.percentile(95) == 95 && r.percentile(99) == 99 && r.percentile(100) == 100, "percentiles of 1...100 ms: p50 50, p95 95, p99 99")
check(abs(r.mean - 50.5) < 1e-4, "mean 50.5")

var ring = FrameRecorder(capacity: 10)
for i in 1...25 { ring.record(Float(i)) }
check(ring.count == 10 && ring.percentile(0.1) == 16 && ring.percentile(100) == 25, "ring keeps only the last 10 samples (16...25)")

var game = FrameRecorder(capacity: 600)
for i in 0..<600 { game.record(i % 100 == 99 ? 45 : 12) }       // steady 12 ms with a 45 ms hitch every 100 frames
check(abs(game.mean - 12.33) < 0.05 && game.percentile(50) == 12 && game.percentile(99.9) == 45, "average 12.3 ms hides the hitch, p99.9 shows 45 ms")
check(game.missed(budget: 16.67) == 6 && game.hitches() == 6, "6 missed frames in 600 (1%), all counted as hitches")

check(pipelinedFrameMs(cpu: 7, gpu: 12) == 12 && serialFrameMs(cpu: 7, gpu: 12) == 19, "pipelined: max(cpu, gpu) = 12 ms; serial would be 19 ms")
check(abs(presentedMs(workMs: 17, refreshHz: 60) - 33.33) < 0.01 && abs(presentedMs(workMs: 16, refreshHz: 60) - 16.67) < 0.01, "17 ms of work on a 60 Hz display is presented at 33.3 ms (30 fps)")

var th = ThermalModel()
var t: Float = 0, firstThrottle: Float? = nil
var scaleAt = [Float]()
while t < 1800 {
    th.step(dt: 1, watts: 1.8)
    t += 1
    if firstThrottle == nil && th.scale < 1 { firstThrottle = t }
    if Int(t) % 300 == 0 { scaleAt.append(th.scale) }
}
check(firstThrottle != nil && firstThrottle! > 60, "model starts throttling after \(firstThrottle ?? -1) s of full load (guessed constants)")
check(th.temp > 38 && th.temp < 46 && th.scale >= 0.5 && th.scale < 1, "30 min later: \(th.temp) C, clock scale \(th.scale)")
var cool = ThermalModel(); for _ in 0..<2000 { cool.step(dt: 1, watts: 0.6) }
check(abs(cool.temp - (25 + 0.6 * 12)) < 0.1 && cool.scale == 1, "a light load settles at ambient + P * R = \(cool.temp) C without throttling")
check(zip(scaleAt, scaleAt.dropFirst()).allSatisfy { $0 >= $1 - 1e-4 }, "clock scale never rises while the load stays constant")

if failures > 0 { print("\(failures) checks FAILED"); exit(1) }
print("all checks PASS")
