import XCTest
import OrientationCore
import FieldRecord
@testable import FieldSensors

/// Builds the device attitude that rests `placement` on a known plane, as the other test
/// targets do. Repeated here because test targets do not share code.
private func attitude(
    dip: Double,
    dipDirection: Double,
    placement: DevicePlacement = DeviceAttitude.defaultPlacement
) -> Quaternion {
    let normal = PlaneOrientation(dip: dip, dipDirection: dipDirection).upwardNormal
    let reference = abs(normal.x) < 0.9 ? Vector3(1, 0, 0) : Vector3(0, 1, 0)
    let u = reference.cross(normal).normalized!
    let v = normal.cross(u)
    switch placement.outwardNormalAxis {
    case .plusZ:
        return Quaternion(deviceXInWorld: u, deviceYInWorld: v, deviceZInWorld: normal)!
    case .minusZ:
        return Quaternion(deviceXInWorld: u, deviceYInWorld: -v, deviceZInWorld: -normal)!
    case .plusX:
        return Quaternion(deviceXInWorld: normal, deviceYInWorld: u, deviceZInWorld: v)!
    case .minusX:
        return Quaternion(deviceXInWorld: -normal, deviceYInWorld: u, deviceZInWorld: -v)!
    case .plusY:
        return Quaternion(deviceXInWorld: v, deviceYInWorld: normal, deviceZInWorld: u)!
    case .minusY:
        return Quaternion(deviceXInWorld: -v, deviceYInWorld: -normal, deviceZInWorld: u)!
    }
}

final class MotionSampleMappingTests: XCTestCase {

    /// The component order, pinned on its own. CoreMotion stores `x, y, z, w`; this
    /// package stores `w` first. A silent swap here would rotate every attitude.
    func testTheQuaternionComponentOrderIsSwappedExactlyOnce() {
        let sample = SensorMapping.motionSample(
            timestamp: 12.5,
            attitude: SensorQuaternion(x: 0.1, y: 0.2, z: 0.3, w: 0.4)
        )
        XCTAssertEqual(sample.attitude.x, 0.1)
        XCTAssertEqual(sample.attitude.y, 0.2)
        XCTAssertEqual(sample.attitude.z, 0.3)
        XCTAssertEqual(sample.attitude.w, 0.4)
        XCTAssertEqual(sample.timestamp, 12.5)
    }

    /// The whole chain, from CoreMotion's numbers to a dip and a dip direction.
    ///
    /// This is the test that would fail if the order were wrong, or if the device-to-world
    /// direction were taken the other way round — for every orientation except the ones
    /// near the identity, which is why no axis-aligned attitude is used here.
    func testAPlaneSurvivesTheRoundTripThroughCoreMotionsComponentOrder() {
        for dip in [7.0, 23.0, 42.0, 61.0, 78.0] {
            for dipDirection in [13.0, 95.0, 184.0, 271.0, 349.0] {
                let device = attitude(dip: dip, dipDirection: dipDirection)
                let sample = SensorMapping.motionSample(
                    timestamp: 1,
                    attitude: SensorQuaternion(
                        x: device.x,
                        y: device.y,
                        z: device.z,
                        w: device.w
                    )
                )
                let plane = DeviceAttitude.plane(
                    from: sample.attitude,
                    placement: DeviceAttitude.defaultPlacement
                )
                XCTAssertEqual(plane?.dip ?? .nan, dip, accuracy: 1e-9)
                XCTAssertEqual(plane?.dipDirection ?? .nan, dipDirection, accuracy: 1e-9)
            }
        }
    }

    /// Both are already in the device frame and in the units the package wants, so the
    /// mapping is a straight copy — stated as a test because a stray sign or a g-to-m/s²
    /// conversion here would break stillness detection rather than the attitude, and
    /// would show up as "the phone is never still".
    func testAccelerationAndRotationRatePassThroughUnchanged() {
        let sample = SensorMapping.motionSample(
            timestamp: 0,
            attitude: .identity,
            userAcceleration: SensorVector(x: 0.01, y: -0.02, z: 0.03),
            rotationRate: SensorVector(x: -0.1, y: 0.2, z: -0.3)
        )
        XCTAssertEqual(sample.userAcceleration, Vector3(0.01, -0.02, 0.03))
        XCTAssertEqual(sample.rotationRate, Vector3(-0.1, 0.2, -0.3))
    }
}

