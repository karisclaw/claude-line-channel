#if canImport(CoreLocation) && os(iOS)
import Foundation
import CoreLocation
import OrientationCore
import FieldRecord

/// Position, heading and authorization from CoreLocation.
///
/// Position is wanted for the station's coordinates, but the heading matters for a
/// different reason: its `trueHeading`/`magneticHeading` pair is where the declination
/// comes from, and the declination is what makes a stored dip direction mean anything
/// years later. It is read from the device rather than from a table, so it agrees with
/// whatever model produced the true-north attitude, and it needs no network.
public struct DeviceLocationSource: LocationSource {

    /// Whether to put up the system permission prompt when authorization has not been
    /// decided. The app asks at a moment it chooses, so this can be turned off.
    public let requestsAuthorization: Bool

    public init(requestsAuthorization: Bool = true) {
        self.requestsAuthorization = requestsAuthorization
    }

    public func updates() -> AsyncStream<LocationUpdate> {
        let shouldRequest = requestsAuthorization
        return AsyncStream { continuation in
            let relay = LocationRelay(continuation: continuation)
            relay.start(requestingAuthorization: shouldRequest)
            continuation.onTermination = { _ in relay.stop() }
        }
    }

    /// `CLAuthorizationStatus` without CoreLocation leaking out of this file.
    public static func authorization(from status: CLAuthorizationStatus) -> LocationAuthorization {
        switch status {
        case .notDetermined: .notDetermined
        case .restricted: .restricted
        case .denied: .denied
        case .authorizedWhenInUse: .whenInUse
        case .authorizedAlways: .always
        @unknown default: .denied
        }
    }
}

/// Bridges the delegate callbacks into the stream.
///
/// `@unchecked Sendable` with a stated invariant: the manager is created on the main queue
/// and every later touch of it, and of `manager` itself, is dispatched there. CoreLocation
/// delivers its callbacks on the queue the manager was created on, so the delegate methods
/// are already on main. The only member reachable from elsewhere is the continuation,
/// which is itself `Sendable`.
private final class LocationRelay: NSObject, CLLocationManagerDelegate, @unchecked Sendable {

    private let continuation: AsyncStream<LocationUpdate>.Continuation
    private var manager: CLLocationManager?

    init(continuation: AsyncStream<LocationUpdate>.Continuation) {
        self.continuation = continuation
        super.init()
    }

    func start(requestingAuthorization shouldRequest: Bool) {
        DispatchQueue.main.async { [self] in
            let manager = CLLocationManager()
            self.manager = manager
            manager.delegate = self
            manager.desiredAccuracy = kCLLocationAccuracyBest
            // One degree. The heading is only read for the declination and the accuracy
            // figure, so there is nothing to gain from a finer filter and a cost in wake-ups.
            manager.headingFilter = 1

            continuation.yield(
                .authorization(DeviceLocationSource.authorization(from: manager.authorizationStatus))
            )

            if shouldRequest, manager.authorizationStatus == .notDetermined {
                manager.requestWhenInUseAuthorization()
            }
            self.beginUpdates()
        }
    }

    func stop() {
        DispatchQueue.main.async { [self] in
            manager?.stopUpdatingLocation()
            manager?.stopUpdatingHeading()
            manager?.delegate = nil
            manager = nil
        }
    }

    /// Only ever called on the main queue.
    private func beginUpdates() {
        guard let manager, DeviceLocationSource.authorization(
            from: manager.authorizationStatus
        ).allowsUse else { return }
        manager.startUpdatingLocation()
        if CLLocationManager.headingAvailable() {
            manager.startUpdatingHeading()
        }
    }

    // MARK: - CLLocationManagerDelegate

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let authorization = DeviceLocationSource.authorization(from: manager.authorizationStatus)
        continuation.yield(.authorization(authorization))
        // The first grant arrives here, not from `start`, so updates have to begin here too.
        beginUpdates()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        continuation.yield(
            .position(
                SensorMapping.measurementLocation(
                    latitude: location.coordinate.latitude,
                    longitude: location.coordinate.longitude,
                    altitude: location.altitude,
                    horizontalAccuracy: location.horizontalAccuracy,
                    verticalAccuracy: location.verticalAccuracy,
                    timestamp: location.timestamp
                )
            )
        )
    }

    func locationManager(_ manager: CLLocationManager, didUpdateHeading newHeading: CLHeading) {
        continuation.yield(
            .heading(
                declination: SensorMapping.declination(
                    trueHeading: newHeading.trueHeading,
                    magneticHeading: newHeading.magneticHeading,
                    headingAccuracy: newHeading.headingAccuracy
                ),
                accuracy: SensorMapping.usableHeadingAccuracy(newHeading.headingAccuracy)
            )
        )
    }

    /// Lets the system show its own calibration prompt.
    ///
    /// Answering `false` here is how an app ends up reading a badly calibrated
    /// magnetometer with no way for the user to know, which in this app would mean dip
    /// directions quietly wrong.
    func locationManagerShouldDisplayHeadingCalibration(_ manager: CLLocationManager) -> Bool {
        true
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // Deliberately not finishing the stream. `kCLErrorLocationUnknown` is routine —
        // it means "not yet", and it arrives constantly in a valley or under a cliff,
        // which is exactly where this app is used. The absence of a position is already
        // modelled: the record keeps a negative accuracy, and the recorder warns.
    }
}
#endif
