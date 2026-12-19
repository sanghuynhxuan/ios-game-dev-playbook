import Foundation

var passedChecks = 0
var failedChecks = 0

func check(_ condition: Bool, _ message: String) {
    if condition {
        passedChecks += 1
        print("[PASS] \(message)")
    } else {
        failedChecks += 1
        print("[FAIL] \(message)")
    }
}

func makeSampleFTUEGraph() -> [TutorialStep] {
    [
        TutorialStep(
            id: "move",
            prerequisites: [],
            triggerEvent: "player_moved",
            requiredCount: 1,
            isOptional: false,
            isCheckpoint: true,
            hints: ["Drag the left thumbstick to move.", "Hold the left stick toward the glowing beacon."],
            hintIntervalSec: 5.0
        ),
        TutorialStep(
            id: "collect_coins",
            prerequisites: ["move"],
            triggerEvent: "coin_collected",
            requiredCount: 3,
            isOptional: false,
            isCheckpoint: true,
            hints: ["Walk over 3 gold coins."],
            hintIntervalSec: 6.0
        ),
        TutorialStep(
            id: "dodge_tip",
            prerequisites: ["move"],
            triggerEvent: "player_dodged",
            requiredCount: 1,
            isOptional: true,
            isCheckpoint: true,
            hints: ["Swipe right to dodge (optional)."],
            hintIntervalSec: 6.0
        ),
        TutorialStep(
            id: "craft_open",
            prerequisites: ["collect_coins", "dodge_tip"],
            triggerEvent: "craft_menu_opened",
            requiredCount: 1,
            isOptional: false,
            isCheckpoint: false,
            hints: ["Tap the Craft icon in the bottom bar."],
            hintIntervalSec: 5.0
        ),
        TutorialStep(
            id: "craft_confirm",
            prerequisites: ["craft_open"],
            triggerEvent: "item_crafted",
            requiredCount: 1,
            isOptional: false,
            isCheckpoint: true,
            hints: ["Tap Craft Sword to finish."],
            hintIntervalSec: 5.0
        )
    ]
}

// 1. Valid sample graph passes static validation with zero issues
do {
    let issues = TutorialFlowController.validate(steps: makeSampleFTUEGraph(), entryStepIDs: ["move"])
    check(issues.isEmpty, "Valid 5-step branching FTUE graph passes static validation with 0 issues")
}

// 2. Linear progression advances only on matching event
do {
    let flow = TutorialFlowController(steps: makeSampleFTUEGraph())
    let initialActive = flow.primaryActiveStep?.id
    let out = flow.handleEvent("player_moved")
    check(initialActive == "move" &&
          out.completedSteps == ["move"] &&
          out.checkpointUpdated &&
          flow.completedSteps.contains("move"),
          "Matching trigger event completes active step and updates checkpoint")
}

// 3. Wrong/unrelated event is ignored and does not advance progress
do {
    let flow = TutorialFlowController(steps: makeSampleFTUEGraph())
    let out = flow.handleEvent("item_crafted") // locked + wrong trigger for active step
    check(out.progressedSteps.isEmpty &&
          out.completedSteps.isEmpty &&
          flow.primaryActiveStep?.id == "move",
          "Wrong or locked trigger event is ignored cleanly")
}

// 4. Prerequisites gate branching steps until both branches complete
do {
    let flow = TutorialFlowController(steps: makeSampleFTUEGraph())
    _ = flow.handleEvent("player_moved")
    // Now both collect_coins and dodge_tip are unlocked, but craft_open is still locked
    let activeAfterMove = Set(flow.unlockedSteps.map { $0.id })
    _ = flow.handleEvent("coin_collected")
    _ = flow.handleEvent("coin_collected")
    _ = flow.handleEvent("coin_collected")
    let craftUnlockedEarly = flow.unlockedSteps.contains { $0.id == "craft_open" }
    _ = flow.handleEvent("player_dodged")
    let craftUnlockedAfterBoth = flow.unlockedSteps.contains { $0.id == "craft_open" }

    check(activeAfterMove == ["collect_coins", "dodge_tip"] &&
          !craftUnlockedEarly &&
          craftUnlockedAfterBoth,
          "Join step (craft_open) stays gated until both collect_coins and dodge_tip finish")
}