final class GravityCheckTests: XCTestCase {

    /// Gravity as the phone would feel it: world down, brought into the device frame.
    private func reading(_ device: Quaternion) -> (SensorQuaternion, SensorVector) {
        let felt = Quaternion(w: device.w, x: -device.x, y: -device.y, z: -device.z)
            .rotate(.downAxis)
        return (
            SensorQuaternion(x: device.x, y: device.y, z: device.z, w: device.w),
            SensorVector(x: felt.x, y: felt.y, z: felt.z)
        )
    }

    func testTheRightWayRoundAgreesAtEveryPlacement() {
        for placement in DevicePlacement.allCases {
            for dip in [0.0, 23, 61, 90] {
                let (q, g) = reading(attitude(dip: dip, dipDirection: 137, placement: placement))
                let error = SensorMapping.gravityDisagreement(attitude: q, gravity: g)
                XCTAssertEqual(error ?? .nan, 0, accuracy: 1e-5, "\(placement) at \(dip)")
            }
        }
    }

    func testTheConjugateIsCaughtOnATiltedPhone() {
        for dip in [23.0, 45, 61, 80] {
            let (q, g) = reading(attitude(dip: dip, dipDirection: 137))
            let reversed = SensorQuaternion(x: -q.x, y: -q.y, z: -q.z, w: q.w)
            let error = SensorMapping.gravityDisagreement(attitude: reversed, gravity: g)
            XCTAssertGreaterThan(error ?? 0, 10, "at \(dip)")
        }
    }

    func testADisagreementBlocksMeasuring() {
        var availability = SensorAvailability(
            deviceMotionAvailable: true, locationAuthorization: .whenInUse
        )
        XCTAssertNil(availability.blocker)
        availability.attitudeAgreesWithGravity = false
        XCTAssertEqual(availability.blocker, .attitudeContradictsGravity)
    }
}

final class MagneticMappingTests: XCTestCase {

    func testTheAccuracyRawValuesLineUpWithCoreMotions() {
        XCTAssertEqual(SensorMapping.magneticAccuracy(rawValue: -1), .uncalibrated)
        XCTAssertEqual(SensorMapping.magneticAccuracy(rawValue: 0), .low)
        XCTAssertEqual(SensorMapping.magneticAccuracy(rawValue: 1), .medium)
        XCTAssertEqual(SensorMapping.magneticAccuracy(rawValue: 2), .high)
    }

    /// An accuracy this code does not recognize is not evidence that the magnetometer is
    /// fine, so it reads as the worst case rather than the best.
    func testAnUnknownAccuracyIsPessimistic() {
        XCTAssertEqual(SensorMapping.magneticAccuracy(rawValue: 3), .uncalibrated)
        XCTAssertEqual(SensorMapping.magneticAccuracy(rawValue: -7), .uncalibrated)
    }

    func testTheFieldStrengthIsTheMagnitudeOfTheVector() {
        let reading = SensorMapping.magnetometerReading(
            fieldX: 30, fieldY: 40, fieldZ: 0, accuracyRawValue: 2
        )
        XCTAssertEqual(reading.fieldStrength ?? .nan, 50, accuracy: 1e-12)
        XCTAssertEqual(reading.accuracy, .high)
        // Comes from CoreLocation, not from here.
        XCTAssertNil(reading.headingAccuracy)
    }

