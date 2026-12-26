import Foundation
import OrientationCore
import FieldRecord

/// Every translation from a sensor framework's numbers into this package's types.
///
/// Nothing here imports CoreMotion or CoreLocation. The framework-facing sources in this
/// target read fields off an object and call one of these functions, which keeps the
/// untestable part down to field access and puts every judgement — which readings are
/// valid, what counts as no fix, how two streams are joined — under test on any platform.
public enum SensorMapping {

    // MARK: - Motion

    /// Builds a ``MotionSample`` from one `CMDeviceMotion`'s numbers.
    ///
    /// `CMAttitude.quaternion` is taken to be the **device-to-reference** rotation, which
    /// is the direction this package's ``Quaternion`` uses. If it were the other way round
    /// every attitude would be the conjugate, so the assumption is checked on every frame
    /// by ``gravityDisagreement(attitude:gravity:)`` rather than left to be noticed.
    public static func motionSample(
        timestamp: TimeInterval,
        attitude: SensorQuaternion,
        userAcceleration: SensorVector = .zero,
        rotationRate: SensorVector = .zero
    ) -> MotionSample {
        MotionSample(
            timestamp: timestamp,
            // The only place the x,y,z,w -> w,x,y,z swap happens.
            attitude: Quaternion(
                cmX: attitude.x,
                cmY: attitude.y,
                cmZ: attitude.z,
                cmW: attitude.w
            ),
            // Both are already in the device frame and in the units the package wants:
            // userAcceleration in g, rotationRate in rad/s.
            userAcceleration: Vector3(userAcceleration.x, userAcceleration.y, userAcceleration.z),
            rotationRate: Vector3(rotationRate.x, rotationRate.y, rotationRate.z)
        )
    }

    /// How far the attitude is from agreeing with gravity, in degrees.
    ///
    /// CoreMotion reports gravity in the **device** frame. Rotated into the world by a
    /// device-to-world attitude it has to point straight down, whatever way the phone is
    /// held. With the conjugate it does not, except when the phone is lying flat, so this
    /// tells the two apart from the phone's own readings at any tilted attitude.
    ///
    /// It says nothing about north: turning the world about the vertical leaves gravity
    /// where it was. The azimuth still needs comparing with a compass.
    public static func gravityDisagreement(
        attitude: SensorQuaternion,
        gravity: SensorVector
    ) -> Double? {
        let rotation = Quaternion(
            cmX: attitude.x, cmY: attitude.y, cmZ: attitude.z, cmW: attitude.w
        )
        guard let rotation = rotation.normalized,
              let down = Vector3(gravity.x, gravity.y, gravity.z).normalized
        else { return nil }
        return rotation.rotate(down).angle(to: .downAxis)
    }

    // MARK: - Magnetometer

    /// Maps `CMMagneticFieldCalibrationAccuracy`'s raw value onto
    /// ``MagneticFieldAccuracy``.
    ///
    /// The two enumerations were given the same raw values deliberately, so this is a
    /// lookup rather than a table. An unrecognized value maps to `.uncalibrated` — the
    /// pessimistic end — because an accuracy this code does not understand is not
    /// evidence that the magnetometer is fine.
    public static func magneticAccuracy(rawValue: Int) -> MagneticFieldAccuracy {
        MagneticFieldAccuracy(rawValue: rawValue) ?? .uncalibrated
    }

    /// The magnetometer's half of the environment, from `CMDeviceMotion.magneticField`.
    public static func magnetometerReading(
        fieldX: Double,
        fieldY: Double,
        fieldZ: Double,
        accuracyRawValue: Int
    ) -> MagneticEnvironment {
        let magnitude = (fieldX * fieldX + fieldY * fieldY + fieldZ * fieldZ).squareRoot()
        return MagneticEnvironment(
            fieldStrength: magnitude,
            accuracy: magneticAccuracy(rawValue: accuracyRawValue),
            headingAccuracy: nil
        )
    }

