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

// 1. Initial root screen cannot be popped; back action invokes root-exit callback
do {
    let nav = MenuNavigationController(root: .mainMenu)
    var exitCalls = 0
    nav.onRootExitRequested = { exitCalls += 1 }
    let popRes = nav.pop()
    let backRes = nav.handleBackAction()
    check(popRes == .ignoredCannotPopRoot &&
          backRes == .rootExitRequested &&
          exitCalls == 1 &&
          nav.route == [.mainMenu],
          "Root screen cannot be popped and back triggers root-exit callback")
}

// 2. Push and pop restores previous screen's saved focus index
do {
    let nav = MenuNavigationController(root: .mainMenu, initialFocus: 0)
    nav.setFocusIndex(3)
    let p1 = nav.push(.settings, initialFocus: 1)
    nav.step(dt: 0.30)
    nav.setFocusIndex(4)
    let p2 = nav.push(.audioSettings, initialFocus: 2)
    nav.step(dt: 0.30)

    let pop1 = nav.pop()
    nav.step(dt: 0.30)
    let focusOnSettings = nav.activeFocusIndex
    let pop2 = nav.pop()
    let focusOnMain = nav.activeFocusIndex

    check(p1 == .pushed(.settings) &&
          p2 == .pushed(.audioSettings) &&
          pop1 == .popped(from: .audioSettings, to: .settings, restoredFocus: 4) &&
          focusOnSettings == 4 &&
          pop2 == .popped(from: .settings, to: .mainMenu, restoredFocus: 3) &&
          focusOnMain == 3,
          "Push and pop restore exact per-screen focus indices (4 then 3)")
}

// 3. Double-tap push during transition lock is ignored, then allowed after step(dt)
do {
    let nav = MenuNavigationController(root: .mainMenu, config: NavigationConfig(transitionLockDuration: 0.25))
    let first = nav.push(.shop)
    let duplicate = nav.push(.shop) // immediate double-tap within lock
    nav.step(dt: 0.10)
    let stillLocked = nav.push(.itemDetail)
    nav.step(dt: 0.20) // total 0.30 s > 0.25 s
    let unlocked = nav.push(.itemDetail)

    check(first == .pushed(.shop) &&
          duplicate == .ignoredTransitionLock &&
          stillLocked == .ignoredTransitionLock &&
          unlocked == .pushed(.itemDetail) &&
          nav.route == [.mainMenu, .shop, .itemDetail],
          "Transition lock (0.25 s) drops double-tap pushes and unlocks cleanly after dt")
}

// 4. replaceTop swaps top screen without growing stack depth
do {
    let nav = MenuNavigationController(root: .mainMenu)
    _ = nav.push(.shop)
    nav.step(dt: 0.30)
    let depthBefore = nav.screenStack.count
    let rep = nav.replaceTop(with: .loadout, initialFocus: 2)
    check(rep == .replaced(from: .shop, to: .loadout) &&
          nav.screenStack.count == depthBefore &&
          nav.route == [.mainMenu, .loadout] &&
          nav.activeFocusIndex == 2,
          "replaceTop swaps top screen while keeping stack depth constant (2)")
}

// 5. popToRoot clears all intermediate screens and modals, restoring root focus
do {
    let nav = MenuNavigationController(root: .mainMenu)
    nav.setFocusIndex(2)
    _ = nav.push(.shop)
    nav.step(dt: 0.30)
    _ = nav.push(.itemDetail)
    nav.step(dt: 0.30)
    _ = nav.presentModal(.confirmPurchase)

    let ev = nav.popToRoot()
    check(ev == .poppedToRoot(.mainMenu, restoredFocus: 2) &&
          nav.route == [.mainMenu] &&
          nav.modalStack.isEmpty &&
          nav.activeFocusIndex == 2,
          "popToRoot clears intermediates and modals and restores root focus index (2)")
}

// 6. Dismissible modal intercepts back action before underlying screen
do {
    let nav = MenuNavigationController(root: .mainMenu)
    _ = nav.push(.settings)
    nav.step(dt: 0.30)
    _ = nav.presentModal(.confirmQuit, dismissibleByBack: true)

    let b1 = nav.handleBackAction() // dismisses modal, keeps .settings
    let routeAfterModal = nav.route
    let b2 = nav.handleBackAction() // pops .settings back to .mainMenu

    check(b1 == .dismissedModal(.confirmQuit) &&
          routeAfterModal == [.mainMenu, .settings] &&
          b2 == .popped(from: .settings, to: .mainMenu, restoredFocus: 0) &&
          nav.route == [.mainMenu],
          "Dismissible modal intercepts back action before underlying screen")
}

// 7. Non-dismissible modal ignores back action and requires forced dismissal
do {
    let nav = MenuNavigationController(root: .mainMenu)
    _ = nav.push(.shop)
    nav.step(dt: 0.30)
    _ = nav.presentModal(.loadingOverlay, dismissibleByBack: false)

    let backRes = nav.handleBackAction()
    let normalDismiss = nav.dismissTopModal(force: false)
    let forcedDismiss = nav.dismissTopModal(force: true)

    check(backRes == .ignoredNonDismissibleModal(.loadingOverlay) &&
          normalDismiss == .ignoredNonDismissibleModal(.loadingOverlay) &&
          forcedDismiss == .dismissedModal(.loadingOverlay) &&
          nav.modalStack.isEmpty &&
          nav.route == [.mainMenu, .shop],
          "Non-dismissible modal blocks back action until dismissed with force: true")
}

