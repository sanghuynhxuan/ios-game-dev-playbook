import Foundation

public struct ScreenID: Hashable, RawRepresentable, ExpressibleByStringLiteral, CustomStringConvertible {
    public let rawValue: String
    public var description: String { rawValue }

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public init(stringLiteral value: String) {
        self.rawValue = value
    }

    public static let mainMenu: ScreenID = "main_menu"
    public static let play: ScreenID = "play"
    public static let loadout: ScreenID = "loadout"
    public static let shop: ScreenID = "shop"
    public static let itemDetail: ScreenID = "item_detail"
    public static let settings: ScreenID = "settings"
    public static let audioSettings: ScreenID = "audio_settings"
}

public struct ModalID: Hashable, RawRepresentable, ExpressibleByStringLiteral, CustomStringConvertible {
    public let rawValue: String
    public var description: String { rawValue }

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public init(stringLiteral value: String) {
        self.rawValue = value
    }

    public static let confirmQuit: ModalID = "confirm_quit"
    public static let confirmPurchase: ModalID = "confirm_purchase"
    public static let loadingOverlay: ModalID = "loading_overlay"
    public static let networkError: ModalID = "network_error"
}

public struct ScreenEntry: Equatable {
    public var id: ScreenID
    public var savedFocusIndex: Int
    public var params: [String: String]

    public init(id: ScreenID, savedFocusIndex: Int = 0, params: [String: String] = [:]) {
        self.id = id
        self.savedFocusIndex = max(0, savedFocusIndex)
        self.params = params
    }
}

public struct ModalEntry: Equatable {
    public var id: ModalID
    public var dismissibleByBack: Bool
    public var savedFocusIndex: Int

    public init(id: ModalID, dismissibleByBack: Bool = true, savedFocusIndex: Int = 0) {
        self.id = id
        self.dismissibleByBack = dismissibleByBack
        self.savedFocusIndex = max(0, savedFocusIndex)
    }
}

public enum NavigationEvent: Equatable {
    case pushed(ScreenID)
    case popped(from: ScreenID, to: ScreenID, restoredFocus: Int)
    case replaced(from: ScreenID, to: ScreenID)
    case poppedToRoot(ScreenID, restoredFocus: Int)
    case presentedModal(ModalID)
    case dismissedModal(ModalID)
    case deepLinked([ScreenID])
    case rootExitRequested
    case ignoredTransitionLock
    case ignoredDepthCap
    case ignoredNonDismissibleModal(ModalID)
    case ignoredCannotPopRoot
}

public struct NavigationConfig: Equatable {
    /// Duration (seconds) during which rapid duplicate transitions are ignored.
    public var transitionLockDuration: Double
    /// Maximum screen stack depth (including root).
    public var maxStackDepth: Int
    /// Maximum stacked modal overlays.
    public var maxModalDepth: Int

    public init(
        transitionLockDuration: Double = 0.25,
        maxStackDepth: Int = 8,
        maxModalDepth: Int = 4
    ) {
        self.transitionLockDuration = max(0.0, transitionLockDuration)
        self.maxStackDepth = max(1, maxStackDepth)
        self.maxModalDepth = max(1, maxModalDepth)
    }
}

public final class MenuNavigationController {
    public let config: NavigationConfig
    public private(set) var screenStack: [ScreenEntry]
    public private(set) var modalStack: [ModalEntry] = []
    public private(set) var transitionLockRemaining: Double = 0.0
    public var onRootExitRequested: (() -> Void)?

    public init(
        root: ScreenID = .mainMenu,
        initialFocus: Int = 0,
        config: NavigationConfig = NavigationConfig()
    ) {
        self.config = config
        self.screenStack = [ScreenEntry(id: root, savedFocusIndex: initialFocus)]
    }

    public var isTransitionLocked: Bool {
        transitionLockRemaining > 1e-9
    }

    public var topScreen: ScreenEntry {
        screenStack[screenStack.count - 1]
    }

    public var topModal: ModalEntry? {
        modalStack.last
    }

