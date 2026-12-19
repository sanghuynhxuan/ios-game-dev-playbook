import Foundation

struct Req { let flag: String; let value: Bool; init(_ f: String, _ v: Bool = true) { flag = f; value = v } }
struct SetFlag { let flag: String; let value: Bool; init(_ f: String, _ v: Bool = true) { flag = f; value = v } }

struct Choice {
    let text: String, to: String
    var requires: [Req] = [], sets: [SetFlag] = []
}
struct DNode {
    let id: String, speaker: String, text: String
    var choices: [Choice] = []
    var isEnd = false
    var onEnter: [SetFlag] = []
}
struct DialogueGraph { var start: String; var nodes: [String: DNode] }

typealias Flags = Set<String>        // a flag is true if it is in the set

func satisfied(_ reqs: [Req], _ f: Flags) -> Bool { reqs.allSatisfy { f.contains($0.flag) == $0.value } }
func apply(_ sets: [SetFlag], _ f: Flags) -> Flags { var o = f; for s in sets { if s.value { o.insert(s.flag) } else { o.remove(s.flag) } }; return o }

/// Runtime: which choices can the player see right now?
struct Runner {
    let graph: DialogueGraph
    private(set) var node: String
    private(set) var flags: Flags
    init(_ g: DialogueGraph, flags: Flags = []) { graph = g; node = g.start; self.flags = apply(g.nodes[g.start]!.onEnter, flags) }
    var available: [Int] { graph.nodes[node]!.choices.enumerated().filter { satisfied($0.element.requires, flags) }.map { $0.offset } }
    var finished: Bool { graph.nodes[node]!.isEnd }
    mutating func choose(_ i: Int) -> Bool {
        guard available.contains(i) else { return false }
        let c = graph.nodes[node]!.choices[i]
        flags = apply(c.sets, flags); node = c.to
        flags = apply(graph.nodes[node]!.onEnter, flags)
        return true
    }
}

struct Report {
    var missingTargets: [String] = []        // "from -> to" where "to" does not exist
    var unreachable: [String] = []           // never reached, even ignoring conditions
    var gated: [String] = []                 // reachable on paper, but no flag combination ever allows it
    var softlocks: [String] = []             // reachable state with no available choice at a non end node
    var neverSet: [String] = []              // flag is required somewhere, but nothing sets it
    var unusedFlags: [String] = []           // flag is set, but nothing reads it (warning)
    var statesExplored = 0
    var ok: Bool { missingTargets.isEmpty && unreachable.isEmpty && gated.isEmpty && softlocks.isEmpty && neverSet.isEmpty }
}

func check(_ g: DialogueGraph, initialFlags: Flags = [], stateLimit: Int = 100_000) -> Report {
    var r = Report()
    // structural pass
    for n in g.nodes.values.sorted(by: { $0.id < $1.id }) { for c in n.choices where g.nodes[c.to] == nil { r.missingTargets.append("\(n.id) -> \(c.to)") } }
    var seen: Set<String> = [g.start], stack = [g.start]
    while let id = stack.popLast() { for c in g.nodes[id]?.choices ?? [] where g.nodes[c.to] != nil && !seen.contains(c.to) { seen.insert(c.to); stack.append(c.to) } }
    r.unreachable = g.nodes.keys.filter { !seen.contains($0) }.sorted()
    // flag usage
    var read = Set<String>(), written = Set<String>()
    for n in g.nodes.values { n.onEnter.forEach { written.insert($0.flag) }; for c in n.choices { c.requires.forEach { read.insert($0.flag) }; c.sets.forEach { written.insert($0.flag) } } }
    r.neverSet = read.filter { $0.hasPrefix("!") == false && !written.contains($0) && !initialFlags.contains($0) }.sorted()
    r.unusedFlags = written.filter { !read.contains($0) }.sorted()
    // flag aware pass: explore (node, flags) states
    struct State: Hashable { let node: String; let flags: [String] }
    func key(_ n: String, _ f: Flags) -> State { State(node: n, flags: f.sorted()) }
    let startFlags = apply(g.nodes[g.start]!.onEnter, initialFlags)
    var visited: Set<State> = [key(g.start, startFlags)], queue = [(g.start, startFlags)], head = 0
    var reachedNodes: Set<String> = [g.start], soft = Set<String>()
    while head < queue.count && visited.count < stateLimit {
        let (id, f) = queue[head]; head += 1
        let n = g.nodes[id]!
        let usable = n.choices.filter { satisfied($0.requires, f) && g.nodes[$0.to] != nil }
        if usable.isEmpty && !n.isEnd { soft.insert(id) }
        for c in usable {
            let f2 = apply(g.nodes[c.to]!.onEnter, apply(c.sets, f)); reachedNodes.insert(c.to)
            let k = key(c.to, f2)
            if !visited.contains(k) { visited.insert(k); queue.append((c.to, f2)) }
        }
    }
    r.statesExplored = visited.count
    r.gated = seen.subtracting(reachedNodes).sorted()
    r.softlocks = soft.sorted()
    return r
}

// MARK: quests as derived state

struct QuestStep { let id: String; let doneWhen: String }          // done when this flag is set
struct Quest {
    let id: String; let steps: [QuestStep]
    var startFlag: String { "quest.\(id).started" }
    var doneFlag: String { "quest.\(id).done" }
    enum Status: Equatable { case notStarted, active(step: String), complete }
    /// Status is computed from flags, never stored separately, so it cannot disagree with the dialogue.
    func status(_ f: Flags) -> Status {
        if f.contains(doneFlag) { return .complete }
        if !f.contains(startFlag) { return .notStarted }
        for s in steps where !f.contains(s.doneWhen) { return .active(step: s.id) }
        return .active(step: "turn in")
    }
}
