import Foundation

public typealias StepID = String
public typealias FTUEEvent = String

public struct TutorialStep: Equatable {
    public var id: StepID
    public var prerequisites: [StepID]
    public var triggerEvent: FTUEEvent
    public var requiredCount: Int
    public var isOptional: Bool
    /// When true, completing this step flushes all completed ancestors into persisted checkpoint storage.
    public var isCheckpoint: Bool
    public var hints: [String]
    public var hintIntervalSec: Double

    public init(
        id: StepID,
        prerequisites: [StepID] = [],
        triggerEvent: FTUEEvent,
        requiredCount: Int = 1,
        isOptional: Bool = false,
        isCheckpoint: Bool = true,
        hints: [String] = [],
        hintIntervalSec: Double = 6.0
    ) {
        self.id = id
        self.prerequisites = prerequisites
        self.triggerEvent = triggerEvent
        self.requiredCount = max(1, requiredCount)
        self.isOptional = isOptional
        self.isCheckpoint = isCheckpoint
        self.hints = hints
        self.hintIntervalSec = max(0.1, hintIntervalSec)
    }
}

public enum GraphValidationIssue: Equatable {
    case duplicateID(StepID)
    case missingPrerequisite(step: StepID, missing: StepID)
    case cycle(nodes: [StepID])
    case unreachable(step: StepID)
}

public struct FTUECheckpoint: Codable, Equatable {
    public var persistedCompleted: [StepID]
    public var skippedSteps: [StepID]
    public var skippedAll: Bool

    public init(
        persistedCompleted: [StepID] = [],
        skippedSteps: [StepID] = [],
        skippedAll: Bool = false
    ) {
        self.persistedCompleted = persistedCompleted.sorted()
        self.skippedSteps = skippedSteps.sorted()
        self.skippedAll = skippedAll
    }
}

public struct FTUEHint: Equatable {
    public var stepID: StepID
    public var hintIndex: Int
    public var message: String
}

public struct FTUEUpdateOutput: Equatable {
    public var progressedSteps: [StepID]
    public var completedSteps: [StepID]
    public var emittedHint: FTUEHint?
    public var checkpointUpdated: Bool
    public var isFlowComplete: Bool

    public static func empty(isComplete: Bool) -> FTUEUpdateOutput {
        FTUEUpdateOutput(
            progressedSteps: [],
            completedSteps: [],
            emittedHint: nil,
            checkpointUpdated: false,
            isFlowComplete: isComplete
        )
    }
}

public final class TutorialFlowController {
    public let steps: [TutorialStep]
    private let stepByID: [StepID: TutorialStep]

    public private(set) var completedSteps: Set<StepID> = []
    public private(set) var persistedCompletedSteps: Set<StepID> = []
    public private(set) var skippedSteps: Set<StepID> = []
    public private(set) var skippedAll: Bool = false
    public private(set) var progressCounts: [StepID: Int] = [:]

    public private(set) var stallElapsed: Double = 0.0
    public private(set) var nextHintIndex: Int = 0
    private var trackedHintStepID: StepID?

    public init(steps: [TutorialStep], checkpoint: FTUECheckpoint? = nil) {
        self.steps = steps
        var lookup: [StepID: TutorialStep] = [:]
        for s in steps where lookup[s.id] == nil {
            lookup[s.id] = s
        }
        self.stepByID = lookup

        if let cp = checkpoint {
            let validIDs = Set(lookup.keys)
            self.persistedCompletedSteps = Set(cp.persistedCompleted).intersection(validIDs)
            self.completedSteps = self.persistedCompletedSteps
            self.skippedSteps = Set(cp.skippedSteps).intersection(validIDs)
            self.skippedAll = cp.skippedAll
        }
        self.trackedHintStepID = primaryActiveStep?.id
    }

    public convenience init(steps: [TutorialStep], checkpointJSON: Data?) {
        var decoded: FTUECheckpoint?
        if let data = checkpointJSON {
            decoded = try? JSONDecoder().decode(FTUECheckpoint.self, from: data)
        }
        self.init(steps: steps, checkpoint: decoded)
    }