// 8. Stacked modals unwind strictly LIFO on back actions
do {
    let nav = MenuNavigationController(root: .mainMenu)
    _ = nav.presentModal(.confirmPurchase, dismissibleByBack: true)
    _ = nav.presentModal(.networkError, dismissibleByBack: true)

    let d1 = nav.handleBackAction()
    let d2 = nav.handleBackAction()
    check(d1 == .dismissedModal(.networkError) &&
          d2 == .dismissedModal(.confirmPurchase) &&
          nav.modalStack.isEmpty,
          "Stacked modals unwind strictly in LIFO order")
}

// 9. Deep-link builder resets modals and stack cleanly to target path without duplicate root
do {
    let nav = MenuNavigationController(root: .mainMenu)
    _ = nav.push(.settings)
    nav.step(dt: 0.30)
    _ = nav.presentModal(.confirmQuit)

    let ev = nav.applyDeepLink(
        route: [.mainMenu, .shop, .itemDetail],
        leafParams: ["sku": "sword_04"],
        leafFocus: 5
    )
    check(ev == .deepLinked([.mainMenu, .shop, .itemDetail]) &&
          nav.route == [.mainMenu, .shop, .itemDetail] &&
          nav.modalStack.isEmpty &&
          nav.topScreen.params["sku"] == "sword_04" &&
          nav.activeFocusIndex == 5,
          "Deep-link clears stale screens/modals and builds exact target route with leaf params")
}

// 10. Stack depth cap prevents runaway memory growth
do {
    let nav = MenuNavigationController(
        root: .mainMenu,
        config: NavigationConfig(transitionLockDuration: 0.0, maxStackDepth: 4, maxModalDepth: 2)
    )
    let e1 = nav.push(.play)
    let e2 = nav.push(.loadout)
    let e3 = nav.push(.shop)
    let e4 = nav.push(.itemDetail) // exceeds maxStackDepth = 4

    let m1 = nav.presentModal(.confirmPurchase)
    let m2 = nav.presentModal(.networkError)
    let m3 = nav.presentModal(.confirmQuit) // exceeds maxModalDepth = 2

    check(e1 == .pushed(.play) && e2 == .pushed(.loadout) && e3 == .pushed(.shop) &&
          e4 == .ignoredDepthCap && nav.screenStack.count == 4 &&
          m1 == .presentedModal(.confirmPurchase) && m2 == .presentedModal(.networkError) &&
          m3 == .ignoredDepthCap && nav.modalStack.count == 2,
          "Stack depth cap (4 screens, 2 modals) rejects runaway pushes cleanly")
}

// 11. Focus updates target active modal without clobbering underlying screen focus
do {
    let nav = MenuNavigationController(root: .mainMenu)
    nav.setFocusIndex(7)
    _ = nav.presentModal(.confirmQuit, initialFocus: 0)
    nav.setFocusIndex(1)
    let modalFocus = nav.activeFocusIndex
    _ = nav.handleBackAction()
    let restoredFocus = nav.activeFocusIndex

    check(modalFocus == 1 && restoredFocus == 7,
          "Modal focus changes (1) do not clobber underlying screen focus (7)")
}

// 12. Determinism and throughput benchmark
do {
    func runScript() -> ([NavigationEvent], [ScreenID], Int) {
        let nav = MenuNavigationController(root: .mainMenu)
        var log: [NavigationEvent] = []
        nav.setFocusIndex(2)
        log.append(nav.push(.settings))
        log.append(nav.push(.audioSettings)) // locked
        nav.step(dt: 0.30)
        log.append(nav.push(.audioSettings))
        nav.step(dt: 0.30)
        log.append(nav.presentModal(.confirmQuit))
        log.append(nav.handleBackAction())
        log.append(nav.handleBackAction())
        nav.step(dt: 0.30)
        log.append(nav.replaceTop(with: .shop, initialFocus: 3))
        return (log, nav.route, nav.activeFocusIndex)
    }

    let r1 = runScript()
    let r2 = runScript()

    let benchNav = MenuNavigationController(
        root: .mainMenu,
        config: NavigationConfig(transitionLockDuration: 0.0, maxStackDepth: 8)
    )
    let iters = 200_000
    let t0 = Date().timeIntervalSinceReferenceDate
    var sink = 0
    for _ in 0..<iters {
        _ = benchNav.push(.settings)
        benchNav.setFocusIndex(2)
        _ = benchNav.handleBackAction()
        sink += benchNav.screenStack.count
    }
    let elapsed = max(1e-6, Date().timeIntervalSinceReferenceDate - t0)
    let cyclesPerSec = Double(iters) / elapsed
    print(String(format: "[BENCH] push+focus+back cycles: %.2fM cycles/s (%.3f ms for %d cycles, sink=%d)",
                 cyclesPerSec / 1e6, elapsed * 1000.0, iters, sink))

    check(r1.0 == r2.0 && r1.1 == r2.1 && r1.2 == r2.2 && cyclesPerSec > 100_000,
          "Deterministic navigation script produces identical event log and stack state")
}

print("Summary: \(passedChecks) passed, \(failedChecks) failed")
if failedChecks > 0 {
    exit(1)
}
print("all checks PASS")
