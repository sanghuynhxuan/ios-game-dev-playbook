# dialogue-and-quest-state

## What it is

A branching dialogue graph where choices are gated by **flags** and set flags, quest status that is **derived from flags** (never stored twice), and a **checker** that finds missing targets, unreachable nodes, nodes gated forever, softlocks (a reachable state with nothing to say), and flags that are required but never set.

## When to use / when not

Use for RPG conversations, visual novels, tutorial scripts, quest givers, any content written by designers in data files where mistakes should fail a test, not a player.

Not a replacement for a full scripting language (loops, variables with numbers). Extend flags to integers when you need counters. Do not run LLM style free text through it.

## How it works

Data: `DNode(id, speaker, text, choices, isEnd, onEnter)`; `Choice(text, to, requires, sets)`; a flag is true if present in a `Set<String>`.

Runtime: `Runner` shows the choices whose `requires` are met, applies `sets`, moves to the target, then applies the target's `onEnter`.

Quests: `Quest.status(flags)` is a pure function: done flag set means complete; start flag missing means not started; otherwise the first step whose flag is missing is the active step. Because dialogue and quests share one flag set, the journal cannot disagree with what the NPC says.

The checker runs three passes:

| Pass | Finds | How |
|---|---|---|
| Structural | Missing targets, unreachable nodes | Graph search ignoring conditions |
| Flag usage | Required but never set, set but never read (warning) | Collect reads and writes |
| State search | Gated forever, softlocks | Breadth first over `(node, flag set)` states, honoring requirements, up to a state limit |

For the healthy sample graph the state search explores 11 states. A softlock is a reachable state at a non end node where no available choice exists. Always give conversations a fallback choice ("Never mind") with no requirements.

The state space can blow up with many independent flags. The limit (100k) stops it; if you hit it, split the graph by NPC.

## Code walk-through

```swift
while head < queue.count && visited.count < stateLimit {
    let (id, f) = queue[head]; head += 1
    let n = g.nodes[id]!
    let usable = n.choices.filter { satisfied($0.requires, f) && g.nodes[$0.to] != nil }
    if usable.isEmpty && !n.isEnd { soft.insert(id) }          // softlock
    for c in usable {
        let f2 = apply(g.nodes[c.to]!.onEnter, apply(c.sets, f)); reachedNodes.insert(c.to)
        let k = key(c.to, f2)
        if !visited.contains(k) { visited.insert(k); queue.append((c.to, f2)) }
    }
}
r.gated = seen.subtracting(reachedNodes).sorted()               // on paper reachable, never in practice
```

## Pitfalls

1. **Turn-in choice still offered after completion.** Our first draft had this bug, caught by a test: always require `done == false` on repeatable offers.
2. **Flags set by game code, not by dialogue.** The checker reports them as "never set". Pass them as `initialFlags` (or a list of externally set flags) so the report stays useful.
3. **Typos in flag names.** `quest.rat.started` versus `quest.rats.started`. The "never set" and "never read" lists catch most of them.
4. **Storing quest status separately.** Two sources of truth drift. Derive.
5. **No fallback choice.** One missing condition combination traps the player. The softlock search finds it.
6. **Reading `Dictionary` order for choices.** Use arrays for choices so the UI order is stable and saves reload identically.
7. **Localized text as ids.** Use stable node ids, keep strings in a table.

## How we test it

17 checks: healthy graph passes; unused flag warning; runner hides and shows the right choices at each step; refused unavailable choice; quest flags; a deliberately broken graph with four bugs gets exact reports (missing target, unreachable node, never-set flags, softlock, gated nodes); and the four quest status transitions.

```
swiftc -O Dialogue.swift main.swift -o /tmp/dlg && /tmp/dlg
```

## Try this

1. Add a counter condition (`gold >= 20`) by modeling gold as flags `gold.20`, `gold.50`. What does it do to the state count?
2. Make the checker accept a list of "external flags" and print the shortest choice sequence that reaches each node (store parent pointers in the search).
3. Write a node whose only exit needs a flag that a later node sets, and watch the checker call it a softlock. Fix it with a fallback choice.
