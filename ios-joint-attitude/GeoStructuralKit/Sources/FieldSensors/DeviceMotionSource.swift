#if canImport(CoreMotion) && (os(iOS) || os(visionOS))
import Foundation
import CoreMotion
import OrientationCore

/// Device motion from CoreMotion.
///
/// Holds no sensor state itself — a `CMMotionManager` is created per stream and stopped
/// when the stream ends — so the source is a value that can be handed around freely and
/// the sensor's lifetime is exactly the stream's.
public struct DeviceMotionSource: MotionSource {

    public let reference: AttitudeReference

    public init(reference: AttitudeReference = .trueNorth) {
        self.reference = reference
    }

    public func frames(hertz: Double) -> AsyncStream<MotionFrame> {
        let interval = SensorMapping.updateInterval(hertz: hertz)
        let referenceFrame = Self.coreMotionFrame(for: reference)

        return AsyncStream { continuation in
            let box = MotionManagerBox()

            // CoreMotion delivers on this queue, one frame at a time, so the handler needs
            // no locking of its own.
            let queue = OperationQueue()
            queue.name = "FieldSensors.DeviceMotion"
            queue.maxConcurrentOperationCount = 1
            queue.qualityOfService = .userInitiated

            box.manager.deviceMotionUpdateInterval = interval

            // Lets the system put up its own calibration prompt when the magnetometer
            // needs the figure-of-eight. Without this the app would have to detect poor
            // calibration and explain it, and the geologist would see nothing at the
            // moment it mattered.
            box.manager.showsDeviceMovementDisplay = true

            box.manager.startDeviceMotionUpdates(using: referenceFrame, to: queue) { motion, _ in
                guard let motion else { return }
                continuation.yield(Self.motionFrame(from: motion))
            }

            continuation.onTermination = { _ in box.stop() }
        }
    }

    /// Whether this device can produce the attitude at all. `false` in the simulator.
    public static var isDeviceMotionAvailable: Bool {
        CMMotionManager().isDeviceMotionAvailable
    }

    public static var isMagnetometerAvailable: Bool {
        CMMotionManager().isMagnetometerAvailable
    }

    /// Current availability, ready to be combined with the location authorization.
    public static func availability(
        locationAuthorization: LocationAuthorization
    ) -> SensorAvailability {
        SensorAvailability(
            deviceMotionAvailable: isDeviceMotionAvailable,
            magnetometerAvailable: isMagnetometerAvailable,
            locationAuthorization: locationAuthorization
        )
    }

    // MARK: - Translation

    private static func coreMotionFrame(
        for reference: AttitudeReference
    ) -> CMAttitudeReferenceFrame {
        switch reference {
        case .trueNorth: .xTrueNorthZVertical
        case .magneticNorth: .xMagneticNorthZVertical
        }
    }

    /// Reads the fields off a `CMDeviceMotion` and hands them to ``SensorMapping``.
    ///
    /// Every decision is over there; this is field access, which is the most that can be
    /// done in a file no test can reach.
    private static func motionFrame(from motion: CMDeviceMotion) -> MotionFrame {
        let quaternion = motion.attitude.quaternion
        let attitude = SensorQuaternion(
            x: quaternion.x,
            y: quaternion.y,
            z: quaternion.z,
            w: quaternion.w
        )
        let sample = SensorMapping.motionSample(
            timestamp: motion.timestamp,
            attitude: attitude,
            userAcceleration: SensorVector(
                x: motion.userAcceleration.x,
                y: motion.userAcceleration.y,
                z: motion.userAcceleration.z
            ),
            rotationRate: SensorVector(
                x: motion.rotationRate.x,
                y: motion.rotationRate.y,
                z: motion.rotationRate.z
            )
        )

        // Populated because both reference frames this source uses are magnetometer-based.
        // With an arbitrary-reference frame it would be zeroed, and the magnetic
        // disturbance check would quietly pass on a field strength of 0 µT.
        let calibrated = motion.magneticField
        let magnetometer = SensorMapping.magnetometerReading(
            fieldX: calibrated.field.x,
            fieldY: calibrated.field.y,
            fieldZ: calibrated.field.z,
            accuracyRawValue: Int(calibrated.accuracy.rawValue)
        )

        return MotionFrame(
            sample: sample,
            magnetometer: magnetometer,
            gravityDisagreement: SensorMapping.gravityDisagreement(
                attitude: attitude,
                gravity: SensorVector(
                    x: motion.gravity.x,
                    y: motion.gravity.y,
                    z: motion.gravity.z
                )
            )
        )
    }
}

/// Carries a `CMMotionManager` into the stream's closures.
///
/// `CMMotionManager` is not `Sendable`, and `AsyncStream`'s termination handler is. The
/// invariant that makes this safe is narrow and worth stating: the manager is created
/// here, configured before updates start, and afterwards only ever told to stop. Its own
/// callbacks arrive on the serial queue the caller gave it. Nothing reads its mutable
/// state from two places.
private final class MotionManagerBox: @unchecked Sendable {

    let manager = CMMotionManager()

    func stop() {
        manager.stopDeviceMotionUpdates()
    }

    deinit {
        manager.stopDeviceMotionUpdates()
    }
}
#endif