    /// Static graph validator catching duplicate IDs, missing prerequisites, cycles, and unreachable/orphan steps.
    public static func validate(
        steps: [TutorialStep],
        entryStepIDs: Set<StepID>? = nil
    ) -> [GraphValidationIssue] {
        var issues: [GraphValidationIssue] = []
        var seen = Set<StepID>()
        var lookup: [StepID: TutorialStep] = [:]

        for step in steps {
            if seen.contains(step.id) {
                issues.append(.duplicateID(step.id))
            } else {
                seen.insert(step.id)
                lookup[step.id] = step
            }
        }

        // Check missing prerequisites and build forward adjacency (prereq -> dependent)
        var dependents: [StepID: [StepID]] = [:]
        var indegree: [StepID: Int] = [:]
        for step in steps where lookup[step.id] == step {
            indegree[step.id] = 0
        }

        for step in steps where lookup[step.id] == step {
            for pre in step.prerequisites {
                if lookup[pre] == nil {
                    issues.append(.missingPrerequisite(step: step.id, missing: pre))
                } else {
                    dependents[pre, default: []].append(step.id)
                    indegree[step.id, default: 0] += 1
                }
            }
        }

        // 3-color DFS on prerequisite edges to report cycle nodes deterministically
        // 0 = unvisited, 1 = visiting, 2 = done
        var color: [StepID: Int] = [:]
        var stack: [StepID] = []
        var reportedCycleSets: [Set<StepID>] = []

        func dfs(_ node: StepID) {
            color[node] = 1
            stack.append(node)
            if let step = lookup[node] {
                for pre in step.prerequisites where lookup[pre] != nil {
                    let c = color[pre, default: 0]
                    if c == 1 {
                        if let startIdx = stack.firstIndex(of: pre) {
                            let cycleNodes = Array(stack[startIdx...])
                            let cycleSet = Set(cycleNodes)
                            if !reportedCycleSets.contains(cycleSet) {
                                reportedCycleSets.append(cycleSet)
                                issues.append(.cycle(nodes: cycleNodes))
                            }
                        }
                    } else if c == 0 {
                        dfs(pre)
                    }
                }
            }
            stack.removeLast()
            color[node] = 2
        }

        for step in steps where color[step.id, default: 0] == 0 {
            dfs(step.id)
        }

        // Kahn topological reachability check (determines which steps can ever unlock)
        var queue: [StepID] = []
        for step in steps {
            if let deg = indegree[step.id], deg == 0 {
                let hasMissing = step.prerequisites.contains { lookup[$0] == nil }
                let allowedEntry = entryStepIDs?.contains(step.id) ?? true
                if !hasMissing && allowedEntry {
                    queue.append(step.id)
                }
            }
        }

        var reachable = Set<StepID>()
        var head = 0
        while head < queue.count {
            let cur = queue[head]
            head += 1
            if reachable.contains(cur) { continue }
            reachable.insert(cur)

            for next in dependents[cur, default: []] {
                indegree[next, default: 0] -= 1
                if indegree[next] == 0 {
                    let hasMissing = lookup[next]?.prerequisites.contains { lookup[$0] == nil } ?? false
                    if !hasMissing {
                        queue.append(next)
                    }
                }
            }
        }

        for step in steps where !reachable.contains(step.id) {
            issues.append(.unreachable(step: step.id))
        }

        return issues
    }

    public var isComplete: Bool {
        if skippedAll { return true }
        return steps.allSatisfy { step in
            completedSteps.contains(step.id) || skippedSteps.contains(step.id) || step.isOptional && !isUnlocked(step)
        } && unlockedSteps.isEmpty
    }

    private func isDone(_ id: StepID) -> Bool {
        completedSteps.contains(id) || skippedSteps.contains(id)
    }

    private func isUnlocked(_ step: TutorialStep) -> Bool {
        guard !skippedAll, !isDone(step.id) else { return false }
        return step.prerequisites.allSatisfy { isDone($0) }
    }

    /// All currently active (unlocked and incomplete) steps in deterministic definition order.
    public var unlockedSteps: [TutorialStep] {
        guard !skippedAll else { return [] }
        return steps.filter { isUnlocked($0) }
    }

    /// Primary active step (first unlocked step in definition order) used for HUD prompt and stall hints.
    public var primaryActiveStep: TutorialStep? {
        unlockedSteps.first
    }

