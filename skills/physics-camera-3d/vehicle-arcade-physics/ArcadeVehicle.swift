import Foundation
import simd

/// Tuning parameters for an arcade kart / car on an XZ ground plane.
public struct VehicleConfig {
    public var baseTopSpeed: Float
    public var boostTopSpeed: Float
    public var maxReverseSpeed: Float
    public var accelForce: Float
    public var brakeDecel: Float
    public var coastDrag: Float
    public var maxSteerRate: Float
    public var highSpeedSteerFactor: Float
    public var gripLateralDamping: Float
    public var driftLateralDamping: Float
    public var driftYawBias: Float
    public var driftEntryMinSpeed: Float
    public var tractionAssistStrength: Float
    public var slipThresholdRad: Float
    public var boostChargeRate: Float
    public var boostMinCharge: Float
    public var boostDuration: Float
    public var boostImpulseAccel: Float

    public init(
        baseTopSpeed: Float = 28.0,
        boostTopSpeed: Float = 36.0,
        maxReverseSpeed: Float = 8.0,
        accelForce: Float = 18.0,
        brakeDecel: Float = 26.0,
        coastDrag: Float = 2.2,
        maxSteerRate: Float = 2.7,
        highSpeedSteerFactor: Float = 0.42,
        gripLateralDamping: Float = 11.5,
        driftLateralDamping: Float = 2.65,
        driftYawBias: Float = 0.38,
        driftEntryMinSpeed: Float = 10.0,
        tractionAssistStrength: Float = 5.5,
        slipThresholdRad: Float = 0.18,
        boostChargeRate: Float = 0.65,
        boostMinCharge: Float = 0.30,
        boostDuration: Float = 1.45,
        boostImpulseAccel: Float = 24.0
    ) {
        self.baseTopSpeed = baseTopSpeed
        self.boostTopSpeed = boostTopSpeed
        self.maxReverseSpeed = maxReverseSpeed
        self.accelForce = accelForce
        self.brakeDecel = brakeDecel
        self.coastDrag = coastDrag
        self.maxSteerRate = maxSteerRate
        self.highSpeedSteerFactor = highSpeedSteerFactor
        self.gripLateralDamping = gripLateralDamping
        self.driftLateralDamping = driftLateralDamping
        self.driftYawBias = driftYawBias
        self.driftEntryMinSpeed = driftEntryMinSpeed
        self.tractionAssistStrength = tractionAssistStrength
        self.slipThresholdRad = slipThresholdRad
        self.boostChargeRate = boostChargeRate
        self.boostMinCharge = boostMinCharge
        self.boostDuration = boostDuration
        self.boostImpulseAccel = boostImpulseAccel
    }
}

/// Per-frame driver controls.
public struct VehicleInput {
    public var throttle: Float   // 0..1 forward throttle
    public var brake: Float      // 0..1 brake (also reverse when stopped if allowReverse is true)
    public var steer: Float      // -1 (left) .. +1 (right)
    public var driftHeld: Bool
    public var allowReverse: Bool

    public init(
        throttle: Float = 0,
        brake: Float = 0,
        steer: Float = 0,
        driftHeld: Bool = false,
        allowReverse: Bool = false
    ) {
        self.throttle = min(max(throttle, 0), 1)
        self.brake = min(max(brake, 0), 1)
        self.steer = min(max(steer, -1), 1)
        self.driftHeld = driftHeld
        self.allowReverse = allowReverse
    }
}

/// Complete kinematic and drift state on the XZ plane (heading 0 = +X, +yaw turns toward +Z).
public struct VehicleState {
    public var position: SIMD2<Float>
    public var velocity: SIMD2<Float>
    public var heading: Float
    public var yawRate: Float
    public var isDrifting: Bool
    public var driftDirection: Float
    public var driftMeter: Float
    public var boostTimer: Float
    public var slipAngleRad: Float
    public var forwardSpeed: Float
    public var lateralSpeed: Float

