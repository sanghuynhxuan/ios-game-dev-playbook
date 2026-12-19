# Menu navigation state

## What it is

A deterministic UI screen-stack and modal-overlay controller (`MenuNavigation.swift`) that manages `ScreenID` and `ModalID` routing with `push`, `pop`, `replaceTop`, `popToRoot`, per-screen focus index memory, a `dt`-driven transition lock against double-tap duplicate pushes, unified back-action routing (modals first, then screens, then root-exit callback), deep-link route rebuilding, and hard stack-depth caps.

## When to use / when not

Use it for game menus, pause overlays, inventory/shop flows, and controller-friendly UI where pressing Back or B must reliably dismiss dialogs before popping screens, and where returning to a parent menu should restore the exact previously highlighted button. Do not use it to manage in-world gameplay states (like combat or cutscenes; use a dedicated gameplay state machine instead) or standard document-style iOS apps where `NavigationStack` already owns view lifecycle.

## How it works

1. **Two-tier stack model:** The controller owns a non-empty `screenStack: [ScreenEntry]` (always anchored by `root` at index `0`) and a separate `modalStack: [ModalEntry]` layered above it. Separating screens from modals prevents a transient confirmation dialog or network spinner from corrupting the underlying navigation history.
2. **Per-layer focus memory:** Each `ScreenEntry` and `ModalEntry` stores `savedFocusIndex`. Calling `setFocusIndex(_:)` updates the active top modal when one is presented, or the top screen otherwise, so navigating inside a modal never clobbers the underlying menu's cursor. Popping a screen immediately returns the previous screen's saved focus index (verified restoring index `4` on `.settings` and `3` on `.mainMenu`).
3. **Transition lock timer:** Every screen mutation (`push`, `pop`, `replaceTop`, `popToRoot`) sets `transitionLockRemaining = config.transitionLockDuration` (`0.25 s` default) and counts down strictly inside `step(dt:)`. Any duplicate screen transition arriving while locked returns `.ignoredTransitionLock`, blocking double-tap duplicate pushes without dropping modal feedback.
4. **Unified back-action routing:** `handleBackAction()` checks three tiers in order:
   - If `modalStack` is non-empty and the top modal has `dismissibleByBack == true`, pop the top modal LIFO and emit `.dismissedModal`. If `dismissibleByBack == false` (such as `.loadingOverlay`), emit `.ignoredNonDismissibleModal` and require explicit `dismissTopModal(force: true)`.
   - Otherwise, if `screenStack.count > 1`, pop the top screen and restore focus.
   - Otherwise (at root), invoke `onRootExitRequested` and emit `.rootExitRequested`.
5. **Deep-link normalization and depth caps:** `applyDeepLink(route:leafParams:leafFocus:)` clears stale modals and transition locks, deduplicates a leading root screen if passed, clamps to `maxStackDepth` (`8` default), and attaches query parameters and focus to the leaf screen. Both screen and modal stacks enforce hard depth caps (`maxStackDepth`, `maxModalDepth`) returning `.ignoredDepthCap` to prevent runaway cycles.

Tuning table and measured numbers (benchmark on Apple Silicon laptop class):

| Parameter / Metric | Value | Status | Notes |
|---|---|---|---|
| `transitionLockDuration` | `0.25 s` | GUESS | Matches typical 200 to 300 ms menu slide/fade |
| `maxStackDepth` | `8` screens | GUESS | Prevents circular shop -> detail -> shop loops |
| `maxModalDepth` | `4` modals | GUESS | Allows stacked confirmation + error alerts |
| Double-tap rejection window | `0.25 s` (rejects at `0.0 s` and `0.10 s`, accepts at `0.30 s`) | MEASURED | Verified via explicit `step(dt:)` progression |
| Depth cap enforcement (`maxStackDepth = 4`, `maxModalDepth = 2`) | `4` screens / `2` modals max | MEASURED | Excess push returns `.ignoredDepthCap` |
| `push + setFocus + handleBackAction` throughput | `13.18M cycles/s` (`15.17 ms` / 200k) | MEASURED | Apple Silicon laptop class, `-O` build |

## Code walk-through

Unified back routing and deep-link stack rebuilding in `MenuNavigation.swift`:

