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

    /// The attitude as it is right now, read through the current placement. Refreshed a
    /// few times a second: the eye cannot follow fifty, and redrawing at that rate would
    /// only spend the battery.
    private(set) var livePlane: PlaneOrientation?
    private(set) var liveLine: LineOrientation?

    /// The latest magnetic verdict, so the screen can show a disturbance before a
    /// measurement is taken rather than only after one.
    private(set) var magneticAssessment: MagneticAssessment?

    var geometry: MeasurementGeometry {
        get { recorder.session.geometry }
        set { recorder.session.geometry = newValue }
    }

    var target: MeasurementTarget {
        get { recorder.session.target }
        set {
            recorder.reset()
            recorder.session.target = newValue
            stage = recorder.stage
        }
    }

    /// The kind of discontinuity the next measurement will be recorded as.
    var discontinuityType: DiscontinuityType = .joint {
        didSet {
            guard discontinuityType != oldValue,
                  var previous = recorder.session.lastRecord else { return }
            previous.discontinuityType = discontinuityType
            // A thickness describes the zone it was measured on, not whatever comes next.
            previous.isrm.zoneThicknessMetres = nil
            recorder.session.lastRecord = previous
        }
    }

    /// Written on every record, so an export says who measured.
    var observer = ""

    // MARK: - Dependencies

    private var recorder: MeasurementRecorder
    private let motion: any MotionSource
    private let location: any LocationSource
    private let hertz: Double

    /// Called with every finished measurement. Set by the owner, which knows the station.
    @ObservationIgnored var onSave: @MainActor (MeasurementRecord) -> Void = { _ in }

    /// Called when something happened that has to be felt rather than seen.
    @ObservationIgnored var onOutcome: @MainActor (MeasurementRecorder.Outcome) -> Void = { _ in }

    private var motionTask: Task<Void, Never>?
    private var locationTask: Task<Void, Never>?

    // The context is assembled from two streams, so each half is kept and the whole is
    // rebuilt whenever either changes.
    private var magnetometer: MagneticEnvironment?
    private var headingAccuracy: Double?
    private var declination: MagneticDeclination?
    private var position: MeasurementLocation?
    private var pushedContext: MeasurementContext = .unknown
    private var lastReadout: TimeInterval = -.infinity
    private var gravityFaults = 0

    init(
        session: FieldSessionState,
        motion: any MotionSource,
        location: any LocationSource,
        availability: SensorAvailability,
        hertz: Double = 50
    ) {
        self.recorder = MeasurementRecorder(session: session)
        self.motion = motion
        self.location = location
        self.availability = availability
        self.hertz = hertz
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
        // A burst cannot be resumed across the gap. A finished one waiting for a decision
        // can still be decided, so it stays.
        switch recorder.stage {
        case .settling, .collecting:
            recorder.reset()
            stage = recorder.stage
        case .idle, .review, .saved:
            break
        }
    }

    /// Moves on to another station. What was being measured there stays there; what was
    /// last recorded at the new one is what the next measurement inherits from.
    func move(projectID: UUID, stationID: UUID, lastRecord: MeasurementRecord?) {
        recorder.reset()
        recorder.session.projectID = projectID
        recorder.session.stationID = stationID
        recorder.session.lastRecord = lastRecord
        if let lastRecord { discontinuityType = lastRecord.discontinuityType }
        stage = recorder.stage
    }

    /// Keeps the inherited description in step with an edit made in the record list.
    func recordWasEdited(_ record: MeasurementRecord) {
        guard recorder.session.lastRecord?.id == record.id else { return }
        recorder.session.lastRecord = record
        discontinuityType = record.discontinuityType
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
        // Ten in a row, so that one odd frame while the sensors settle is not a verdict.
        gravityFaults = (frame.gravityDisagreement ?? 0) > 5 ? gravityFaults + 1 : 0
        if gravityFaults >= 10 {
            availability.attitudeAgreesWithGravity = false
            recorder.reset()
            stage = recorder.stage
            syncMotion()
            return
        }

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
        let assessment = environment.map { MagneticAssessment.assess($0) }
        if assessment != magneticAssessment { magneticAssessment = assessment }
        guard context != pushedContext else { return }
        pushedContext = context
        apply(recorder.handle(.contextUpdate(context)))
    }

    private func refreshLiveAttitude(_ sample: MotionSample) {
        guard abs(sample.timestamp - lastReadout) >= 0.15 else { return }
        lastReadout = sample.timestamp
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
        if case .saved(var record) = outcome {
            record.discontinuityType = discontinuityType
            record.observer = observer.isEmpty ? nil : observer
            recorder.session.lastRecord = record
            onSave(record)
        }
        // Compared first: this runs at the sampling rate, and assigning an equal value
        // would still redraw the screen.
        if stage != recorder.stage { stage = recorder.stage }
        onOutcome(outcome)
    }
}
