import Foundation
import OrientationCore
import FieldRecord

// What the app needs from the sensors, as protocols, plus the deterministic stand-ins.
//
// The protocols exist for two reasons that matter more than testability. The first is the
// iOS Simulator: it delivers no device motion at all, so without a replayable source the
// app cannot be exercised anywhere except on a phone, and the whole screen flow would go
// unseen until the first device build. The second is that a recorded stream can be
// replayed, which is the only way to debug a measurement that went wrong in the field
// after walking away from the outcrop.

/// A stream of motion frames.
public protocol MotionSource: Sendable {

    /// Starts delivering frames at approximately the requested rate.
    ///
    /// Cancelling the returned stream — or letting it go out of scope — stops the
    /// underlying sensor. Nothing has to be stopped by hand, because an abandoned
    /// `CMMotionManager` left running is a battery drain that is invisible in testing and
    /// obvious after a day in the field.
    func frames(hertz: Double) -> AsyncStream<MotionFrame>
}

/// A stream of position, heading and authorization changes.
public protocol LocationSource: Sendable {
    func updates() -> AsyncStream<LocationUpdate>
}

/// One thing CoreLocation has to say.
public enum LocationUpdate: Equatable, Sendable {
    case position(MeasurementLocation)
    /// A heading, already reduced to what the record keeps: the declination it implies
    /// and the accuracy of the heading it came from. Either may be `nil` when the
    /// heading was not usable.
    case heading(declination: MagneticDeclination?, accuracy: Double?)
    case authorization(LocationAuthorization)
}

/// `CLAuthorizationStatus`, without CoreLocation.
public enum LocationAuthorization: Equatable, Sendable {

    case notDetermined
    case restricted
    case denied
    case whenInUse
    case always

    /// `true` when the app may read position and heading.
    public var allowsUse: Bool {
        switch self {
        case .whenInUse, .always: true
        case .notDetermined, .restricted, .denied: false
        }
    }
}

/// Which north the attitude is referenced to.
///
/// Not a cosmetic choice. CoreMotion can only supply `.xTrueNorthZVertical` while location
/// services are available to it: true north is computed from the magnetic heading plus the
/// declination at the current position, so with no position there is no true north. What
/// is left is `.xMagneticNorthZVertical`, whose azimuths are out by the local declination
/// — in Taiwan a few degrees west, elsewhere far more.
public enum AttitudeReference: Equatable, Sendable {

    /// True north. What every dip direction in this package is defined against.
    case trueNorth

    /// Magnetic north. Dip directions are then magnetic azimuths, and the declination
    /// needed to correct them is exactly what is unavailable.
    case magneticNorth

    /// The reference that can actually be obtained with this authorization.
    public static func available(for authorization: LocationAuthorization) -> AttitudeReference {
        authorization.allowsUse ? .trueNorth : .magneticNorth
    }
}

/// What the sensors can currently do, and what stops a measurement.
public struct SensorAvailability: Equatable, Sendable {

    public var deviceMotionAvailable: Bool
    public var magnetometerAvailable: Bool
    public var locationAuthorization: LocationAuthorization

    /// `false` once the attitude has been seen to contradict gravity.
    public var attitudeAgreesWithGravity = true

    public init(
        deviceMotionAvailable: Bool = false,
        magnetometerAvailable: Bool = false,
        locationAuthorization: LocationAuthorization = .notDetermined
    ) {
        self.deviceMotionAvailable = deviceMotionAvailable
        self.magnetometerAvailable = magnetometerAvailable
        self.locationAuthorization = locationAuthorization
    }

    /// Why a measurement cannot be taken, or `nil` when one can.
    public enum Blocker: Equatable, Sendable {

        /// No device motion. A simulator, or hardware without the sensors.
        case noDeviceMotion

        /// Location has not been asked for yet.
        case locationNotRequested

        /// Location refused, so true north is unavailable.
        ///
        /// **Measuring is blocked rather than falling back to magnetic north.** The
        /// fallback is tempting and wrong as things stand: the attitude would come out
        /// referenced to magnetic north, the record has no field that says so, and the
        /// declination that would fix it is precisely what cannot be obtained. The result
        /// would be a dip direction wrong by a few degrees, stored as if it were true,
        /// with nothing in the exported table to mark it. A deliberate magnetic-north mode
        /// is a reasonable thing to add later — it needs a field on the record and a
        /// warning of its own — but it is not something to arrive at by accident.
        case locationDenied