    public func currentProgress(for id: StepID) -> Int {
        if completedSteps.contains(id) {
            return stepByID[id]?.requiredCount ?? 1
        }
        return progressCounts[id, default: 0]
    }

    public func exportCheckpoint() -> FTUECheckpoint {
        FTUECheckpoint(
            persistedCompleted: Array(persistedCompletedSteps),
            skippedSteps: Array(skippedSteps),
            skippedAll: skippedAll
        )
    }

    public func exportCheckpointJSON() -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(exportCheckpoint())) ?? Data()
    }

    public func recordPlayerActivity() {
        stallElapsed = 0.0
    }

    @discardableResult
    public func handleEvent(_ event: FTUEEvent) -> FTUEUpdateOutput {
        guard !skippedAll else { return .empty(isComplete: true) }

        let active = unlockedSteps
        var progressed: [StepID] = []
        var newlyCompleted: [StepID] = []
        var checkpointUpdated = false

        for step in active where step.triggerEvent == event {
            let nextCount = progressCounts[step.id, default: 0] + 1
            progressCounts[step.id] = nextCount
            progressed.append(step.id)

            if nextCount >= step.requiredCount {
                completedSteps.insert(step.id)
                progressCounts.removeValue(forKey: step.id)
                newlyCompleted.append(step.id)

                if step.isCheckpoint {
                    flushCheckpoint(through: step.id)
                    checkpointUpdated = true
                }
            }
        }

        if !progressed.isEmpty {
            stallElapsed = 0.0
            syncTrackedHintStep()
        }

        return FTUEUpdateOutput(
            progressedSteps: progressed,
            completedSteps: newlyCompleted,
            emittedHint: nil,
            checkpointUpdated: checkpointUpdated,
            isFlowComplete: isComplete
        )
    }

    @discardableResult
    public func step(dt: Double) -> FTUEUpdateOutput {
        guard dt > 0, !skippedAll else { return .empty(isComplete: isComplete) }
        syncTrackedHintStep()

        guard let active = primaryActiveStep else {
            return .empty(isComplete: isComplete)
        }

        guard nextHintIndex < active.hints.count else {
            return .empty(isComplete: isComplete)
        }

        stallElapsed += dt
        if stallElapsed >= active.hintIntervalSec {
            let idx = nextHintIndex
            let msg = active.hints[idx]
            nextHintIndex += 1
            stallElapsed = 0.0
            return FTUEUpdateOutput(
                progressedSteps: [],
                completedSteps: [],
                emittedHint: FTUEHint(stepID: active.id, hintIndex: idx, message: msg),
                checkpointUpdated: false,
                isFlowComplete: isComplete
            )
        }

        return .empty(isComplete: isComplete)
    }

    /// Skips the current primary active step ONLY if it is marked optional.
    @discardableResult
    public func skipOptional() -> Bool {
        guard !skippedAll, let active = primaryActiveStep, active.isOptional else {
            return false
        }
        skippedSteps.insert(active.id)
        progressCounts.removeValue(forKey: active.id)
        stallElapsed = 0.0
        syncTrackedHintStep()
        return true
    }

    /// Marks the entire onboarding flow skipped and updates persisted checkpoint state.
    public func skipAll() {
        skippedAll = true
        progressCounts.removeAll()
        stallElapsed = 0.0
        nextHintIndex = 0
        trackedHintStepID = nil
    }

    private func flushCheckpoint(through stepID: StepID) {
        // Persist this step and all completed prerequisite ancestors as a safe resume point.
        var stack: [StepID] = [stepID]
        var visited = Set<StepID>()
        while let cur = stack.popLast() {
            if visited.contains(cur) { continue }
            visited.insert(cur)
            if completedSteps.contains(cur) {
                persistedCompletedSteps.insert(cur)
            }
            if let st = stepByID[cur] {
                for pre in st.prerequisites {
                    stack.append(pre)
                }
            }
        }
    }

    private func syncTrackedHintStep() {
        let currentID = primaryActiveStep?.id
        if currentID != trackedHintStepID {
            trackedHintStepID = currentID
            stallElapsed = 0.0
            nextHintIndex = 0
        }
    }
}
