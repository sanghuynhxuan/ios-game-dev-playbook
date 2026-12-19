# card-game-engine-core

## What it is

The rules core of a two player card game with no UI: decks, zones (deck, hand, discard), an energy system, an **effect queue** that resolves card text in order, delayed effects, turn phases, a win check, and **deterministic replay** from a seed plus an action log.

## When to use / when not

Use it as the model under any deckbuilder, CCG or roguelike card battler. The same core runs the UI, a bot for balance testing, and a replay or bug report.

Not for real time card games, or ones with hidden information networking (you would add per player views and server authority on top). The effect set here is tiny on purpose: extend `Effect`, keep the queue.

## How it works

| Piece | Rule |
|---|---|
| Zones | `deck` (face down), `hand`, `discard`. Card count per player must never change |
| Phases | `start` (energy, draw 1, delayed effects fire), `main` (play cards), `end` (hand limit 7, shield expires) |
| Energy | `turnNumber / 2 + 1`, capped at 5 (starting guess) |
| Actions | `play(handIndex)` if affordable, or `endTurn`. Anything else returns false and changes nothing |
| Effect queue | Playing a card appends its effects to a FIFO queue, then `resolveQueue` pops one at a time. Effects that create effects append to the back |
| Delayed | `burn(n)` stores a damage effect that fires at the start of the opponent's next turn |
| Empty deck | Discard pile is shuffled (with the game RNG) into a new deck |
| Win | First player to 0 hp loses. Checked after every effect |

Damage hits shield first. All randomness (initial shuffles, recycles) goes through one seeded PCG32, so `(seed, decks, actions)` fully determines the game. Measured: 200 lazy bot games all end, average 10 turns; a 27 action game replays to an identical state hash.

Starting guesses: 20 hp, hand limit 7, 4 card opening hand, 20 card deck with costs 0 to 3. Tune with bot win rates, not by feel.

## Code walk-through

```swift
mutating func resolveQueue() {
    while !queue.isEmpty && winner == nil {
        let p = queue.removeFirst(); let me = p.source, foe = 1 - p.source
        switch p.effect {
        case .damage(let n):
            let absorbed = min(players[foe].shield, n)
            players[foe].shield -= absorbed; players[foe].hp -= n - absorbed
            if players[foe].hp <= 0 { winner = me }
        case .burn(let n): delayed.append(Delayed(effect: .damage(n), owner: me, fireAtStartOf: foe))
        case .draw(let n): drawCards(me, n)
        /* heal, shield, gainEnergy ... */
        }
    }
}
@discardableResult mutating func apply(_ a: Action) -> Bool {
    guard legal(a) else { return false }
    log.append(a) ...
```

The log only records accepted actions, so replaying it never hits an illegal one.

## Pitfalls

1. **Resolving effects recursively.** Nested calls make order depend on call depth and make triggers hard to reorder. Use a queue (or a stack if you want "last in resolves first" like some card games, but choose one on purpose).
2. **Card duplication on zone moves.** Remove from one zone and append to another in one place. The test asserts the card count after every action in 200 games.
3. **Hidden randomness.** `shuffled()` or `randomElement()` anywhere breaks replay. Use the game RNG only.
4. **UI deciding legality.** The core must refuse illegal plays, because bots, replays and network clients bypass the UI.
5. **Targets by array index.** If a zone changes while an effect resolves, an index points at another card. Use card ids for targets as soon as you add targeting.
6. **Win check only at end of turn.** Check after every effect or players "die later" and still trigger things.
7. **Replay by recording states.** Record inputs, not states: tiny logs, and bug reports become a seed plus a list.

## How we test it

15 checks: opening hands and determinism, card conservation at setup, energy gating (refused play changes nothing), FIFO effect order with shield, discard recycling, delayed burn timing, hand limit, 200 bot games (conservation, termination, winners), replay equals live state, a different seed diverges, and no moves after the game ends.

```
swiftc -O Cards.swift main.swift -o /tmp/cards && /tmp/cards
```

## Try this

1. Add a trigger card: "whenever you draw, deal 1". Implement by checking a trigger list inside `drawCards` and appending to the queue, then test order with a `draw(2)` card.
2. Run 1000 bot games with the starter deck swapped for a deck of only Strikes. Report the first player win rate. Is first player advantage a problem?
3. Add `exile` as a fourth zone and an effect that exiles the played card. Extend the conservation test accordingly.
