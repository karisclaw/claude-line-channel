import SwiftUI
import SwiftData
import OrientationCore
import FieldRecord
import FieldRecordStore
import FieldExport

/// What has been recorded, and the way it gets off the phone.
///
/// Both halves are what turn the measuring screen into a field tool. Without a list there
/// is no way to tell whether a press actually saved, or to find the reading taken by
/// accident with the phone in a pocket. Without an export the measurements stay on the
/// phone, which for field work is the same as not having taken them.
struct MeasurementListView: View {

    @Environment(\.modelContext) private var context

    let station: StoredStation

    @State private var exportURL: URL?
    @State private var exportFailure: String?

    private var measurements: [StoredMeasurement] {
        station.measurements.sorted { $0.timestamp > $1.timestamp }
    }

    var body: some View {
        List {
            Section("測站") {
                // Written through `apply(_:)`, never field by field: the stored record is
                // the source of truth and the loose columns beside it exist only so
                // predicates have something to sort on. `apply` is the one place allowed
                // to write both, which is what keeps them from drifting apart.
                TextField("測站名稱", text: Binding(
                    get: { station.name },
                    set: { newValue in
                        var record = station.record
                        record.name = newValue
                        station.apply(record)
                    }
                ))
                if let project = station.project {
                    TextField("專案名稱", text: Binding(
                        get: { project.name },
                        set: { newValue in
                            var record = project.record
                            record.name = newValue
                            project.apply(record)
                        }
                    ))
                }
            }

            Section("匯出") {
                if let exportURL {
                    ShareLink(item: exportURL) {
                        Label("分享 CSV（\(measurements.count) 筆）", systemImage: "square.and.arrow.up")
                    }
                    .disabled(measurements.isEmpty)
                } else if let exportFailure {
                    Label(exportFailure, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                } else {
                    ProgressView()
                }
                Text("UTF-8 含 BOM，Excel 可直接開啟中文。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("量測") {
                if measurements.isEmpty {
                    Text("還沒有任何量測")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(measurements) { stored in
                        MeasurementRow(stored: stored)
                    }
                    .onDelete(perform: delete)
                }
            }
        }
        .navigationTitle("紀錄")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { EditButton() }
        .onAppear(perform: refreshExport)
        // Regenerated rather than built on demand, so the share sheet never hands over
        // yesterday's file. Rebuilding a few dozen rows costs nothing.
        .onChange(of: measurements.count) { _, _ in refreshExport() }
        .onChange(of: station.name) { _, _ in refreshExport() }
    }

    private func delete(at offsets: IndexSet) {
        let doomed = offsets.map { measurements[$0] }
        for measurement in doomed {
            context.delete(measurement)
        }
        try? context.save()
        refreshExport()
    }

    /// Writes the CSV to a temporary file for the share sheet.
    ///
    /// A file rather than a string, because a share sheet given a string offers to paste
    /// it into Messages, while a file with a name offers AirDrop, Files and Mail — which
    /// is what getting data off a phone in the field actually looks like.
    private func refreshExport() {
        let projectName = station.project?.name
        let context = MeasurementCSV.Context(
            projectName: projectName,
            stationName: station.name
        )
        let records = measurements.map(\.record)
        let document = MeasurementCSV.document(records, context: context)
        let name = MeasurementCSV.filename(context: context, date: Date())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)

        do {
            try document.write(to: url, atomically: true, encoding: .utf8)
            exportURL = url
            exportFailure = nil
        } catch {
            exportURL = nil
            exportFailure = "無法建立匯出檔：\(error.localizedDescription)"
        }
    }
}

/// One measurement, as a field notebook line.
private struct MeasurementRow: View {

    let stored: StoredMeasurement

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(attitude)
                    .font(.system(.body, design: .rounded).weight(.semibold))
                    .monospacedDigit()
                Spacer()
                Text(stored.timestamp, format: .dateTime.hour().minute())
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            HStack(spacing: 8) {
                Text(typeName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let flag {
                    Text(flag)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
        }
    }

    /// Three digits for the azimuth, as a notebook is written.
    private var attitude: String {
        let record = stored.record
        if let plane = record.plane {
            return String(
                format: "%02.0f / %03.0f",
                plane.dip.rounded(),
                GeoAngle.normalizedAzimuth(plane.dipDirection.rounded())
            )
        }
        if let line = record.lineation {
            return String(
                format: "%02.0f → %03.0f",
                line.plunge.rounded(),
                GeoAngle.normalizedAzimuth(line.trend.rounded())
            )
        }
        return "—"
    }

    private var typeName: String {
        stored.discontinuityType?.storageKey ?? stored.discontinuityTypeRaw
    }

    /// Anything that would make a reader doubt the row, shown on the row rather than only
    /// at the moment it was taken — a warning that is only visible for two seconds during
    /// a burst is a warning nobody sees.
    private var flag: String? {
        let record = stored.record
        if let environment = record.magneticEnvironment {
            let verdict = MagneticAssessment.assess(environment).verdict
            if verdict == .disturbed { return "磁場受干擾" }
            if verdict == .marginal { return "磁場邊緣" }
        }
        if let deviation = record.angularStandardDeviation, deviation > 2 {
            return String(format: "分散 %.1f°", deviation)
        }
        return nil
    }
}
