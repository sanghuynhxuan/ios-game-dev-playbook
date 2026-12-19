import Foundation

public struct Vec2: Equatable {
    public var x: Double
    public var y: Double

    public static let zero = Vec2(x: 0, y: 0)

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public var lengthSquared: Double { x * x + y * y }
    public var length: Double { sqrt(lengthSquared) }

    public func distance(to other: Vec2) -> Double {
        (self - other).length
    }

    public static func + (lhs: Vec2, rhs: Vec2) -> Vec2 {
        Vec2(x: lhs.x + rhs.x, y: lhs.y + rhs.y)
    }

    public static func - (lhs: Vec2, rhs: Vec2) -> Vec2 {
        Vec2(x: lhs.x - rhs.x, y: lhs.y - rhs.y)
    }

    public static func * (lhs: Vec2, rhs: Double) -> Vec2 {
        Vec2(x: lhs.x * rhs, y: lhs.y * rhs)
    }
}

public struct Rect2D: Equatable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = max(0, width)
        self.height = max(0, height)
    }

    public var minX: Double { x }
    public var maxX: Double { x + width }
    public var minY: Double { y }
    public var maxY: Double { y + height }

    public func contains(_ p: Vec2) -> Bool {
        p.x >= minX && p.x <= maxX && p.y >= minY && p.y <= maxY
    }

    public func clamped(_ p: Vec2) -> Vec2 {
        Vec2(
            x: min(max(p.x, minX), maxX),
            y: min(max(p.y, minY), maxY)
        )
    }
}

public enum JoystickMode: Equatable {
    case fixed(origin: Vec2)
    case floating(activationZone: Rect2D, restOrigin: Vec2, followOverflow: Bool)
}

public enum CardinalSnapMode: Equatable {
    case none
    case fourWay
    case eightWay
}

public struct JoystickConfig: Equatable {
    public var mode: JoystickMode
    public var outerRadius: Double
    public var deadZoneFraction: Double
    public var responseExponent: Double
    public var snapMode: CardinalSnapMode

    public init(
        mode: JoystickMode,
        outerRadius: Double = 64.0,
        deadZoneFraction: Double = 0.18,
        responseExponent: Double = 1.8,
        snapMode: CardinalSnapMode = .none
    ) {
        self.mode = mode
        self.outerRadius = max(1.0, outerRadius)
        self.deadZoneFraction = min(max(deadZoneFraction, 0.0), 0.95)
        self.responseExponent = max(0.1, responseExponent)
        self.snapMode = snapMode
    }
}

public struct JoystickState: Equatable {
    public var isActive: Bool
    public var activeTouchID: Int?
    public var origin: Vec2
    public var knobPosition: Vec2
    public var normalizedDistance: Double
    public var output: Vec2
}

public final class VirtualJoystick {
    public let config: JoystickConfig
    public private(set) var state: JoystickState

    public init(config: JoystickConfig) {
        self.config = config
        let initialOrigin: Vec2
        switch config.mode {
        case .fixed(let origin):
            initialOrigin = origin
        case .floating(_, let restOrigin, _):
            initialOrigin = restOrigin
        }
        self.state = JoystickState(
            isActive: false,
            activeTouchID: nil,
            origin: initialOrigin,
            knobPosition: initialOrigin,
            normalizedDistance: 0,
            output: .zero
        )
    }

    /// Rescales normalized radial distance [0, 1] using radial dead zone and power response curve.
    public static func evaluateCurve(
        normalizedRadius: Double,
        deadZone: Double,
        exponent: Double
    ) -> Double {
        let clamped = min(max(normalizedRadius, 0.0), 1.0)
        if clamped <= deadZone {
            return 0.0
        }
        let span = max(1e-9, 1.0 - deadZone)
        let rescaled = (clamped - deadZone) / span
        return pow(rescaled, exponent)
    }

    @discardableResult
    public func touchDown(id: Int, at point: Vec2) -> Bool {
        guard !state.isActive else { return false }

        switch config.mode {
        case .fixed(let fixedOrigin):
            let hitLimit = config.outerRadius * 1.5
            guard point.distance(to: fixedOrigin) <= hitLimit else { return false }
            state.isActive = true
            state.activeTouchID = id
            state.origin = fixedOrigin
            updateFromTouch(point)
            return true

        case .floating(let zone, _, _):
            guard zone.contains(point) else { return false }
            let snappedOrigin = zone.clamped(point)
            state.isActive = true
            state.activeTouchID = id
            state.origin = snappedOrigin
            state.knobPosition = snappedOrigin
            state.normalizedDistance = 0
            state.output = .zero
            return true
        }
    }

    public func touchMove(id: Int, to point: Vec2) {
        guard state.isActive, state.activeTouchID == id else { return }
        updateFromTouch(point)
    }

    public func touchUp(id: Int) {
        guard state.isActive, state.activeTouchID == id else { return }
        reset()
    }

    public func touchCancel(id: Int) {
        touchUp(id: id)
    }

    public func reset() {
        let restOrigin: Vec2
        switch config.mode {
        case .fixed(let origin):
            restOrigin = origin
        case .floating(_, let rest, _):
            restOrigin = rest
        }
        state = JoystickState(
            isActive: false,
            activeTouchID: nil,
            origin: restOrigin,
            knobPosition: restOrigin,
            normalizedDistance: 0,
            output: .zero
        )
    }

    private func updateFromTouch(_ point: Vec2) {
        var delta = point - state.origin
        var dist = delta.length

        if case .floating(let zone, _, let followOverflow) = config.mode,
           followOverflow,
           dist > config.outerRadius {
            let excess = dist - config.outerRadius
            let dir = delta * (1.0 / dist)
            let shiftedOrigin = zone.clamped(state.origin + dir * excess)
            state.origin = shiftedOrigin
            delta = point - state.origin
            dist = delta.length
        }

        let clampedDist = min(dist, config.outerRadius)
        let normR = clampedDist / config.outerRadius
        state.normalizedDistance = normR

        if dist > 1e-9 {
            let unitDir = delta * (1.0 / dist)
            state.knobPosition = state.origin + unitDir * clampedDist

            let magnitude = Self.evaluateCurve(
                normalizedRadius: normR,
                deadZone: config.deadZoneFraction,
                exponent: config.responseExponent
            )
            if magnitude <= 0 {
                state.output = .zero
            } else {
                let finalDir = snappedDirection(unitDir)
                state.output = finalDir * magnitude
            }
        } else {
            state.knobPosition = state.origin
            state.output = .zero
        }
    }

    private func snappedDirection(_ unit: Vec2) -> Vec2 {
        switch config.snapMode {
        case .none:
            return unit
        case .fourWay:
            let step = Double.pi / 2.0
            let angle = atan2(unit.y, unit.x)
            let snapped = (angle / step).rounded() * step
            return Vec2(x: cos(snapped), y: sin(snapped))
        case .eightWay:
            let step = Double.pi / 4.0
            let angle = atan2(unit.y, unit.x)
            let snapped = (angle / step).rounded() * step
            return Vec2(x: cos(snapped), y: sin(snapped))
        }
    }
}
