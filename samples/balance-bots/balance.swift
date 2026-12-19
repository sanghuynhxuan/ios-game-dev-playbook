// Balance bots for a tiny wave-defense sim. Run: swiftc -O balance.swift -o balance && ./balance
// The point is the BOT SUITE, not the game: the same sim is played by bots that must fail or
// succeed in a known way. If a lazy bot wins, the game does not need the player.
import Foundation

struct RNG { var s: UInt64
    mutating func next() -> Double { s = s &* 6364136223846793005 &+ 1442695040888963407
        return Double((s >> 33) & 0xFFFFFF) / Double(0x1000000) } }

// Resources the player controls: gold -> towers, upgrades; and a heal skill.
struct State { var gold = 120, towers = 1, dmgLevel = 0, baseHP = 20, wave = 0
               var healReady = true }
enum Action { case buyTower, upgrade, heal, wait }
typealias Bot = (State, inout RNG) -> Action

// Pure simulation, no drawing: this is what makes 10k runs possible.
func playWave(_ s: inout State, rng: inout RNG) {
    s.wave += 1
    let enemies = 6 + s.wave * 3
    let hp = 12.0 + Double(s.wave * s.wave) * 0.95
    let dps = Double(s.towers) * 4.0 * (1.0 + 0.6 * Double(s.dmgLevel))
    let timeToKill = Double(enemies) * hp / max(dps, 0.1)
    let leak = max(0, Int((timeToKill - 30.0) / 4.0 + rng.next() * 2))
    s.baseHP -= leak
    s.gold += 40 + enemies
}

func run(bot: Bot, seed: UInt64, waves: Int = 12) -> (won: Bool, hpLeft: Int) {
    var s = State(), rng = RNG(s: seed)
    for _ in 0..<waves {
        switch bot(s, &rng) {
        case .buyTower where s.gold >= 60: s.gold -= 60; s.towers += 1
        case .upgrade where s.gold >= 50:  s.gold -= 50; s.dmgLevel += 1
        case .heal where s.healReady:      s.baseHP += 6; s.healReady = false
        default: break
        }
        playWave(&s, rng: &rng)
        if s.baseHP <= 0 { return (false, 0) }
    }
    return (true, s.baseHP)
}

let lazy: Bot = { _, _ in .wait }                              // must lose 100%
let oneTrick: Bot = { _, _ in .buyTower }                      // must win <= 1/3
let noUpgrades: Bot = { s, r in s.wave % 2 == 0 ? .buyTower : .heal }   // drops one pillar
let decent: Bot = { s, r in
    if s.baseHP < 12 && s.healReady { return .heal }
    return r.next() < 0.5 ? .buyTower : .upgrade }

struct Spec { let name: String; let bot: Bot; let check: (Double) -> Bool; let rule: String }
let specs = [
    Spec(name: "lazy", bot: lazy, check: { $0 == 0 }, rule: "win rate == 0%"),
    Spec(name: "one-trick", bot: oneTrick, check: { $0 <= 1.0/3 }, rule: "win rate <= 33%"),
    Spec(name: "no-upgrades", bot: noUpgrades, check: { $0 <= 1.0/3 }, rule: "win rate <= 33%"),
    Spec(name: "decent", bot: decent, check: { $0 >= 0.25 && $0 <= 0.9 }, rule: "25%..90%"),
]
var failed = false
for sp in specs {
    let n = 200
    let wins = (0..<n).filter { run(bot: sp.bot, seed: UInt64($0) + 1).won }.count
    let rate = Double(wins) / Double(n)
    let ok = sp.check(rate)
    if !ok { failed = true }
    print(String(format: "%-12@ win %5.1f%%  need %@  %@", sp.name as NSString, rate * 100,
                 sp.rule as NSString, (ok ? "PASS" : "FAIL") as NSString))
}
exit(failed ? 1 : 0)
