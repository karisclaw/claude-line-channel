import Foundation
import OrientationCore

// Shapes that mirror what the sensor frameworks hand over, so the translation into the
// package's own types can be written and tested without those frameworks.
//
// `CMQuaternion` and `CMAcceleration` cannot be constructed meaningfully in a test, and
// on Linux they do not exist at all. Copying their shape here costs two small structs
// and buys a test suite for every line of the conversion.

/// A quaternion in `CMQuaternion`'s own component order.
///
/// The order matters: CoreMotion stores `x, y, z, w` while this package's ``Quaternion``
/// stores `w` first. Keeping a type whose field order matches the framework's means the
/// swap happens in exactly one place, ``SensorMapping/motionSample(timestamp:attitude:userAcceleration:rotationRate:)``,
/// rather than at every call site.
public struct SensorQuaternion: Equatable, Sendable {

    public var x: Double
    public var y: Double
    public var z: Double
    public var w: Double

    public init(x: Double, y: Double, z: Double, w: Double) {
        self.x = x
        self.y = y
        self.z = z
        self.w = w
    }

    public static let identity = SensorQuaternion(x: 0, y: 0, z: 0, w: 1)
}

/// A three-component reading in the device frame, as `CMAcceleration` and
/// `CMRotationRate` deliver one.
public struct SensorVector: Equatable, Sendable {

    public var x: Double
    public var y: Double
    public var z: Double

    public init(x: Double, y: Double, z: Double) {
        self.x = x
        self.y = y
        self.z = z
    }

    public static let zero = SensorVector(x: 0, y: 0, z: 0)
}

/// One frame of motion as the app receives it, before anything is decided about it.
public struct MotionFrame: Equatable, Sendable {

    public let sample: MotionSample

    /// The magnetometer's half of the magnetic environment: field strength and the
    /// magnetometer's own calibration accuracy.
    ///
    /// `headingAccuracy` is left `nil` here on purpose. It comes from CoreLocation, not
    /// from CoreMotion, and the two arrive on different streams at different rates;
    /// ``SensorMapping/magneticEnvironment(magnetometer:headingAccuracy:)`` joins them.
    public let magnetometer: MagneticEnvironment?

    /// Angle between where the attitude says down is and where gravity says it is, in
    /// degrees. `nil` when the source has no gravity reading to compare with.
    public let gravityDisagreement: Double?

    public init(
        sample: MotionSample,
        magnetometer: MagneticEnvironment? = nil,
        gravityDisagreement: Double? = nil
    ) {
        self.sample = sample
        self.magnetometer = magnetometer
        self.gravityDisagreement = gravityDisagreement
    }
}
