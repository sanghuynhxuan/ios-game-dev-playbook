import Foundation
var fails = 0
func check(_ ok: Bool, _ msg: String) { if !ok { fails += 1; print("FAIL:", msg) } else { print("ok  :", msg) } }

// Fixed step: a 0.25 s hitch at 60 Hz must be clamped to maxSteps, not 15 steps.
var fs = FixedStepper(hz: 60)
let big = fs.advance(0.25); check(big.steps == 5, "hitch clamped to 5 steps (got \(big.steps))")
var fs2 = FixedStepper(hz: 60); var total = 0
for _ in 0..<120 { total += fs2.advance(1.0 / 144).steps }          // 120 frames at 144 fps
check(abs(total - 50) <= 1, "144 fps render drives ~50 sim steps in 120 frames (got \(total))")

// Coyote: jump allowed 0.08 s after leaving ground, not 0.2 s after.
var c = Coyote(); c.update(dt: 0.016, grounded: true)
c.update(dt: 0.08, grounded: false); check(c.consumeJump(), "coyote: jump 80 ms after ledge works")
var c2 = Coyote(); c2.update(dt: 0.016, grounded: true); c2.update(dt: 0.2, grounded: false)
check(!c2.consumeJump(), "coyote: jump 200 ms after ledge refused")
var c3 = Coyote(); c3.update(dt: 0.016, grounded: true); c3.update(dt: 0.05, grounded: false)
check(c3.consumeJump() && !c3.consumeJump(), "coyote: consumed once only (no double jump)")

// Buffer: press 100 ms before landing still fires; 200 ms before does not.
var b = InputBuffer(); b.press(); b.update(dt: 0.1); check(b.take(), "buffer: press 100 ms early fires")
var b2 = InputBuffer(); b2.press(); b2.update(dt: 0.2); check(!b2.take(), "buffer: press 200 ms early dropped")

// Hit stop: frozen for the window, then resumes; total frozen time ~ 0.15 s for heavy.
var h = HitStop(); h.trigger(light: false); var frozenTime = 0.0
for _ in 0..<30 { let d = h.scaled(1.0 / 60); if d == 0 { frozenTime += 1.0 / 60 } }
check(abs(frozenTime - 0.15) < 0.02, "hit stop heavy freezes ~0.15 s (got \(frozenTime))")
check(!h.frozen, "hit stop ends")

// Shake: squared response.
var s = TraumaShake(); s.add(0.3); let small = s.offset(maxPixels: 20, noise: 1)
s.add(0.7); let large = s.offset(maxPixels: 20, noise: 1)
check(large > small * 8, "shake: trauma 1.0 is >8x the offset of 0.3 (\(small) vs \(large))")

// Smoothing: frame-rate independent. 1 s at 30 fps and at 240 fps must land in the same place.
func run(_ fps: Double) -> Double { var x = 0.0; for _ in 0..<Int(fps) { x = smooth(current: x, target: 1, halfLife: 0.25, dt: 1 / fps) }; return x }
check(abs(run(30) - run(240)) < 1e-9, "smooth(): same result at 30 and 240 fps")
check(easeOutBack(0.7) > 1.0 && abs(easeOutBack(1) - 1) < 1e-9, "easeOutBack overshoots then lands on 1")

print(fails == 0 ? "all checks PASS" : "\(fails) FAILED"); if fails > 0 { exit(1) }