    public init(
        position: SIMD2<Float> = .zero,
        velocity: SIMD2<Float> = .zero,
        heading: Float = 0
    ) {
        self.position = position
        self.velocity = velocity
        self.heading = heading
        self.yawRate = 0
        self.isDrifting = false
        self.driftDirection = 0
        self.driftMeter = 0
        self.boostTimer = 0
        self.slipAngleRad = 0
        self.forwardSpeed = 0
        self.lateralSpeed = 0
    }

    public var speed: Float {
        simd_length(velocity)
    }

    public var forwardVector: SIMD2<Float> {
        SIMD2<Float>(cos(heading), sin(heading))
    }

    public var rightVector: SIMD2<Float> {
        SIMD2<Float>(-sin(heading), cos(heading))
    }
}

/// Frame-rate independent arcade vehicle physics integrator.
public enum ArcadeVehicleSim {
    public static func step(
        state prev: VehicleState,
        input: VehicleInput,
        config: VehicleConfig,
        dt: Float
    ) -> VehicleState {
        guard dt > 1e-6 else { return prev }
        var s = prev

        let fwd = s.forwardVector
        let right = s.rightVector
        var vFwd = simd_dot(s.velocity, fwd)
        let vLat = simd_dot(s.velocity, right)
        let speed = simd_length(s.velocity)

        // 1. Boost timer update and current top-speed cap
        if s.boostTimer > 0 {
            s.boostTimer = max(0, s.boostTimer - dt)
        }
        let activeTopSpeed = s.boostTimer > 0 ? config.boostTopSpeed : config.baseTopSpeed

        // 2. Longitudinal acceleration, braking (no accidental instant reverse), and coasting drag
        if input.brake > 0.01 {
            if vFwd > 0.05 {
                let decel = config.brakeDecel * input.brake * dt
                vFwd = max(0, vFwd - decel)
            } else if input.allowReverse {
                let revAccel = config.accelForce * 0.55 * input.brake
                vFwd = max(-config.maxReverseSpeed, vFwd - revAccel * dt)
            } else {
                vFwd = 0
            }
        } else if input.throttle > 0.01 {
            // Smooth torque falloff as speed approaches activeTopSpeed
            let speedRatio = max(0, vFwd) / max(activeTopSpeed, 1e-4)
            let torqueCurve = max(0.0, 1.0 - pow(min(speedRatio, 1.0), 1.6))
            let driveAccel = config.accelForce * input.throttle * torqueCurve
            let boostAccel = s.boostTimer > 0 ? config.boostImpulseAccel : 0.0
            vFwd += (driveAccel + boostAccel) * dt
            if s.boostTimer <= 0 && vFwd > config.baseTopSpeed {
                // Smoothly bleed excess post-boost speed back toward baseTopSpeed
                let excess = vFwd - config.baseTopSpeed
                vFwd = config.baseTopSpeed + excess * exp(-1.8 * dt)
            } else {
                vFwd = min(vFwd, activeTopSpeed)
            }
        } else {
            // Coasting drag
            let dragDelta = config.coastDrag * dt
            if abs(vFwd) <= dragDelta {
                vFwd = 0
            } else {
                vFwd -= (vFwd > 0 ? dragDelta : -dragDelta)
            }
        }

        // 3. Drift state machine (hysteresis: enter >= driftEntryMinSpeed, exit < 60% entry speed)
        let wasDrifting = s.isDrifting
        let exitMinSpeed = config.driftEntryMinSpeed * 0.6
        if input.driftHeld && (s.isDrifting ? (speed >= exitMinSpeed) : (vFwd >= config.driftEntryMinSpeed)) {
            if !s.isDrifting {
                if abs(input.steer) > 0.15 {
                    s.isDrifting = true
                    s.driftDirection = input.steer > 0 ? 1.0 : -1.0
                }
            }
        } else {
            s.isDrifting = false
        }

        if wasDrifting && !s.isDrifting {
            if s.driftMeter >= config.boostMinCharge {
                s.boostTimer = config.boostDuration * min(1.0, s.driftMeter)
                vFwd = min(config.boostTopSpeed, vFwd + 4.0 * s.driftMeter)
            }
            s.driftMeter = 0
            s.driftDirection = 0
        }

        // 4. Speed-sensitive steering (wider turn radius at high speed, zero spin at standstill)
        let speedFrac = min(1.0, abs(vFwd) / max(config.baseTopSpeed, 1e-4))
        let lowSpeedFade = min(1.0, abs(vFwd) / 2.5)
        let steerScale = 1.0 + (config.highSpeedSteerFactor - 1.0) * speedFrac
        let reverseSign: Float = vFwd >= -0.05 ? 1.0 : -1.0

        var targetYawRate = input.steer * config.maxSteerRate * steerScale * lowSpeedFade * reverseSign
        if s.isDrifting {
            // Bias nose into the corner while still allowing counter-steer modulation
            let driftSteerMod = 0.65 * input.steer + 0.55 * s.driftDirection
            targetYawRate = driftSteerMod * config.maxSteerRate * (steerScale * 1.15) * lowSpeedFade
                + s.driftDirection * config.driftYawBias * lowSpeedFade
        }

        // 5. Traction assist stabilizes involuntary oversteer when not drifting
        let preSlip = speed > 1.0 ? atan2(vLat, max(abs(vFwd), 0.1)) : 0.0
        if !s.isDrifting && config.tractionAssistStrength > 0 && abs(preSlip) > 0.05 {
            // Counter-steer damping gently aligns nose toward velocity vector
            let assistYaw = preSlip * config.tractionAssistStrength * lowSpeedFade
            targetYawRate += assistYaw
        }

        // Smooth angular response (exponential approach for frame-rate stability)
        let yawBlend = 1.0 - exp(-14.0 * dt)
        s.yawRate += (targetYawRate - s.yawRate) * yawBlend
        let dHeading = s.yawRate * dt
        s.heading += dHeading

        // 6. Rotate world velocity into the new heading frame so turning naturally creates slip
        let cosD = cos(dHeading)
        let sinD = sin(dHeading)
        let newVFwd = vFwd * cosD + vLat * sinD
        var newVLat = -vFwd * sinD + vLat * cosD

        // Extra lateral grip reduction in drift mode + exponential lateral damping
        var latDamp = s.isDrifting ? config.driftLateralDamping : config.gripLateralDamping
        if !s.isDrifting && config.tractionAssistStrength > 0 {
            latDamp += config.tractionAssistStrength * 0.65
        }
        newVLat *= exp(-latDamp * dt)

        // Slight longitudinal speed scrubbing during drift (arcade kart keeps drive speed healthy)
        var finalVFwd = newVFwd
        if s.isDrifting {
            // Preserve partial cornering momentum from lateral slide into forward drive
            finalVFwd = max(finalVFwd, speed * 0.72) * exp(-0.08 * dt)
        }

        let newFwd = s.forwardVector
        let newRight = s.rightVector
        s.velocity = newFwd * finalVFwd + newRight * newVLat
        s.position += s.velocity * dt

        s.forwardSpeed = finalVFwd
        s.lateralSpeed = newVLat
        let finalSpeed = simd_length(s.velocity)
        s.slipAngleRad = finalSpeed > 1.0 ? atan2(newVLat, max(abs(finalVFwd), 0.1)) : 0.0

        // 7. Drift boost meter charges only while drifting above the slip-angle threshold
        if s.isDrifting && abs(s.slipAngleRad) >= config.slipThresholdRad {
            let excessSlip = min(1.0, (abs(s.slipAngleRad) - config.slipThresholdRad) / 0.35 + 0.35)
            s.driftMeter = min(1.0, s.driftMeter + config.boostChargeRate * excessSlip * dt)
        } else if !s.isDrifting {
            s.driftMeter = 0
        }

        return s
    }
}
