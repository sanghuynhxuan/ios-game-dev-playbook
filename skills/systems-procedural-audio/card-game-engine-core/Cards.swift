import Foundation

struct PCG32: RandomNumberGenerator {
    private var state: UInt64 = 0, inc: UInt64 = 0
    init(seed: UInt64, stream: UInt64 = 54) { inc = (stream << 1) | 1; _ = nextU32(); state &+= seed; _ = nextU32() }
    mutating func nextU32() -> UInt32 {
        let old = state; state = old &* 6364136223846793005 &+ inc
        let x = UInt32(truncatingIfNeeded: ((old >> 18) ^ old) >> 27), r = UInt32(truncatingIfNeeded: old >> 59)
        return (x >> r) | (x << ((~r &+ 1) & 31))
    }
    mutating func next() -> UInt64 { (UInt64(nextU32()) << 32) | UInt64(nextU32()) }
    mutating func below(_ n: Int) -> Int { let b = UInt32(n), t = (0 &- b) % b; while true { let r = nextU32(); if r >= t { return Int(r % b) } } }
    mutating func unit() -> Double { Double(next() >> 11) * (1.0 / 9007199254740992.0) }
}

enum Effect: Equatable {
    case damage(Int), heal(Int), draw(Int), gainEnergy(Int), shield(Int)
    case burn(Int)            // delayed: opponent takes this damage at the start of their next turn
}
struct Card { let id: Int; let name: String; let cost: Int; let effects: [Effect] }

enum Phase { case start, main, end }
enum Action: Equatable { case play(Int), endTurn }

struct Player {
    var hp = 20, energy = 0, shield = 0
    var deck: [Card] = [], hand: [Card] = [], discard: [Card] = []
    var totalCards: Int { deck.count + hand.count + discard.count }
}
struct Pending { let effect: Effect; let source: Int }          // one item of the effect queue
struct Delayed { let effect: Effect; let owner: Int; let fireAtStartOf: Int }

struct Game {
    var players: [Player]
    var current = 0, turnNumber = 1, phase = Phase.main
    var queue: [Pending] = []
    var delayed: [Delayed] = []
    var rng: PCG32
    var winner: Int? = nil
    var log: [Action] = []
    let handLimit = 7, maxEnergy = 5

    init(seed: UInt64, decks: [[Card]]) {
        rng = PCG32(seed: seed)
        players = decks.map { var p = Player(); p.deck = $0; return p }
        for i in 0..<2 { shuffleDeck(i); drawCards(i, 4) }
        startTurn()
    }

    mutating func shuffleDeck(_ i: Int) {
        var d = players[i].deck
        for k in stride(from: d.count - 1, to: 0, by: -1) { d.swapAt(k, rng.below(k + 1)) }
        players[i].deck = d
    }
    mutating func drawCards(_ i: Int, _ n: Int) {
        for _ in 0..<n {
            if players[i].deck.isEmpty {                      // recycle the discard pile
                players[i].deck = players[i].discard; players[i].discard = []; shuffleDeck(i)
            }
            if players[i].deck.isEmpty { return }
            players[i].hand.append(players[i].deck.removeFirst())
        }
    }

    // MARK: turn phases
    mutating func startTurn() {
        phase = .start
        players[current].energy = min(maxEnergy, turnNumber / 2 + 1)
        drawCards(current, 1)
        let due = delayed.filter { $0.fireAtStartOf == current }
        delayed.removeAll { $0.fireAtStartOf == current }
        for d in due { queue.append(Pending(effect: d.effect, source: d.owner)) }
        resolveQueue()
        if winner == nil { phase = .main }
    }
    mutating func endTurn() {
        phase = .end
        while players[current].hand.count > handLimit { players[current].discard.append(players[current].hand.removeLast()) }
        players[current].shield = 0
        current = 1 - current; turnNumber += 1
        startTurn()
    }

    // MARK: effects
    /// FIFO queue: effects added while resolving go to the back, so a card resolves in printed order.
    mutating func resolveQueue() {
        while !queue.isEmpty && winner == nil {
            let p = queue.removeFirst(); let me = p.source, foe = 1 - p.source
            switch p.effect {
            case .damage(let n):
                let absorbed = min(players[foe].shield, n)
                players[foe].shield -= absorbed; players[foe].hp -= n - absorbed
                if players[foe].hp <= 0 { winner = me }
            case .heal(let n): players[me].hp = min(20, players[me].hp + n)
            case .draw(let n): drawCards(me, n)
            case .gainEnergy(let n): players[me].energy += n
            case .shield(let n): players[me].shield += n
            case .burn(let n): delayed.append(Delayed(effect: .damage(n), owner: me, fireAtStartOf: foe))
            }
        }
    }

    // MARK: actions
    func legal(_ a: Action) -> Bool {
        if winner != nil || phase != .main { return false }
        switch a {
        case .endTurn: return true
        case .play(let i): return i >= 0 && i < players[current].hand.count && players[current].hand[i].cost <= players[current].energy
        }
    }
    func legalActions() -> [Action] { ((0..<players[current].hand.count).map { Action.play($0) } + [.endTurn]).filter(legal) }

    @discardableResult mutating func apply(_ a: Action) -> Bool {
        guard legal(a) else { return false }
        log.append(a)
        switch a {
        case .endTurn: endTurn()
        case .play(let i):
            let card = players[current].hand.remove(at: i)
            players[current].energy -= card.cost
            players[current].discard.append(card)
            for e in card.effects { queue.append(Pending(effect: e, source: current)) }
            resolveQueue()
        }
        return true
    }

    /// Order independent summary of state for replay comparison.
    var hash: UInt64 {
        var h: UInt64 = 0xcbf29ce484222325
        func mix(_ v: Int) { h ^= UInt64(bitPattern: Int64(v)); h = h &* 0x100000001b3 }
        for p in players { mix(p.hp); mix(p.energy); mix(p.shield); p.deck.forEach { mix($0.id) }; mix(-1); p.hand.forEach { mix($0.id) }; mix(-2); p.discard.forEach { mix($0.id) } }
        mix(current); mix(turnNumber); mix(winner ?? -9)
        return h
    }
}

func starterDeck() -> [Card] {
    var d: [Card] = [], id = 0
    func add(_ n: Int, _ name: String, _ cost: Int, _ e: [Effect]) { for _ in 0..<n { d.append(Card(id: id, name: name, cost: cost, effects: e)); id += 1 } }
    add(6, "Strike", 1, [.damage(3)]); add(4, "Guard", 1, [.shield(3)]); add(3, "Study", 1, [.draw(2)])
    add(3, "Fireball", 3, [.damage(6), .burn(2)]); add(2, "Tonic", 2, [.heal(4), .draw(1)]); add(2, "Surge", 0, [.gainEnergy(1), .damage(1)])
    return d
}
