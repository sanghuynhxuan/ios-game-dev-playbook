var failures = 0, checks = 0
func check(_ ok: Bool, _ name: String) {
    checks += 1
    if ok { print("ok   \(name)") } else { print("FAIL \(name)"); failures += 1 }
}
import Foundation
let deck = starterDeck()
func fresh(_ seed: UInt64) -> Game { Game(seed: seed, decks: [deck, deck]) }

var g = fresh(1)
check(g.players[0].hand.count == 5 && g.players[1].hand.count == 4, "opening hands: 4 cards each, active player drew 1 more")
check(fresh(1).hash == fresh(1).hash && fresh(1).hash != fresh(2).hash, "same seed same shuffle, other seed differs")
check(g.players[0].totalCards == deck.count, "no card lost or created at setup")

// energy rule
check(g.players[0].energy == 1, "turn 1 gives 1 energy")
var t = fresh(3)
t.players[0].hand = [Card(id: 900, name: "Big", cost: 3, effects: [.damage(9)])]
check(!t.apply(.play(0)) && t.players[1].hp == 20, "card costing 3 refused with 1 energy, nothing happens")

// effect ordering and shield
var s = fresh(4)
s.players[0].energy = 5
s.players[1].shield = 4
s.players[0].hand = [Card(id: 901, name: "Combo", cost: 1, effects: [.damage(3), .damage(3)])]
s.apply(.play(0))
check(s.players[1].shield == 0 && s.players[1].hp == 20 - 2, "shield absorbs first hit fully, then 3-1 carries: hp 18 (queue is FIFO)")

// draw effect and empty deck recycle
var d = fresh(5)
d.players[0].deck = []; d.players[0].discard = Array(deck.prefix(6)); let before = d.players[0].hand.count
d.drawCards(0, 2)
check(d.players[0].hand.count == before + 2 && d.players[0].discard.isEmpty, "empty deck recycles the discard pile")

// delayed burn
var b = fresh(6)
b.players[0].energy = 5
b.players[0].hand = [Card(id: 902, name: "Burn", cost: 1, effects: [.burn(2)])]
b.apply(.play(0)); check(b.players[1].hp == 20 && b.delayed.count == 1, "burn is delayed, no damage yet")
b.apply(.endTurn)
check(b.players[1].hp == 18 && b.delayed.isEmpty, "burn fires at the start of the victim's turn")

// hand limit
var h = fresh(7)
h.players[0].hand = Array(deck.prefix(10))
h.apply(.endTurn)
check(h.players[0].hand.count == 7 && h.players[0].discard.count == 3, "hand limit 7 enforced at end of turn")

// bot games: invariants + termination + replay
func botGame(_ seed: UInt64) -> (Game, [Action]) {
    var g = fresh(seed); var r = PCG32(seed: seed &+ 77); var steps = 0
    while g.winner == nil && steps < 2000 {
        let acts = g.legalActions()
        // lazy bot: prefers playing, ends turn 1 time in 4
        let a = acts.count > 1 && r.below(4) != 0 ? acts[r.below(acts.count - 1)] : Action.endTurn
        g.apply(a); steps += 1
        precondition(g.players[0].totalCards == deck.count && g.players[1].totalCards == deck.count, "card conservation")
    }
    return (g, g.log)
}
var finished = 0, turns = 0, conserved = true
for sd in 0..<200 { let (g, _) = botGame(UInt64(sd)); if g.winner != nil { finished += 1 }; turns += g.turnNumber
    if g.players[0].totalCards != deck.count { conserved = false } }
check(conserved, "200 bot games: card count never changes")
check(finished >= 190, "200 bot games: \(finished) finished with a winner (average \(turns / 200) turns)")

var (g1, log1) = botGame(11)
var replay = fresh(11); for a in log1 { replay.apply(a) }
check(replay.hash == g1.hash && replay.winner == g1.winner, "replay from seed + action log reproduces the final state (\(log1.count) actions)")
var wrong = fresh(11); for a in log1 { wrong.apply(a) }
var tampered = fresh(12); for a in log1 { tampered.apply(a) }
check(tampered.hash != wrong.hash, "same actions with another seed end in a different state")
check(g1.winner == nil || !g1.apply(.endTurn), "no actions accepted after the game ended")
if failures == 0 { print("all checks PASS (\(checks))") } else { print("\(failures) FAILED"); exit(1) }
