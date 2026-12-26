import Foundation
import Observation
import SwiftData
import UIKit
import OrientationCore
import FieldRecord
import FieldRecordStore
import FieldSession
import FieldSensors

/// Which station is being worked on, and where its measurements go.
@MainActor
@Observable
final class AppModel {

    let flow: MeasureFlowModel
    private(set) var station: StoredStation?

    /// Set when something could not be written. Shown as an alert: a measurement that
    /// silently failed to save is worse than one that was never taken.
    var storageFailure: String?

    @ObservationIgnored private let context: ModelContext
    @ObservationIgnored private let notifier = UINotificationFeedbackGenerator()
    private static let stationKey = "currentStation"

    init(context: ModelContext) {
        self.context = context
        let wiring = SensorSetup.current()
        flow = MeasureFlowModel(
            session: FieldSessionState(projectID: UUID(), stationID: UUID()),
            motion: wiring.motion,
            location: wiring.location,
            availability: wiring.availability
        )
        flow.onSave = { [weak self] record in self?.store(record) }
        flow.onOutcome = { [weak self] outcome in self?.feel(outcome) }
        openLastStation()
    }

    // MARK: - Stations

    /// The station used last time, or any other, or a new one. The app has to be ready
    /// to measure the moment it opens; naming things can wait.
    private func openLastStation() {
        do {
            let stations = try context.fetch(
                FetchDescriptor<StoredStation>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
            )
            let remembered = UserDefaults.standard.string(forKey: Self.stationKey)
            if let station = stations.first(where: { $0.id.uuidString == remembered }) ?? stations.first {
                select(station)
            } else {
                let made = try StoredProject.create(
                    named: "未命名專案", firstStation: "ST-01", at: Date(), in: context
                )
                try context.save()
                select(made.station)
            }
        } catch {
            storageFailure = "無法開啟測站：\(error.localizedDescription)"
        }
    }

    func select(_ station: StoredStation) {
        self.station = station
        UserDefaults.standard.set(station.id.uuidString, forKey: Self.stationKey)
        let latest = station.measurements.max { $0.timestamp < $1.timestamp }
        flow.move(
            projectID: station.project?.id ?? station.id,
            stationID: station.id,
            lastRecord: latest?.record
        )
    }

    func addProject() {
        write("無法新增專案") {
            let made = try StoredProject.create(
                named: "新專案", firstStation: "ST-01", at: Date(), in: context
            )
            select(made.station)
        }
    }

    func addStation(to project: StoredProject) {
        write("無法新增測站") {
            let name = String(format: "ST-%02d", project.stations.count + 1)
            let station = try StoredStation(
                record: StationRecord(name: name, createdAt: Date()), project: project
            )
            context.insert(station)
            select(station)
        }
    }

    func delete(_ station: StoredStation) {
        let wasCurrent = station.id == self.station?.id
        write("無法刪除測站") { context.delete(station) }
        if wasCurrent { openLastStation() }
    }

    func delete(_ project: StoredProject) {
        let holdsCurrent = project.stations.contains { $0.id == station?.id }
        write("無法刪除專案") { context.delete(project) }
        if holdsCurrent { openLastStation() }
    }

    func rename(_ station: StoredStation, to name: String) {
        guard var record = station.record else { return }
        record.name = name
        write("無法更名") { try station.apply(record) }
    }

    func rename(_ project: StoredProject, to name: String) {
        guard var record = project.record else { return }
        record.name = name
        write("無法更名") { try project.apply(record) }
    }

    // MARK: - Measurements

    private func store(_ record: MeasurementRecord) {
        guard let station else {
            storageFailure = "沒有測站，這筆量測沒有存下來。"
            return
        }
        write("這筆量測沒有存下來") {
            context.insert(try StoredMeasurement(record: record, station: station))
        }
    }

    func update(_ stored: StoredMeasurement, with record: MeasurementRecord) {
        write("修改沒有存下來") { try stored.apply(record) }
        flow.recordWasEdited(record)
    }

    func delete(_ measurements: [StoredMeasurement]) {
        write("無法刪除") { measurements.forEach(context.delete) }
    }

    /// Writes the grouping back, so that an export carries each measurement's set.
    func assign(_ sets: [(id: UUID, members: [StoredMeasurement])]) {
        write("分組沒有存下來") {
            for set in sets {
                for stored in set.members {
                    guard var record = stored.record else { continue }
                    record.jointSetID = set.id
                    record.setAssignedAt = Date()
                    try stored.apply(record)
                }
            }
        }
    }

    /// Saved at once rather than left to the autosave: what only exists in memory is lost
    /// to a crash or a flat battery, and there is no second chance at that outcrop.
    private func write(_ failure: String, _ change: () throws -> Void) {
        do {
            try change()
            try context.save()
        } catch {
            storageFailure = "\(failure)：\(error.localizedDescription)"
        }
    }

    // MARK: - Feel

    /// With the phone against the rock the screen may not be visible, so the outcomes
    /// that need telling apart each get their own vibration. Starting gets none: it would
    /// shake the phone just as it is being asked to hold still.
    private func feel(_ outcome: MeasurementRecorder.Outcome) {
        switch outcome {
        case .readyForReview(let pending):
            notifier.notificationOccurred(pending.requiresALook ? .warning : .success)
        case .refusedBlindConfirmation:
            notifier.notificationOccurred(.error)
        case .saved:
            UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
        default:
            break
        }
    }
}
