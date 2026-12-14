import Foundation
import Observation
import OrientationCore
import FieldRecord
import FieldSession
import FieldSensors

/// Joins the sensor streams to the recording state machine.
///
/// Deliberately thin, and for the same reason the screens are: ``MeasurementRecorder``
/// already decides what a press means, when a burst is finished and what has to be looked
/// at, and all of that is tested. What is left here is pumping — read a frame, hand it
/// over, publish the stage — plus the one thing the recorder cannot know, which is whether
/// the sensors are in a state where their output is worth anything at all.
@MainActor
@Observable
final class MeasureFlowModel {

    // MARK: - What the screen reads

    private(set) var stage: MeasurementRecorder.Stage = .idle
    private(set) var availability: SensorAvailability

    /// The attitude as it is right now, read through the current placement.
    ///
    /// Not needed to take a measurement. It is here because it is the only way to check,
    /// on a real phone, that the attitude is being read the right way round — see
    /// ``SensorMapping/motionSample(timestamp:attitude:userAcceleration:rotationRate:)``
    /// for what to hold the phone against and what the wrong answer looks like.
    private(set) var livePlane: PlaneOrientation?
    private(set) var liveLine: LineOrientation?

    private(set) var savedCount = 0
    private(set) var lastSaved: MeasurementRecord?

    /// The latest magnetic verdict, so the screen can show a disturbance before a
    /// measurement is taken rather than only after one.
    private(set) var magneticAssessment: MagneticAssessment?

    var geometry: MeasurementGeometry {
        get { recorder.session.geometry }
        set { recorder.session.geometry = newValue }
    }

    var target: MeasurementTarget {
        get { recorder.session.target }
        set { recorder.session.target = newValue }
    }

    // MARK: - Dependencies

    private var recorder: MeasurementRecorder
    private let motion: any MotionSource
    private let location: any LocationSource
    private let hertz: Double
    private let persist: @MainActor (MeasurementRecord) -> Void

    private var motionTask: Task<Void, Never>?
    private var locationTask: Task<Void, Never>?

    // The context is assembled from two streams, so each half is kept and the whole is
    // rebuilt whenever either changes.
    private var magnetometer: MagneticEnvironment?
    private var headingAccuracy: Double?
    private var declination: MagneticDeclination?
    private var position: MeasurementLocation?
    private var pushedContext: MeasurementContext = .unknown

    init(
        session: FieldSessionState,
        motion: any MotionSource,
        location: any LocationSource,
        availability: SensorAvailability,
        hertz: Double = 50,
        persist: @escaping @MainActor (MeasurementRecord) -> Void
    ) {
        self.recorder = MeasurementRecorder(session: session)
        self.motion = motion
        self.location = location
        self.availability = availability
        self.hertz = hertz
        self.persist = persist
    }

    // MARK: - Lifecycle

    func start() {
        startLocation()
        syncMotion()
    }

    func stop() {
        motionTask?.cancel()
        motionTask = nil
        locationTask?.cancel()
        locationTask = nil
    }

    // MARK: - The one button

    func press() {
        apply(recorder.handle(.press(at: Date())))
    }

    func discard() {
        apply(recorder.handle(.discard))
    }

    func confirmOnScreen() {
        apply(recorder.handle(.confirmOnScreen))
    }

    // MARK: - Sensors

    /// Motion runs only while a measurement could be trusted.
    ///
    /// This is what makes ``SensorAvailability/blocker`` more than a label. CoreMotion will
    /// accept a request for the true-north reference frame without location services and
    /// then deliver attitudes that are not referenced to true north, with nothing in the
    /// frame to say so — so the guard has to be on this side, before the sensor is ever
    /// started.
    private func syncMotion() {
        if availability.canMeasure {
            guard motionTask == nil else { return }
            motionTask = Task { [weak self] in
                guard let source = self?.motion, let hertz = self?.hertz else { return }
                for await frame in source.frames(hertz: hertz) {
                    guard let self else { break }
                    self.ingest(frame)
                }
            }
        } else {
            motionTask?.cancel()
            motionTask = nil
            livePlane = nil
            liveLine = nil
        }
    }

    private func startLocation() {
        guard locationTask == nil else { return }
        locationTask = Task { [weak self] in
            guard let source = self?.location else { return }
            for await update in source.updates() {
                guard let self else { break }
                self.ingest(update)
            }
        }
    }

    private func ingest(_ frame: MotionFrame) {
        magnetometer = frame.magnetometer
        refreshContext()
        apply(recorder.handle(.motion(frame.sample)))
        refreshLiveAttitude(frame.sample)
    }

    private func ingest(_ update: LocationUpdate) {
        switch update {
        case .position(let position):
            self.position = position
            refreshContext()

        case .heading(let declination, let accuracy):
            // A heading that could not support a declination still carries an accuracy
            // worth recording, and vice versa, so neither is made conditional on the other.
            if let declination { self.declination = declination }
            headingAccuracy = accuracy
            refreshContext()

        case .authorization(let authorization):
            availability.locationAuthorization = authorization
            syncMotion()
        }
    }

    /// Rebuilds the context and hands it over, but only when it has actually changed.
    ///
    /// Called from the motion stream, so at the sampling rate. The recorder only stores
    /// the context, so pushing it every frame would be harmless and wasteful; the
    /// comparison keeps it to the frames where something moved.
    private func refreshContext() {
        let environment = SensorMapping.magneticEnvironment(
            magnetometer: magnetometer,
            headingAccuracy: headingAccuracy
        )
        let context = MeasurementContext(
            location: position,
            magneticEnvironment: environment,
            declination: declination
        )
        magneticAssessment = environment.map { MagneticAssessment.assess($0) }
        guard context != pushedContext else { return }
        pushedContext = context
        apply(recorder.handle(.contextUpdate(context)))
    }

    private func refreshLiveAttitude(_ sample: MotionSample) {
        switch recorder.session.target {
        case .plane:
            livePlane = recorder.session.geometry.plane(from: sample.attitude)
            liveLine = nil
        case .lineation:
            livePlane = nil
            liveLine = recorder.session.geometry.line(from: sample.attitude)
        }
    }

    private func apply(_ outcome: MeasurementRecorder.Outcome) {
        if case .saved(let record) = outcome {
            persist(record)
            lastSaved = record
            savedCount += 1
        }
        stage = recorder.stage
    }
}
