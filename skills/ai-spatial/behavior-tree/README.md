# Behavior tree

## What it is
A behavior tree (BT) is a tree of small nodes that is ticked from the root every AI frame. Each node returns success, failure or running, and composite nodes (sequence, selector) decide which child to run next. It gives designers and programmers a readable priority list instead of a tangle of state flags, and it handles "this action takes several frames" through the running state.

## When to use / when not
Use it for enemies and NPCs with a handful of prioritised behaviours that must react to the world: patrol, chase, attack, search, flee.

Do not use it when:
- the AI is a few states with clear transitions (a 3 state machine is simpler);
- decisions are about trade-offs, not priorities: use [utility AI](../utility-ai/) (or put a utility selector inside one BT node);
- you need hundreds of agents with heavy trees every frame: budget with [time slicing](../time-slicing-and-budgeting/).

## How it works
Statuses: `success`, `failure`, `running`.

| Node | Behaviour |
|---|---|
| Action | does work, may return running over many ticks |
| Condition | pure check: success or failure, never running |
| Sequence | ticks children in order; fails at the first failure; succeeds when all succeed ("AND") |
| Selector | ticks children in priority order; succeeds at the first success; fails when all fail ("OR") |
| Inverter | swaps success and failure |
| Succeeder | failure becomes success (optional step) |
| Repeater(n) | runs the child until it succeeded n times |
| Cooldown(s) | after a success, fails fast for s seconds without ticking the child |

The running state and memory:
- A composite remembers which child returned running (`current`).
- `memory: true`: next tick resumes at that child and skips the earlier ones. Cheap, but blind: a new threat will not be noticed until the running child finishes.
- `memory: false` (reactive): re-evaluates from the first child every tick. A higher priority condition can take over at once. The previously running child is aborted exactly once (`abort`), so it can release resources (reset a wind-up, stop an animation).

Rule of thumb used in the example: reactive on the nodes that choose between priorities (the root, "engage"), memory on long scripted routines (the investigate sequence).

Cost per tick is O(nodes visited), usually 5 to 30 for a typical enemy. Memory per tree instance is a few words per composite (`current`), plus per-agent data in the context. This sample shares one tree object per agent (nodes hold state); for many agents, make the tree stateless and store `current` indices per agent instead.

The guard example (a corridor, positions are numbers):
```
Selector (reactive) "root"
 |- Sequence (reactive) "engage"
 |   |- Condition canSee
 |   '- Selector (reactive) "fight"
 |       |- Sequence "melee": Condition inRange, Action attack (3 tick windup)
 |       '- Action chase
 |- Sequence (memory) "investigate"
 |   |- Condition hasLastSeen
 |   |- Action goToLastSeen
 |   |- Action lookAround (3 ticks)
 |   '- Action forget
 '- Action patrol
```
Real output of `--demo` (player appears at tick 6, hides at tick 12; the guard sees at distance 8 or less):
```
9  guard 10.0 running canSee > hasLastSeen > patrol
10 guard 11.0 running canSee > inRange > chase > abort:patrol
12 guard 13.0 running canSee > abort:chase > hasLastSeen > goToLastSeen
17 guard 18.0 running canSee > goToLastSeen > lookAround
19 guard 18.0 success canSee > lookAround > forget
20 guard 17.0 running canSee > hasLastSeen > patrol
```
It walks to where the player was last seen, looks around for 3 ticks, forgets, and goes back to patrol.

Numbers marked as starting guesses: sight range 8, attack range 1.5, wind-up 3 ticks, look-around 3 ticks, AI tick rate 10 Hz (0.1 s per tick in the example). Running the BT at 5 to 10 Hz instead of every frame is a common saving.

## Code walk-through
Files: `BehaviorTree.swift` (nodes), `GuardExample.swift` (the tree above), `main.swift` (tests, `--demo`).

Every node subclasses `BTNode<C>` with `tick` and `abort`. The `Traceable` context lets leaves record their name, which makes tick order testable.

The key trick is `settle`: after a composite finds out which child it ended on, it aborts a previously running child that it did not return to:
```swift
fileprivate func settle(_ end: Int, _ ctx: inout C) {
    if current >= 0 && current != end { children[current].abort(&ctx) }
}
```
The sequence tick, with memory:
```swift
var i = (memory && current >= 0) ? current : 0
while i < children.count {
    switch children[i].tick(&ctx) {
    case .running: settle(i, &ctx); current = i; return .running
    case .failure: settle(i, &ctx); current = -1; return .failure
    case .success: i += 1
    }
}
```
`Action.abort` only fires if the action really was running, then calls your `onAbort` (for example `windup = 0`). The guard's `attack` uses this to cancel the wind-up when the player leaves melee range.

## Pitfalls
- Forgetting abort: an interrupted action keeps stale state (a half done wind-up) and misbehaves next time. Always reset in `onAbort`.
- Memory selector at the root: the agent ignores a new threat until its current action ends. Make priority nodes reactive.
- Running a condition inside a memory sequence and expecting it to be re-checked: it is skipped while a later child runs. Put guard conditions in a reactive composite, or repeat them.
- Actions that never return running but take multiple frames (they block). Return running and keep a progress counter.
- State stored in nodes shared between agents. Either one tree per agent or per-agent state in the context.
- Cooldowns on `Date()`: use game time from the context or tests become flaky and the cooldown ignores pause.
- Trees that keep growing. If you have more than about 7 children under one selector, group them or switch to utility scoring.
- Blackboard strings and casts hide bugs; a typed context struct (as here) gets compile-time checks.

## How we test it
`main.swift` has 10 groups (about 30 assertions), prints `all checks PASS`. Tick order is asserted through the trace:
- sequence order and early exit; selector order and early exit;
- running with memory: tick 1 `[a, b]`, tick 2 `[b]` (a skipped), tick 3 `[b, c]`, tick 4 starts again at `a`;
- reactive sequence re-ticks `a` every frame;
- interruption: `["enemyNear", "abort:swing", "idle"]` and `onAbort` called exactly once;
- a memory selector keeps the low priority child, a reactive one switches and aborts it;
- inverter, succeeder, repeater, cooldown (game-time based);
- guard scenario end to end: patrol, spot, chase, hit, attack interrupted (windup reset), hide, walk to the last seen spot (not the hidden player), look around, forget;
- search interrupted by a new sighting the same frame; deterministic traces.

Run:
```
swiftc -O BehaviorTree.swift GuardExample.swift main.swift -o /tmp/bt && /tmp/bt
/tmp/bt --demo      # prints the tick log of a 40 tick guard scenario
```

## Try this
1. Change the root selector to `memory: true` and replay `--demo`: how many ticks late does the guard react to the player?
2. Add a `flee` branch at top priority when health is below 25% and an `onAbort` that stops the run animation.
3. Wrap `lookAround` in a `Cooldown(5)` so the guard does not search again right after finishing, and read the trace.