// 5. Checkpoint save (JSON) and reload resumes mid-flow without replaying completed steps
do {
    let steps = makeSampleFTUEGraph()
    let flow1 = TutorialFlowController(steps: steps)
    _ = flow1.handleEvent("player_moved")
    _ = flow1.handleEvent("coin_collected")
    _ = flow1.handleEvent("coin_collected")
    _ = flow1.handleEvent("coin_collected")
    let json = flow1.exportCheckpointJSON()

    let flow2 = TutorialFlowController(steps: steps, checkpointJSON: json)
    check(flow2.completedSteps == ["move", "collect_coins"] &&
          flow2.primaryActiveStep?.id == "dodge_tip",
          "JSON checkpoint reload restores completed steps without replaying them")
}

// 6. Killing app mid-multi-part step or before checkpoint boundary rewinds to last safe checkpoint
do {
    let steps = makeSampleFTUEGraph()
    let flow1 = TutorialFlowController(steps: steps)
    _ = flow1.handleEvent("player_moved")
    // Partial multi-part progress: 2 of 3 coins collected, then app killed
    _ = flow1.handleEvent("coin_collected")
    _ = flow1.handleEvent("coin_collected")
    let cpMidCoins = flow1.exportCheckpointJSON()
    let reloadedMidCoins = TutorialFlowController(steps: steps, checkpointJSON: cpMidCoins)

    // Finish coins + dodge, then complete non-checkpoint craft_open and kill app before craft_confirm
    _ = flow1.handleEvent("coin_collected")
    _ = flow1.handleEvent("player_dodged")
    let openOut = flow1.handleEvent("craft_menu_opened")
    let cpMidCraft = flow1.exportCheckpointJSON()
    let reloadedMidCraft = TutorialFlowController(steps: steps, checkpointJSON: cpMidCraft)

    check(reloadedMidCoins.primaryActiveStep?.id == "collect_coins" &&
          reloadedMidCoins.currentProgress(for: "collect_coins") == 0 &&
          openOut.completedSteps == ["craft_open"] &&
          !openOut.checkpointUpdated &&
          reloadedMidCraft.primaryActiveStep?.id == "craft_open",
          "App kill mid-multi-part (2/3 coins) or pre-checkpoint (craft_open) rewinds to last safe checkpoint")
}

// 7. skipOptional skips optional step but refuses mandatory step
do {
    let flow = TutorialFlowController(steps: makeSampleFTUEGraph())
    let skipMandatory = flow.skipOptional() // active is "move" (mandatory)
    _ = flow.handleEvent("player_moved")
    _ = flow.handleEvent("coin_collected")
    _ = flow.handleEvent("coin_collected")
    _ = flow.handleEvent("coin_collected")
    // Active is now "dodge_tip" (optional)
    let skipOpt = flow.skipOptional()
    let craftNowActive = flow.primaryActiveStep?.id == "craft_open"

    check(!skipMandatory && skipOpt && craftNowActive && flow.skippedSteps.contains("dodge_tip"),
          "skipOptional refuses mandatory step, skips optional step, and unlocks downstream step")
}

// 8. skipAll marks flow complete and persists across JSON reload
do {
    let steps = makeSampleFTUEGraph()
    let flow1 = TutorialFlowController(steps: steps)
    flow1.skipAll()
    let json = flow1.exportCheckpointJSON()
    let flow2 = TutorialFlowController(steps: steps, checkpointJSON: json)
    check(flow1.isComplete && flow2.isComplete && flow2.skippedAll && flow2.primaryActiveStep == nil,
          "skipAll completes FTUE immediately and persists across checkpoint reload")
}

// 9. Inactivity stall timer emits progressive hints at threshold and stops after final hint
do {
    let flow = TutorialFlowController(steps: makeSampleFTUEGraph())
    let t1 = flow.step(dt: 3.0) // 3.0 s < 5.0 s -> no hint
    let t2 = flow.step(dt: 2.5) // 5.5 s >= 5.0 s -> hint 0
    let t3 = flow.step(dt: 5.0) // -> hint 1
    let t4 = flow.step(dt: 10.0) // exhausted -> no more hints

    check(t1.emittedHint == nil &&
          t2.emittedHint == FTUEHint(stepID: "move", hintIndex: 0, message: "Drag the left thumbstick to move.") &&
          t3.emittedHint == FTUEHint(stepID: "move", hintIndex: 1, message: "Hold the left stick toward the glowing beacon.") &&
          t4.emittedHint == nil,
          "Inactivity timer emits progressive hints (0 then 1) at 5.0 s intervals and caps cleanly")
}

