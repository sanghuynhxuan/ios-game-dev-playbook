# State machines (flat and hierarchical)

```
alive            hit -> hurt, die -> dead  (inherited by every state below)
  grounded       jumpPress -> jump (guard: not crouch), leftGround -> fall
    idle         moveStart -> run, crouchDown -> crouch
    run          moveStop -> idle, crouchDown -> crouch
    crouch       crouchUp -> idle
  airborne
    jump         apex -> fall
    fall         land -> grounded (resolves to idle)
  hurt           recover -> grounded, hit -> hurt (restart)
dead             terminal, no transitions
```

## What it is

A finite state machine (FSM) says a character is in exactly one state (idle, run, jump, hurt) and only a fixed list of events can move it to another. The version here is generic over your own `enum`s, supports `enter`/`exit`/`update` callbacks, and is **hierarchical**: a state can have a parent, children inherit the parent's transitions, and moving between states runs the right exits and enters. It replaces the pile of `isJumping`, `isHurt`, `isCrouching` booleans that breeds impossible combinations.

## When to use / when not

Use it for player characters, enemies and bosses, UI flows (menu, pause, game over), tutorials, anything with modes that must not overlap. Do not use it for pure data (an inventory), for things that are really continuous (a health bar), or when you have 30 states each connected to 20 others: then reach for a behaviour tree or a utility score instead. Rule of thumb: if you are adding a boolean to remember "also", you probably need a state or a child state.

## How it works

Ingredients:

- **States and events** are your own `Hashable` enums. Events are facts ("jump pressed", "landed"), not commands.
- **Transition table**: `table[state][event] = Edge(to:, guard:)`. Only listed pairs move; everything else is ignored (not an error, because input arrives at every time).
- **Hierarchy**: `parent(state)` gives the super state. When an event arrives, we look at the current leaf, then its parent, and so on. The first state with an entry for the event wins, so a child can override its parent.
- **Exit and enter order**: compute the root-to-state chain of the current and the target; keep the common prefix (the lowest common ancestor and above) untouched; call `exit` from the leaf up to just below the common part, then `enter` from just below it down to the target. Example from the tests, `run -> jump`: `exit run, exit grounded, enter airborne, enter jump` (alive is never touched).
- **Composite targets**: a transition to a composite state (`land -> grounded`) resolves to its `initial` child (`idle`).
- **Guards**: a guard closure can veto an edge (cannot jump out of a crouch). If it vetoes, the event is dropped.
- **Update**: the machine calls `onUpdate` for the whole chain, parents first, then the leaf, and tracks `timeInState`.

Why hierarchy? The `hit` event is written once on `alive` and works from idle, run, crouch, jump and fall. Without hierarchy you would copy it into every state, and forget one.

Starting guesses (ours): keep a flat machine up to about 8 states; once you copy the same transition into 3 states, introduce a parent. More than 3 levels of nesting is usually a design smell.

| Part | Typical size | Advice |
|---|---|---|
| states per machine | 5 to 12 | split into two machines (movement, weapon) if more |
| nesting depth | 2 to 3 | deeper is hard to read |
| guards | 0 to 3 | keep them pure (no side effects) |
| callbacks | tiny | start an animation, set a timer; real logic goes in update |

## Code walk-through

`StateMachine.swift` (about 80 lines) and `Platformer.swift` (the example). The key is `transition`:

```swift
private func transition(to target: S) {
    let from = path(current), to = path(target)
    var common = 0
    while common < from.count, common < to.count, from[common] == to[common] { common += 1 }
    if from == to { common -= 1 }                 // self transition re-enters the state itself
    for s in from[common...].reversed() { onExit[s]?() }
    current = target
    timeInState = 0
    for s in to[common...] { onEnter[s]?() }
}

func send(_ event: E) -> Bool {
    var node: S? = current
    while let n = node {
        if let edge = table[n]?[event] {
            if let g = edge.guardFn, !g(current) { return false }
            transition(to: resolve(edge.to))
            return true
        }
        node = parent(n)
    }
    return false
}
```

- `path(s)` is the chain from the root down to `s`. The common prefix of two chains is exactly the set of states you do not leave.
- `send` walks up from the leaf, so inheritance and overriding come for free. It returns a `Bool` so the caller (input code) can know whether the event did anything, for example to play a "can't do that" sound.
- Setting `current` between the exits and the enters means `onEnter` callbacks already see the new state.
- `Platformer.swift` wires 10 states into one table: `hit` and `die` live on `alive`, `jumpPress` and `leftGround` on `grounded`, `land` on `fall`, and the guard on `jumpPress` refuses it in `crouch`.

## Pitfalls

1. **Sending the same event twice per frame.** Two `jumpPress` events in one frame can chain idle to jump to something else. Process one event at a time and apply `update` between them if order matters.
2. **Logic in enter/exit that triggers more transitions.** A callback that calls `send` re-enters the machine in the middle of a transition. Queue the event and send it after.
3. **Forgetting `exit`.** Starting a timer or a sound in `enter` and not stopping it in `exit` leaks into the next state. Put cleanup next to setup.
4. **Booleans next to the FSM.** `isGrounded` as a separate flag will disagree with the state. Derive it from the state (`path(current).contains(.grounded)`).
5. **Transitions on polled conditions.** "if vy < 0 then fall" every frame in each state is a copy-paste trap. Convert conditions to events once (`apex`, `land`) in one place.
6. **A state that cannot be left.** Test that every state has at least one way out (except terminal ones such as `dead`).
7. **Using states for timers.** A 0.2 s stun is a state with a `timeInState` check, not a separate boolean with its own countdown.

## How we test it

`main.swift` has 15 checks and prints `all checks PASS`. They prove: the start chain is entered in order; a sibling transition touches only the two leaves; an inherited transition crosses branches with the exact exit and enter order; illegal events change nothing and fire no callbacks; `hit` defined on the root works from a deep leaf; a self transition re-enters; composite targets resolve to their initial child; the crouch guard refuses and later allows the jump; `dead` ignores all 11 events; `timeInState` accumulates and resets; updates run root, parent, leaf; and a 20000 event random walk keeps the enter/exit callbacks perfectly nested, always matching the active chain, with the machine only ever resting in leaf states.

```
swiftc -O StateMachine.swift Platformer.swift main.swift -o fsm && ./fsm
```

## Try this

1. Add a `dash` state under `alive` that is entered from both `grounded` and `airborne` and returns to `fall` or `idle` depending on where it started. (Hint: store the origin in `enter`, then send a different event on finish.)
2. Add a second, independent machine for the weapon (`sheathed`, `drawn`, `attacking`) and let each ask the other through guards. What breaks if both try to own the "attacking" state?
3. Log every accepted event with its `timeInState` and replay the log into a fresh machine. It should end in the same state: that is your free replay and bug-report tool.