    /// The two halves arrive on different streams, so either can be missing. A missing
    /// half must never discard the other: field strength alone catches most local
    /// disturbance.
    func testJoiningTheTwoHalvesOfTheEnvironment() {
        let magnetometer = SensorMapping.magnetometerReading(
            fieldX: 46, fieldY: 0, fieldZ: 0, accuracyRawValue: 1
        )

        XCTAssertNil(SensorMapping.magneticEnvironment(magnetometer: nil, headingAccuracy: nil))

        let magnetometerOnly = SensorMapping.magneticEnvironment(
            magnetometer: magnetometer, headingAccuracy: nil
        )
        XCTAssertEqual(magnetometerOnly?.fieldStrength ?? .nan, 46, accuracy: 1e-12)
        XCTAssertNil(magnetometerOnly?.headingAccuracy)

        let headingOnly = SensorMapping.magneticEnvironment(
            magnetometer: nil, headingAccuracy: 8
        )
        XCTAssertNil(headingOnly?.fieldStrength)
        XCTAssertEqual(headingOnly?.headingAccuracy ?? .nan, 8, accuracy: 1e-12)
        XCTAssertEqual(headingOnly?.accuracy, .uncalibrated)

        let both = SensorMapping.magneticEnvironment(
            magnetometer: magnetometer, headingAccuracy: 3
        )
        XCTAssertEqual(both?.fieldStrength ?? .nan, 46, accuracy: 1e-12)
        XCTAssertEqual(both?.headingAccuracy ?? .nan, 3, accuracy: 1e-12)
        XCTAssertEqual(both?.accuracy, .medium)
    }
}

final class HeadingMappingTests: XCTestCase {

    func testAValidHeadingPairGivesTheDeclination() {
        let declination = SensorMapping.declination(
            trueHeading: 356, magneticHeading: 0, headingAccuracy: 5
        )
        XCTAssertEqual(declination?.degreesEast ?? .nan, -4, accuracy: 1e-9)
    }

    /// The pair wraps, so the subtraction has to be the signed azimuth difference and not
    /// plain arithmetic: true 005 against magnetic 355 is 10° east, not −350°.
    func testTheDifferenceWrapsAroundNorth() {
        let declination = SensorMapping.declination(
            trueHeading: 5, magneticHeading: 355, headingAccuracy: 5
        )
        XCTAssertEqual(declination?.degreesEast ?? .nan, 10, accuracy: 1e-9)
    }

    /// Three sentinels, each of which would otherwise be read as a bearing. The middle one
    /// is the one that bites: with location services off, `trueHeading` is −1 while the
    /// magnetic heading and the accuracy both look perfectly healthy.
    func testEveryWayAHeadingCanBeUnusable() {
        XCTAssertNil(
            SensorMapping.declination(trueHeading: 100, magneticHeading: 104, headingAccuracy: -1),
            "a negative heading accuracy is CoreLocation saying the heading is invalid"
        )
        XCTAssertNil(
            SensorMapping.declination(trueHeading: -1, magneticHeading: 104, headingAccuracy: 5),
            "no true heading means no position, and the declination is computed from one"
        )
        XCTAssertNil(
            SensorMapping.declination(trueHeading: 100, magneticHeading: -1, headingAccuracy: 5),
            "a negative azimuth is not a heading"
        )
    }

    func testHeadingAccuracyIsNilRatherThanNegative() {
        XCTAssertEqual(SensorMapping.usableHeadingAccuracy(12) ?? .nan, 12, accuracy: 1e-12)
        XCTAssertNil(SensorMapping.usableHeadingAccuracy(-1))
    }
}

final class LocationMappingTests: XCTestCase {

    /// A negative accuracy is how CoreLocation says there is no fix, and the record is
    /// built to keep it. Clamping it here would turn "did not know where it was" into
    /// "within −1 m", which nothing downstream could spot.
    func testNoFixSurvivesAsNoFix() {
        let location = SensorMapping.measurementLocation(
            latitude: 0,
            longitude: 0,
            altitude: 0,
            horizontalAccuracy: -1,
            verticalAccuracy: -1,
            timestamp: Date(timeIntervalSince1970: 0)
        )
        XCTAssertEqual(location.horizontalAccuracy ?? .nan, -1, accuracy: 1e-12)
        XCTAssertFalse(location.hasValidHorizontalPosition)
        XCTAssertFalse(location.hasValidAltitude)
        XCTAssertNil(location.usableHorizontalAccuracy)
    }

