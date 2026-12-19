import Foundation

struct HurtConfig {
    var iframeDuration = 1.0     // seconds of invulnerability after a hit (player ~1.0, enemies usually 0)
    var flickerHz = 10.0         // full on/off cycles per second while invulnerable
    var comboScaling: [Double] = [1.0, 1.0, 0.85, 0.7, 0.55, 0.4, 0.3]   // damage multiplier by hit number in a chain
    var stunDecay = 0.12         // each extra hit in a chain shortens its stun by this fraction
    var minStunScale = 0.4       // ...but never below 40% of the base stun
}

struct Hit {
    var damage: Double
    var hitstun: Double = 0.3    // seconds the victim cannot act
}

struct Hurtable {
    var hp: Double
    private(set) var iframes = 0.0      // seconds of invulnerability left
    private(set) var hitstun = 0.0      // seconds of stun left
    private(set) var chain = 0          // hits taken in the current stun chain

    init(hp: Double) { self.hp = hp }

    var isDead: Bool { hp <= 0 }
    var invulnerable: Bool { iframes > 0 }
    var canAct: Bool { hitstun <= 0 && !isDead }

    mutating func update(dt: Double) {
        iframes = max(0, iframes - dt)
        hitstun = max(0, hitstun - dt)
        if hitstun == 0 { chain = 0 }          // chain ends when the victim recovers
    }

    /// Returns the damage actually dealt, or nil if the hit was ignored.
    @discardableResult
    mutating func receive(_ hit: Hit, cfg: HurtConfig) -> Double? {
        if isDead || invulnerable { return nil }
        let scale = cfg.comboScaling[min(chain, cfg.comboScaling.count - 1)]
        let dealt = min(hp, hit.damage * scale)
        hp -= dealt
        let stunScale = max(cfg.minStunScale, 1 - cfg.stunDecay * Double(chain))
        hitstun = max(hitstun, hit.hitstun * stunScale)
        chain += 1
        grantInvulnerability(cfg.iframeDuration)
        return dealt
    }

    /// Several sources can grant invulnerability (hit, dash, pickup). The longest one wins, they never shorten each other.
    mutating func grantInvulnerability(_ seconds: Double) { iframes = max(iframes, seconds) }

    /// Flicker: hidden on odd half-cycles while invulnerable, always visible otherwise.
    func isVisible(cfg: HurtConfig) -> Bool {
        if iframes <= 0 { return true }
        return Int(iframes * cfg.flickerHz * 2) % 2 == 0
    }
}
