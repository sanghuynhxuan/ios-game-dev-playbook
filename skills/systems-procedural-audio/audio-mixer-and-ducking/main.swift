import Foundation

var failures = 0, checks = 0
func check(_ ok: Bool, _ name: String) {
    checks += 1
    if ok { print("ok   \(name)") } else { print("FAIL \(name)"); failures += 1 }
}
func near(_ a: Double, _ b: Double, _ tol: Double) -> Bool { abs(a - b) <= tol }
let SR = 8000.0

// dB math
check(near(dbToLinear(0), 1, 1e-12) && near(dbToLinear(-6.0206), 0.5, 1e-4) && near(dbToLinear(20), 10, 1e-9), "dB to linear: 0 dB = 1, -6.02 dB = 0.5, +20 dB = 10")
check(near(linearToDb(dbToLinear(-17.3)), -17.3, 1e-9), "dB round trip")

// buses
let master = Bus("master", gainDb: -3)
let sfx = Bus("sfx", gainDb: -6, parent: master), music = Bus("music", gainDb: -10, parent: master)
check(near(sfx.effectiveDb, -9, 1e-9) && near(music.effectiveDb, -13, 1e-9), "bus chain adds dB: sfx -9, music -13")
master.muted = true
check(sfx.linear == 0 && music.linear == 0, "muting master silences children")
master.muted = false

// signals
func tone(_ t: Double, _ f: Double, _ a: Double) -> Double { a * sin(2 * .pi * f * t) }
func voiceOn(_ t: Double) -> Bool { (1.0..<3.0).contains(t) || (4.0..<4.4).contains(t) }
let seconds = 6.0, n = Int(SR * seconds)
var ducker = Ducker(sampleRate: SR)
var gainDbSeries = [Double](), musicBefore = [Double](), musicAfter = [Double](), voiceSig = [Double](), limitedOut = [Double](), limGain = [Double]()
var lim = Limiter(sampleRate: SR)
for i in 0..<n {
    let t = Double(i) / SR
    let m = tone(t, 220, 0.5), v = voiceOn(t) ? tone(t, 600, 0.4) : 0
    let g = ducker.process(sidechain: v)
    musicBefore.append(m); musicAfter.append(m * g); voiceSig.append(v); gainDbSeries.append(linearToDb(g))
    // sum with a loud sfx burst at 2.0 to 2.3 s so the limiter has something to do
    let s = (2.0..<2.3).contains(t) ? tone(t, 90, 1.2) : 0
    let mixed = m * g + v + s
    limitedOut.append(lim.process(mixed)); limGain.append(lim.currentGain)
}
func idx(_ t: Double) -> Int { Int(t * SR) }

// ducking behaviour
check(near(gainDbSeries[idx(0.5)], 0, 0.01), "before the voice, music gain is 0 dB")
check(near(gainDbSeries[idx(2.8)], -12, 0.3), "during the voice, music sits at -12 dB (\(String(format: "%.2f", gainDbSeries[idx(2.8)])))")
// time constant: 63 percent of the way down within about attackMs after voice starts (plus nothing, detection is instant)
let target63 = -12 * 0.632
var tDown = 0.0; for i in idx(1.0)..<n where gainDbSeries[i] <= target63 { tDown = Double(i - idx(1.0)) / SR * 1000; break }
check(near(tDown, 60, 12), "attack: 63 percent of the duck reached in \(String(format: "%.0f", tDown)) ms (design 60)")
// release begins after hold (150 ms) + detector decay: find 63 percent recovery
var tUp = 0.0; for i in idx(3.0)..<n where gainDbSeries[i] >= -12 * (1 - 0.632) { tUp = Double(i - idx(3.0)) / SR * 1000; break }
check(tUp > 500 && tUp < 900, "release: 63 percent recovery \(String(format: "%.0f", tUp)) ms after the voice ends (slow, 500 ms + hold)")
check(gainDbSeries[idx(3.9)] > -4, "music has recovered to within 4 dB of full before the second line starts")
check(gainDbSeries[idx(4.3)] < -2 && gainDbSeries[idx(4.3)] > -12, "short second line ducks again to \(String(format: "%.1f", gainDbSeries[idx(4.3)])) dB, starting from partial recovery")

// quiet voice does not duck
var quietDuck = Ducker(sampleRate: SR); var minG = 0.0
for i in 0..<Int(SR) { minG = min(minG, linearToDb(quietDuck.process(sidechain: 0.005 * sin(Double(i) * 0.3)))) }
check(minG > -0.01, "voice below the -34 dB threshold never ducks the music")

// limiter
let ceiling = dbToLinear(-1)
let peak = limitedOut.map(abs).max()!
check(peak <= ceiling + 1e-9, "limiter: output peak \(String(format: "%.4f", peak)) never exceeds ceiling \(String(format: "%.4f", ceiling))")
let unlimitedPeak = (0..<n).map { i -> Double in abs(musicAfter[i] + voiceSig[i] + ((2.0..<2.3).contains(Double(i) / SR) ? tone(Double(i) / SR, 90, 1.2) : 0)) }.max()!
check(unlimitedPeak > 1.0, "without the limiter the mix would clip (peak \(String(format: "%.2f", unlimitedPeak)))")
var quiet = Limiter(sampleRate: SR); var same = true
for i in 0..<2000 { let x = 0.3 * sin(Double(i) * 0.1); if abs(quiet.process(x) - x) > 1e-12 { same = false } }
check(same, "limiter is transparent below the ceiling")
check(limGain[idx(5.5)] > 0.99, "limiter gain recovered to 1.0 well after the burst (\(String(format: "%.3f", limGain[idx(5.5)])))")
check(limGain[idx(2.1)] < 0.85, "limiter reduced gain during the burst (\(String(format: "%.2f", limGain[idx(2.1)])))")

if CommandLine.arguments.count > 2 && CommandLine.arguments[1] == "dump" {
    var s = "t,duck_db,music_before,music_after,limiter_gain,out_peak\n"
    let step = Int(SR * 0.01)
    var i = 0
    while i + step <= n {
        let pk = { (a: [Double]) in a[i..<(i + step)].map(abs).max()! }
        s += "\(Double(i) / SR),\(gainDbSeries[i]),\(pk(musicBefore)),\(pk(musicAfter)),\(limGain[i]),\(pk(limitedOut))\n"
        i += step
    }
    try? s.write(toFile: CommandLine.arguments[2] + "/mixer.csv", atomically: true, encoding: .utf8)
}
if failures == 0 { print("all checks PASS (\(checks))") } else { print("\(failures) FAILED"); exit(1) }
