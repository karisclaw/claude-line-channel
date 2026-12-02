import Foundation
import OrientationCore
import FieldSensors

/// Chooses the sensor sources for wherever the app is running.
///
/// The simulator gets synthetic ones. That is not a convenience: the simulator reports no
/// device motion whatsoever, so on real sources the app would show nothing but "no
/// sensors" and the recording flow could not be pressed, watched or screenshotted until
/// the first build on a phone. With a synthetic source the whole flow — settle, sample,
/// review, save — runs in the simulator, which is where the layout gets fixed.
///
/// What the simulator cannot tell you is whether the attitude is read the right way round,
/// because the attitude it reports is the one handed to it. That check needs a phone and a
/// wall; see ``SensorMapping/motionSample(timestamp:attitude:userAcceleration:rotationRate:)``.
enum SensorSetup {

    struct Wiring {
        let motion: any MotionSource
        let location: any LocationSource
        let availability: SensorAvailability
    }

    static func current() -> Wiring {
        #if targetEnvironment(simulator)
        return Wiring(
            motion: SyntheticMotionSource(attitude: simulatedAttitude),
            location: StaticLocationSource([
                .authorization(.whenInUse),
                .position(
                    MeasurementLocation(
                        latitude: 24.9,
                        longitude: 121.1,
                        altitude: 312,
                        horizontalAccuracy: 5,
                        verticalAccuracy: 8,
                        timestamp: Date()
                    )
                ),
                // Taiwan is about four degrees west, so a declination that is plausible
                // rather than zero — a zero declination hides sign errors.
                .heading(declination: MagneticDeclination(degreesEast: -4), accuracy: 5)
            ]),
            availability: SensorAvailability(
                deviceMotionAvailable: true,
                magnetometerAvailable: true,
                locationAuthorization: .whenInUse
            )
        )
        #else
        return Wiring(
            motion: DeviceMotionSource(reference: .trueNorth),
            location: DeviceLocationSource(),
            // Authorization is unknown until CoreLocation says, and the location stream
            // reports it as its first update.
            availability: DeviceMotionSource.availability(locationAuthorization: .notDetermined)
        )
        #endif
    }

    /// A device attitude resting the phone's back on a 42°/137° plane.
    ///
    /// Built from the package's own definitions rather than typed in as four numbers, so
    /// it stays correct if the frame convention ever moves. Asymmetric on purpose: a plane
    /// with a round dip or a cardinal dip direction would make a wrong answer look
    /// plausible.
    private static var simulatedAttitude: Quaternion {
        let normal = PlaneOrientation(dip: 42, dipDirection: 137).upwardNormal
        let reference = abs(normal.x) < 0.9 ? Vector3(1, 0, 0) : Vector3(0, 1, 0)
        let deviceX = reference.cross(normal).normalized ?? Vector3(1, 0, 0)
        let deviceY = normal.cross(deviceX)
        // Device +Z along the outward normal: the phone's back against the rock, which is
        // `DevicePlacement.backOnFace` — the default the session starts with.
        return Quaternion(
            deviceXInWorld: deviceX,
            deviceYInWorld: deviceY,
            deviceZInWorld: normal
        ) ?? .identity
    }
}
