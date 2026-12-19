import Foundation

var failures = 0, checks = 0
func check(_ ok: Bool, _ name: String) {
    checks += 1
    if ok { print("ok   \(name)") } else { print("FAIL \(name)"); failures += 1 }
}
func N(_ id: String, _ speaker: String, _ text: String, _ choices: [Choice] = [], end: Bool = false, enter: [SetFlag] = []) -> DNode {
    var n = DNode(id: id, speaker: speaker, text: text); n.choices = choices; n.isEnd = end; n.onEnter = enter; return n
}
func graph(_ nodes: [DNode], start: String = "hello") -> DialogueGraph { DialogueGraph(start: start, nodes: Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0) })) }

// a healthy innkeeper dialogue with a rat quest
let good = graph([
    N("hello", "Innkeeper", "Rats in my cellar again.", [
        Choice(text: "I'll clear them.", to: "accept", requires: [Req("quest.rats.started", false)], sets: [SetFlag("quest.rats.started")]),
        Choice(text: "Rats dead.", to: "reward", requires: [Req("quest.rats.started"), Req("rats.killed"), Req("quest.rats.done", false)]),
        Choice(text: "Any news?", to: "news"),
        Choice(text: "Bye.", to: "bye", requires: [Req("quest.rats.done", false)]),
        Choice(text: "Thanks again.", to: "bye", requires: [Req("quest.rats.done")]),
    ]),
    N("accept", "Innkeeper", "Good. Cellar door is at the back.", [Choice(text: "On it.", to: "hello")]),
    N("reward", "Innkeeper", "Here are 20 coins.", [Choice(text: "Thanks.", to: "hello")], enter: [SetFlag("quest.rats.done"), SetFlag("rewarded")]),
    N("news", "Innkeeper", "Quiet week.", [Choice(text: "OK.", to: "hello")]),
    N("bye", "Innkeeper", "Take care.", end: true),
])
let initial: Flags = ["rats.killed"]       // set by the combat code when the player kills the rats
let rep = check(good, initialFlags: ["rats.killed"])
check(rep.ok, "healthy graph passes the checker (explored \(rep.statesExplored) states)")
check(rep.unusedFlags == ["rewarded"], "warns about flag 'rewarded' that nothing reads: \(rep.unusedFlags)")

// the runner follows conditions
var run = Runner(good, flags: initial)
check(run.available == [0, 2, 3], "before accepting: offers accept, news, bye (not turn-in)")
check(run.choose(0) && run.node == "accept" && run.flags.contains("quest.rats.started"), "choosing 'I'll clear them' sets the quest flag")
_ = run.choose(0)
check(run.available == [1, 2, 3], "after accepting: accept is hidden, turn-in appears (rats.killed is set)")
check(!run.choose(0), "an unavailable choice is refused")
_ = run.choose(1); _ = run.choose(0)
check(run.flags.contains("quest.rats.done") && run.available == [2, 4], "after reward: quest done, 'Thanks again' replaces 'Bye'")

// broken graph, with four deliberate bugs
let broken = graph([
    N("hello", "NPC", "Hi", [
        Choice(text: "Go", to: "a"),
        Choice(text: "Ghost", to: "nowhere"),                                   // bug 1: missing target
        Choice(text: "Secret", to: "vault", requires: [Req("has.key")]),        // bug 2: has.key is never set
    ]),
    N("a", "NPC", "Pick", [Choice(text: "Only if rich", to: "end", requires: [Req("rich")])]),   // bug 3: softlock, rich is never set
    N("vault", "NPC", "Gold!", end: true),
    N("orphan", "NPC", "Nobody links here", end: true),                         // bug 4: unreachable
    N("end", "NPC", "Done", end: true),
])
let br = check(broken)
check(br.missingTargets == ["hello -> nowhere"], "finds the missing target: \(br.missingTargets)")
check(br.unreachable == ["orphan"], "finds unreachable node: \(br.unreachable)")
check(br.neverSet == ["has.key", "rich"], "finds flags that are required but never set: \(br.neverSet)")
check(br.softlocks == ["a"], "finds the softlock node: \(br.softlocks)")
check(br.gated.sorted() == ["end", "vault"], "finds nodes gated forever by flags: \(br.gated)")
check(!br.ok, "report says not ok")

// quest status derived from flags
let q = Quest(id: "rats", steps: [QuestStep(id: "kill rats", doneWhen: "rats.killed")])
check(q.status([]) == .notStarted, "quest not started with no flags")
check(q.status(["quest.rats.started"]) == .active(step: "kill rats"), "active on first unfinished step")
check(q.status(["quest.rats.started", "rats.killed"]) == .active(step: "turn in"), "all steps done, waiting for turn in")
check(q.status(["quest.rats.started", "rats.killed", "quest.rats.done"]) == .complete, "complete once the done flag is set")
if failures == 0 { print("all checks PASS (\(checks))") } else { print("\(failures) FAILED"); exit(1) }