    /// Joins the magnetometer reading from CoreMotion with the heading accuracy from
    /// CoreLocation.
    ///
    /// They arrive on separate streams at different rates, so one of them is routinely
    /// missing. A reading with no heading accuracy is still worth keeping — field strength
    /// and calibration state alone detect most local disturbance — so a missing half never
    /// discards the other.
    public static func magneticEnvironment(
        magnetometer: MagneticEnvironment?,
        headingAccuracy: Double?
    ) -> MagneticEnvironment? {
        guard magnetometer != nil || headingAccuracy != nil else { return nil }
        var environment = magnetometer ?? MagneticEnvironment()
        environment.headingAccuracy = headingAccuracy
        return environment
    }

    // MARK: - Location

    /// Builds a ``MeasurementLocation`` from one `CLLocation`'s fields.
    ///
    /// The accuracies are passed through **unchanged, negative values included**, because
    /// that is how CoreLocation says "no fix" and ``MeasurementLocation`` is built to
    /// record it: `hasValidHorizontalPosition` and `usableHorizontalAccuracy` read the
    /// sign. Clamping or dropping them here would turn "the phone did not know where it
    /// was" into "the phone was within −1 m", which is the kind of thing that is
    /// impossible to spot months later in an exported table.
    public static func measurementLocation(
        latitude: Double,
        longitude: Double,
        altitude: Double,
        horizontalAccuracy: Double,
        verticalAccuracy: Double,
        timestamp: Date
    ) -> MeasurementLocation {
        MeasurementLocation(
            latitude: latitude,
            longitude: longitude,
            altitude: altitude,
            horizontalAccuracy: horizontalAccuracy,
            verticalAccuracy: verticalAccuracy,
            timestamp: timestamp
        )
    }

    // MARK: - Heading and declination

    /// The declination implied by one `CLHeading`, or `nil` when the heading cannot
    /// support one.
    ///
    /// Three ways a heading is unusable, and all three have to be caught here:
    ///
    /// - `headingAccuracy` is negative. CoreLocation's documented way of saying the
    ///   heading is invalid.
    /// - `trueHeading` is negative. Returned as −1 when the true heading is unavailable,
    ///   which happens when location services are off or no fix has been obtained —
    ///   the declination needs a position to be computed from.
    /// - `magneticHeading` is negative. Not documented as a sentinel, but a negative
    ///   azimuth is not a heading, and treating −1 as a bearing would put the declination
    ///   out by a degree with nothing to show it.
    ///
    /// Taking the device's own pair rather than a stored table keeps the declination
    /// consistent with whatever model produced the true-north attitude, and needs no
    /// network — which the specification requires.
    public static func declination(
        trueHeading: Double,
        magneticHeading: Double,
        headingAccuracy: Double
    ) -> MagneticDeclination? {
        guard headingAccuracy >= 0, trueHeading >= 0, magneticHeading >= 0 else { return nil }
        return MagneticDeclination(trueHeading: trueHeading, magneticHeading: magneticHeading)
    }

    /// `CLHeading.headingAccuracy` as something safe to store: `nil` rather than a
    /// negative number.
    ///
    /// ``MagneticAssessment`` treats a negative heading accuracy as disturbed, so passing
    /// the raw value through would also work. This exists for the display path, where a
    /// "±−1°" on screen is worse than nothing at all.
    public static func usableHeadingAccuracy(_ accuracy: Double) -> Double? {
        accuracy >= 0 ? accuracy : nil
    }

    // MARK: - Sampling rate

    /// The update interval to ask CoreMotion for, in seconds.
    ///
    /// The specification wants 50 Hz. CoreMotion will accept an interval far smaller than
    /// the hardware can deliver and then simply deliver fewer samples, so asking for an
    /// absurd rate does not fail — it silently produces a burst that
    /// ``BurstResult/meetsRequestedSampleRate`` then reports as short. Clamping to a range
    /// the hardware can actually hold makes the request honest, and leaves the shortfall
    /// warning for real shortfalls.
    public static func updateInterval(hertz: Double) -> TimeInterval {
        let clamped = min(max(hertz, 1), 100)
        return 1 / clamped
    }
}