    public var activeFocusIndex: Int {
        if let modal = modalStack.last {
            return modal.savedFocusIndex
        }
        return topScreen.savedFocusIndex
    }

    public var route: [ScreenID] {
        screenStack.map { $0.id }
    }

    public func step(dt: Double) {
        guard dt > 0 else { return }
        transitionLockRemaining = max(0.0, transitionLockRemaining - dt)
    }

    /// Saves the current button/cell focus index on the active layer (modal if presented, else top screen).
    public func setFocusIndex(_ index: Int) {
        let clamped = max(0, index)
        if !modalStack.isEmpty {
            modalStack[modalStack.count - 1].savedFocusIndex = clamped
        } else {
            screenStack[screenStack.count - 1].savedFocusIndex = clamped
        }
    }

    @discardableResult
    public func push(
        _ screen: ScreenID,
        params: [String: String] = [:],
        initialFocus: Int = 0
    ) -> NavigationEvent {
        if isTransitionLocked {
            return .ignoredTransitionLock
        }
        if screenStack.count >= config.maxStackDepth {
            return .ignoredDepthCap
        }
        screenStack.append(ScreenEntry(id: screen, savedFocusIndex: initialFocus, params: params))
        transitionLockRemaining = config.transitionLockDuration
        return .pushed(screen)
    }

    @discardableResult
    public func pop() -> NavigationEvent {
        if isTransitionLocked {
            return .ignoredTransitionLock
        }
        guard screenStack.count > 1 else {
            return .ignoredCannotPopRoot
        }
        let removed = screenStack.removeLast()
        transitionLockRemaining = config.transitionLockDuration
        let revealed = topScreen
        return .popped(from: removed.id, to: revealed.id, restoredFocus: revealed.savedFocusIndex)
    }

    @discardableResult
    public func replaceTop(
        with screen: ScreenID,
        params: [String: String] = [:],
        initialFocus: Int = 0
    ) -> NavigationEvent {
        if isTransitionLocked {
            return .ignoredTransitionLock
        }
        let previous = screenStack[screenStack.count - 1].id
        screenStack[screenStack.count - 1] = ScreenEntry(id: screen, savedFocusIndex: initialFocus, params: params)
        transitionLockRemaining = config.transitionLockDuration
        return .replaced(from: previous, to: screen)
    }

    @discardableResult
    public func popToRoot() -> NavigationEvent {
        if isTransitionLocked {
            return .ignoredTransitionLock
        }
        modalStack.removeAll()
        if screenStack.count > 1 {
            screenStack.removeSubrange(1..<screenStack.count)
            transitionLockRemaining = config.transitionLockDuration
        }
        let root = screenStack[0]
        return .poppedToRoot(root.id, restoredFocus: root.savedFocusIndex)
    }

    @discardableResult
    public func presentModal(
        _ modal: ModalID,
        dismissibleByBack: Bool = true,
        initialFocus: Int = 0
    ) -> NavigationEvent {
        if modalStack.count >= config.maxModalDepth {
            return .ignoredDepthCap
        }
        modalStack.append(ModalEntry(id: modal, dismissibleByBack: dismissibleByBack, savedFocusIndex: initialFocus))
        return .presentedModal(modal)
    }

    @discardableResult
    public func dismissTopModal(force: Bool = false) -> NavigationEvent? {
        guard let top = modalStack.last else { return nil }
        if !top.dismissibleByBack && !force {
            return .ignoredNonDismissibleModal(top.id)
        }
        modalStack.removeLast()
        return .dismissedModal(top.id)
    }

    /// Unified back-button / Escape / B-button router:
    /// 1. Dismiss topmost modal if dismissible (block if non-dismissible).
    /// 2. Else pop topmost screen if above root.
    /// 3. Else invoke root-exit callback.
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

    /// Resets modals and rebuilds the screen stack cleanly to a target deep-link route.
    /// Always preserves the root screen at index 0 and respects maxStackDepth.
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
        let maxAdditional = max(0, config.maxStackDepth - 1)
        let capped = normalized.prefix(maxAdditional)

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
}