        /// The attitude contradicts gravity, so it is being read the wrong way round.
        /// A fault in the app, not something the user can put right.
        case attitudeContradictsGravity
    }

    public var blocker: Blocker? {
        guard deviceMotionAvailable else { return .noDeviceMotion }
        guard attitudeAgreesWithGravity else { return .attitudeContradictsGravity }
        switch locationAuthorization {
        case .notDetermined: return .locationNotRequested
        case .denied, .restricted: return .locationDenied
        case .whenInUse, .always: return nil
        }
    }

    public var canMeasure: Bool { blocker == nil }

    /// The reference the attitude will carry. Only ever `.trueNorth` while
    /// ``canMeasure`` is true, which is the point of blocking.
    public var attitudeReference: AttitudeReference {
        .available(for: locationAuthorization)
    }
}

// MARK: - Stand-ins

/// Replays a fixed sequence of frames, pacing them by their own timestamps.
///
/// Used by the app in the simulator, where there is no device motion, and by tests.
public struct ReplayMotionSource: MotionSource {

    /// Not named `frames`: a stored property and the protocol's `frames(hertz:)` cannot
    /// share a base name in one type.
    public let recordedFrames: [MotionFrame]

    /// Multiplier on the gaps between timestamps. 0 delivers everything at once, which is
    /// what a test wants; 1 replays at the speed it was recorded.
    public let timeScale: Double

    public init(frames: [MotionFrame], timeScale: Double = 0) {
        self.recordedFrames = frames
        self.timeScale = max(timeScale, 0)
    }

    public func frames(hertz: Double) -> AsyncStream<MotionFrame> {
        let frames = recordedFrames
        let timeScale = self.timeScale
        return AsyncStream { continuation in
            let task = Task {
                var previous: TimeInterval?
                for frame in frames {
                    if Task.isCancelled { break }
                    if timeScale > 0, let last = previous {
                        let gap = (frame.sample.timestamp - last) * timeScale
                        if gap > 0 {
                            try? await Task.sleep(nanoseconds: UInt64(gap * 1_000_000_000))
                        }
                    }
                    previous = frame.sample.timestamp
                    continuation.yield(frame)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

/// Holds one attitude and emits it at the requested rate, indefinitely.
///
/// This is what makes the app usable in the simulator, where CoreMotion delivers nothing
/// at all: without it the recording flow could not be seen or pressed until the first
/// build on a phone. A phone held perfectly still is also the easiest case for stillness
/// detection to accept, so the flow runs straight through to a saved record.
///
/// It is not a substitute for a device: it cannot tell you whether the attitude is read
/// the right way round, because the attitude it reports is the one it was handed.
public struct SyntheticMotionSource: MotionSource {

    public let attitude: Quaternion

    /// An undisturbed field by default, so the magnetic check passes and the flow is not
    /// interrupted by a warning that means nothing here.
    public let magnetometer: MagneticEnvironment?

    /// Where the clock starts. `CMDeviceMotion.timestamp` is seconds since boot, so any
    /// origin will do as long as it increases.
    public let startTimestamp: TimeInterval

    public init(
        attitude: Quaternion,
        magnetometer: MagneticEnvironment? = MagneticEnvironment(
            fieldStrength: 46,
            accuracy: .high
        ),
        startTimestamp: TimeInterval = 0
    ) {
        self.attitude = attitude
        self.magnetometer = magnetometer
        self.startTimestamp = startTimestamp
    }

    public func frames(hertz: Double) -> AsyncStream<MotionFrame> {
        let interval = SensorMapping.updateInterval(hertz: hertz)
        let attitude = self.attitude
        let magnetometer = self.magnetometer
        let start = startTimestamp

        return AsyncStream { continuation in
            let task = Task {
                var timestamp = start
                while !Task.isCancelled {
                    continuation.yield(
                        MotionFrame(
                            sample: MotionSample(timestamp: timestamp, attitude: attitude),
                            magnetometer: magnetometer
                        )
                    )
                    timestamp += interval
                    try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

/// Emits a fixed list of updates and then stops.
public struct StaticLocationSource: LocationSource {

    public let sequence: [LocationUpdate]

    public init(_ sequence: [LocationUpdate]) {
        self.sequence = sequence
    }

    public func updates() -> AsyncStream<LocationUpdate> {
        let sequence = self.sequence
        return AsyncStream { continuation in
            for update in sequence { continuation.yield(update) }
            continuation.finish()
        }
    }
}