```swift
@discardableResult
public func handleBackAction() -> NavigationEvent {
    if let top = modalStack.last {
        if top.dismissibleByBack {
            modalStack.removeLast()
            return .dismissedModal(top.id)
        } else {
            return .ignoredNonDismissibleModal(top.id)
        }
    }
    if screenStack.count > 1 {
        return pop()
    }
    onRootExitRequested?()
    return .rootExitRequested
}

@discardableResult
public func applyDeepLink(
    route targetRoute: [ScreenID],
    leafParams: [String: String] = [:],
    leafFocus: Int = 0
) -> NavigationEvent {
    let rootEntry = screenStack[0]
    modalStack.removeAll()
    transitionLockRemaining = 0.0

    var normalized = targetRoute
    if normalized.first == rootEntry.id {
        normalized.removeFirst()
    }

    var nextStack: [ScreenEntry] = [rootEntry]
    let capped = normalized.prefix(max(0, config.maxStackDepth - 1))
    for (idx, screenID) in capped.enumerated() {
        let isLeaf = (idx == capped.count - 1)
        nextStack.append(ScreenEntry(
            id: screenID,
            savedFocusIndex: isLeaf ? leafFocus : 0,
            params: isLeaf ? leafParams : [:]
        ))
    }
    screenStack = nextStack
    return .deepLinked(route)
}
```

- Returning a typed `NavigationEvent` from every command makes analytics, transition animations, and unit tests purely data-driven without inspecting private controller internals.
- `applyDeepLink` preserves `screenStack[0]` (including its saved focus index) so pressing Back from a push-notification destination walks cleanly back to the main menu.
- Because `ScreenID` and `ModalID` conform to `ExpressibleByStringLiteral`, games can add domain-specific screens without modifying the core controller.

## Pitfalls

1. **Pushing modals onto the screen stack.** Mixing alert dialogs into `screenStack` breaks `replaceTop`, pollutes deep-link back stacks, and causes background screens to unmount while a confirmation box is visible. Keep `modalStack` separate.
2. **Omitting a transition lock.** On touchscreens, impatient players double-tap "Settings" or "Shop" during a 250 ms fade, pushing two identical screens so pressing Back appears to do nothing once. Always debounce screen transitions with a deterministic lock timer.
3. **Allowing the root screen to pop.** Popping down to an empty stack crashes renderers expecting a top screen or leaves the player staring at a blank canvas. Guard `screenStack.count > 1` and route root Back presses to an explicit exit confirmation hook.
4. **Resetting focus index to 0 on every pop.** Controller and keyboard players lose their place in long shop or settings lists if popping a sub-screen forgets which item opened it. Save focus per `ScreenEntry`.
5. **Unbounded push loops in cross-linked menus.** Screens that link to each other (e.g., Shop -> Bundle -> Item -> Related Bundle) can grow the stack indefinitely and trap Back navigation. Use `replaceTop` for peer hops and enforce `maxStackDepth`.

## How we test it

Compile and run the 12 deterministic checks in `main.swift`:

```bash
swiftc -O -swift-version 5 MenuNavigation.swift main.swift -o /tmp/t_nav && /tmp/t_nav && rm -f /tmp/t_nav
```

The checks verify root-pop protection and root-exit callback invocation, per-screen focus restoration across nested pushes and pops, transition-lock debouncing of double-tap pushes, `replaceTop` constant depth, `popToRoot` cleanup and root focus restoration, dismissible modal back interception, non-dismissible modal back blocking and forced dismissal, LIFO multi-modal unwinding, deep-link route rebuilding with leaf params, screen and modal depth-cap enforcement, isolated modal focus memory, and bit-identical deterministic replay.

## Try this

1. Add a `popUntil(_ screen: ScreenID)` helper that unwinds back to an existing screen in the stack (or falls back to `push` if absent) to prevent duplicate screen loops cleanly.
2. Set `transitionLockDuration` to `0.0` and fire two back-to-back `push(.shop)` calls in a simulated double-tap; observe how `route` grows to `[.mainMenu, .shop, .shop]`, then restore `0.25 s`.
3. Add a `canLeaveScreen: ((ScreenID) -> Bool)?` guard hook that blocks `pop()` and presents an unsaved-changes confirmation modal whenever a settings form is dirty.