// 10. Player activity / progress resets stall timer so hints do not fire mid-action
do {
    let flow = TutorialFlowController(steps: makeSampleFTUEGraph())
    _ = flow.handleEvent("player_moved") // now on collect_coins (hintInterval = 6.0 s)
    _ = flow.step(dt: 4.5)
    _ = flow.handleEvent("coin_collected") // progress resets stallElapsed -> 0
    let afterProgress = flow.step(dt: 4.5) // 4.5 s < 6.0 s -> no hint
    let afterSilence = flow.step(dt: 2.0) // 6.5 s >= 6.0 s -> hint 0 fires

    check(afterProgress.emittedHint == nil &&
          afterSilence.emittedHint?.stepID == "collect_coins" &&
          afterSilence.emittedHint?.hintIndex == 0,
          "Progress event resets stall timer so hints only fire during genuine inactivity")
}

// 11. Static graph validator catches cycles and unreachable/orphan steps
do {
    let cyclicSteps = [
        TutorialStep(id: "a", prerequisites: ["b"], triggerEvent: "ev_a"),
        TutorialStep(id: "b", prerequisites: ["a"], triggerEvent: "ev_b")
    ]
    let cycleIssues = TutorialFlowController.validate(steps: cyclicSteps)
    let hasCycle = cycleIssues.contains {
        if case .cycle(let nodes) = $0 { return Set(nodes) == ["a", "b"] }
        return false
    }

    let orphanSteps = [
        TutorialStep(id: "start", prerequisites: [], triggerEvent: "ev_start"),
        TutorialStep(id: "next", prerequisites: ["start"], triggerEvent: "ev_next"),
        TutorialStep(id: "forgotten_orphan", prerequisites: [], triggerEvent: "ev_old"),
        TutorialStep(id: "broken_dep", prerequisites: ["nonexistent"], triggerEvent: "ev_broken")
    ]
    let orphanIssues = TutorialFlowController.validate(steps: orphanSteps, entryStepIDs: ["start"])
    let flaggedOrphan = orphanIssues.contains(.unreachable(step: "forgotten_orphan"))
    let flaggedMissing = orphanIssues.contains(.missingPrerequisite(step: "broken_dep", missing: "nonexistent"))
    let flaggedBrokenUnreachable = orphanIssues.contains(.unreachable(step: "broken_dep"))

    check(hasCycle && flaggedOrphan && flaggedMissing && flaggedBrokenUnreachable,
          "Static validator catches A <-> B cycles, missing prerequisites, and unreachable orphan steps")
}

// 12. Determinism and throughput benchmark
do {
    let steps = makeSampleFTUEGraph()
    func runFullFlow() -> (Data, [FTUEUpdateOutput]) {
        let f = TutorialFlowController(steps: steps)
        var outs: [FTUEUpdateOutput] = []
        outs.append(f.step(dt: 5.5))
        outs.append(f.handleEvent("player_moved"))
        outs.append(f.handleEvent("coin_collected"))
        outs.append(f.handleEvent("coin_collected"))
        outs.append(f.handleEvent("coin_collected"))
        _ = f.skipOptional()
        outs.append(f.handleEvent("craft_menu_opened"))
        outs.append(f.handleEvent("item_crafted"))
        return (f.exportCheckpointJSON(), outs)
    }

    let r1 = runFullFlow()
    let r2 = runFullFlow()

    let iters = 50_000
    let t0 = Date().timeIntervalSinceReferenceDate
    var completedTotal = 0
    for _ in 0..<iters {
        let f = TutorialFlowController(steps: steps)
        _ = f.handleEvent("player_moved")
        _ = f.handleEvent("coin_collected")
        _ = f.handleEvent("coin_collected")
        _ = f.handleEvent("coin_collected")
        _ = f.skipOptional()
        _ = f.handleEvent("craft_menu_opened")
        let fin = f.handleEvent("item_crafted")
        if fin.isFlowComplete { completedTotal += 1 }
    }
    let elapsed = max(1e-6, Date().timeIntervalSinceReferenceDate - t0)
    let flowsPerSec = Double(iters) / elapsed
    print(String(format: "[BENCH] full 5-step FTUE flows: %.2fK flows/s (%.3f ms for %d flows, completed=%d)",
                 flowsPerSec / 1e3, elapsed * 1000.0, iters, completedTotal))

    check(r1.0 == r2.0 && r1.1 == r2.1 && completedTotal == iters,
          "Deterministic FTUE replay produces bit-identical outputs and checkpoint JSON")
}

print("Summary: \(passedChecks) passed, \(failedChecks) failed")
if failedChecks > 0 {
    exit(1)
}
print("all checks PASS")