    func testAGoodFixCarriesEverythingThrough() {
        let when = Date(timeIntervalSince1970: 1_700_000_000)
        let location = SensorMapping.measurementLocation(
            latitude: 24.9,
            longitude: 121.1,
            altitude: 312.5,
            horizontalAccuracy: 4,
            verticalAccuracy: 6,
            timestamp: when
        )
        XCTAssertEqual(location.latitude, 24.9)
        XCTAssertEqual(location.longitude, 121.1)
        XCTAssertEqual(location.altitude ?? .nan, 312.5, accuracy: 1e-12)
        XCTAssertTrue(location.hasValidHorizontalPosition)
        XCTAssertTrue(location.hasValidAltitude)
        XCTAssertEqual(location.timestamp, when)
    }
}

final class SamplingRateTests: XCTestCase {

    func testFiftyHertzIsTwentyMilliseconds() {
        XCTAssertEqual(SensorMapping.updateInterval(hertz: 50), 0.02, accuracy: 1e-12)
    }

    /// CoreMotion accepts an interval the hardware cannot deliver and then simply delivers
    /// fewer samples, so an absurd request does not fail — it produces a short burst that
    /// looks like a shortfall warning. Clamping keeps the request honest and leaves the
    /// warning for real shortfalls.
    func testAnAbsurdRateIsClampedRatherThanRequested() {
        XCTAssertEqual(SensorMapping.updateInterval(hertz: 100_000), 0.01, accuracy: 1e-12)
        XCTAssertEqual(SensorMapping.updateInterval(hertz: 0), 1, accuracy: 1e-12)
        XCTAssertEqual(SensorMapping.updateInterval(hertz: -5), 1, accuracy: 1e-12)
    }
}

final class SensorAvailabilityTests: XCTestCase {

    /// The whole decision table. The row that matters is the last one: a refusal of
    /// location blocks measuring instead of falling back to magnetic north, because the
    /// record has nowhere to say that an attitude is magnetic-referenced.
    func testWhatStopsAMeasurement() {
        XCTAssertEqual(
            SensorAvailability(deviceMotionAvailable: false, locationAuthorization: .always).blocker,
            .noDeviceMotion,
            "no sensors beats every other consideration"
        )
        XCTAssertEqual(
            SensorAvailability(deviceMotionAvailable: true, locationAuthorization: .notDetermined).blocker,
            .locationNotRequested
        )
        XCTAssertEqual(
            SensorAvailability(deviceMotionAvailable: true, locationAuthorization: .denied).blocker,
            .locationDenied
        )
        XCTAssertEqual(
            SensorAvailability(deviceMotionAvailable: true, locationAuthorization: .restricted).blocker,
            .locationDenied
        )
        for granted in [LocationAuthorization.whenInUse, .always] {
            XCTAssertNil(
                SensorAvailability(deviceMotionAvailable: true, locationAuthorization: granted).blocker
            )
        }
    }

    /// True north is only ever reachable while measuring is allowed. If this ever came out
    /// `.trueNorth` next to a blocker, or `.magneticNorth` with none, the block would be
    /// decorative.
    func testTheReferenceAndTheBlockerCannotDisagree() {
        for authorization in [
            LocationAuthorization.notDetermined, .restricted, .denied, .whenInUse, .always
        ] {
            let availability = SensorAvailability(
                deviceMotionAvailable: true,
                locationAuthorization: authorization
            )
            if availability.canMeasure {
                XCTAssertEqual(availability.attitudeReference, .trueNorth)
            } else {
                XCTAssertEqual(availability.attitudeReference, .magneticNorth)
            }
        }
    }
}

final class ReplaySourceTests: XCTestCase {

    /// The replay source exists so the flow can be driven where there is no device motion
    /// — the simulator, and CI. If it dropped or reordered frames, every test built on it
    /// would be testing something else.
    func testEveryFrameArrivesInOrder() async {
        let frames = (0..<10).map { index in
            MotionFrame(
                sample: MotionSample(
                    timestamp: Double(index) / 50,
                    attitude: .identity
                )
            )
        }
        let source = ReplayMotionSource(frames: frames)

        var received: [TimeInterval] = []
        for await frame in source.frames(hertz: 50) {
            received.append(frame.sample.timestamp)
        }
        XCTAssertEqual(received, frames.map(\.sample.timestamp))
    }
}
