import Foundation

public enum SwipeDirection: String, Equatable {
    case right
    case upRight
    case up
    case upLeft
    case left
    case downLeft
    case down
    case downRight
}

public enum SwipeGranularity: Equatable {
    case fourWay
    case eightWay
}

public enum GestureEvent: Equatable {
    case tap(at: Vec2)
    case doubleTap(at: Vec2)
    case longPress(at: Vec2)
    case swipe(direction: SwipeDirection, velocity: Double, start: Vec2, end: Vec2)
}

public struct GestureConfig: Equatable {
    public var movementSlop: Double
    public var tapMaxDuration: Double
    public var doubleTapWindow: Double
    public var doubleTapMaxDistance: Double
    public var longPressDuration: Double
    public var minSwipeDistance: Double
    public var minSwipeVelocity: Double
    public var swipeGranularity: SwipeGranularity

    public init(
        movementSlop: Double = 14.0,
        tapMaxDuration: Double = 0.25,
        doubleTapWindow: Double = 0.30,
        doubleTapMaxDistance: Double = 36.0,
        longPressDuration: Double = 0.45,
        minSwipeDistance: Double = 32.0,
        minSwipeVelocity: Double = 220.0,
        swipeGranularity: SwipeGranularity = .eightWay
    ) {
        self.movementSlop = max(1.0, movementSlop)
        self.tapMaxDuration = max(0.05, tapMaxDuration)
        self.doubleTapWindow = max(0.05, doubleTapWindow)
        self.doubleTapMaxDistance = max(1.0, doubleTapMaxDistance)
        self.longPressDuration = max(0.1, longPressDuration)
        self.minSwipeDistance = max(movementSlop, minSwipeDistance)
        self.minSwipeVelocity = max(10.0, minSwipeVelocity)
        self.swipeGranularity = swipeGranularity
    }
}

public final class TouchGestureRecogniser {
    public let config: GestureConfig

    private var clock: Double = 0.0
    private var activeTouchID: Int?
    private var startPoint: Vec2 = .zero
    private var currentPoint: Vec2 = .zero
    private var touchStartTime: Double = 0.0
    private var movedBeyondSlop: Bool = false
    private var longPressFired: Bool = false

    private var lastTapTime: Double?
    private var lastTapPoint: Vec2 = .zero

    public init(config: GestureConfig = GestureConfig()) {
        self.config = config
    }

    public func touchDown(id: Int, at point: Vec2) {
        guard activeTouchID == nil else { return }
        activeTouchID = id
        startPoint = point
        currentPoint = point
        touchStartTime = clock
        movedBeyondSlop = false
        longPressFired = false
    }

    public func touchMove(id: Int, to point: Vec2) {
        guard activeTouchID == id else { return }
        currentPoint = point
        if !movedBeyondSlop && startPoint.distance(to: point) > config.movementSlop {
            movedBeyondSlop = true
        }
    }

    @discardableResult
    public func step(dt: Double) -> [GestureEvent] {
        guard dt >= 0 else { return [] }
        clock += dt

        var events: [GestureEvent] = []
        if activeTouchID != nil && !movedBeyondSlop && !longPressFired {
            let held = clock - touchStartTime
            if held >= config.longPressDuration {
                longPressFired = true
                lastTapTime = nil
                events.append(.longPress(at: currentPoint))
            }
        }
        return events
    }

    @discardableResult
    public func touchUp(id: Int, at point: Vec2? = nil) -> [GestureEvent] {
        guard activeTouchID == id else { return [] }
        if let p = point {
            currentPoint = p
            if startPoint.distance(to: p) > config.movementSlop {
                movedBeyondSlop = true
            }
        }

        let duration = max(1e-6, clock - touchStartTime)
        let delta = currentPoint - startPoint
        let distance = delta.length

        defer {
            activeTouchID = nil
            movedBeyondSlop = false
            longPressFired = false
        }

        if longPressFired {
            return []
        }

        if !movedBeyondSlop && duration <= config.tapMaxDuration {
            if let prevTime = lastTapTime,
               (clock - prevTime) <= config.doubleTapWindow,
               lastTapPoint.distance(to: currentPoint) <= config.doubleTapMaxDistance {
                lastTapTime = nil
                return [.doubleTap(at: currentPoint)]
            } else {
                lastTapTime = clock
                lastTapPoint = currentPoint
                return [.tap(at: currentPoint)]
            }
        }

        if movedBeyondSlop && distance >= config.minSwipeDistance {
            let velocity = distance / duration
            if velocity >= config.minSwipeVelocity {
                lastTapTime = nil
                let dir = classifySwipe(delta: delta, granularity: config.swipeGranularity)
                return [.swipe(direction: dir, velocity: velocity, start: startPoint, end: currentPoint)]
            }
        }

        return []
    }

    public func touchCancel(id: Int) {
        guard activeTouchID == id else { return }
        activeTouchID = nil
        movedBeyondSlop = false
        longPressFired = false
    }

    private func classifySwipe(delta: Vec2, granularity: SwipeGranularity) -> SwipeDirection {
        // Screen-space y-up convention: +y is up, -y is down.
        var angle = atan2(delta.y, delta.x)
        if angle < 0 { angle += 2.0 * Double.pi }

        switch granularity {
        case .fourWay:
            let sector = Int(((angle + Double.pi / 4.0) / (Double.pi / 2.0)).rounded(.down)) % 4
            switch sector {
            case 0: return .right
            case 1: return .up
            case 2: return .left
            default: return .down
            }
        case .eightWay:
            let sector = Int(((angle + Double.pi / 8.0) / (Double.pi / 4.0)).rounded(.down)) % 8
            switch sector {
            case 0: return .right
            case 1: return .upRight
            case 2: return .up
            case 3: return .upLeft
            case 4: return .left
            case 5: return .downLeft
            case 6: return .down
            default: return .downRight
            }
        }
    }
}
