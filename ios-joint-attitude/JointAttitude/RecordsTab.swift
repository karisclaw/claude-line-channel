import SwiftUI
import SwiftData
import OrientationCore
import FieldRecord
import FieldRecordStore
import FieldExport
import FieldUI

struct RecordsTab: View {

    let app: AppModel

    @Query(sort: \StoredProject.createdAt, order: .reverse) private var projects: [StoredProject]
    @State private var doomed: StoredProject?

    var body: some View {
        NavigationStack {
            List {
                ForEach(projects) { project in
                    Section {
                        ForEach(project.stations.sorted { $0.createdAt < $1.createdAt }) { station in
                            NavigationLink {
                                StationView(app: app, station: station)
                            } label: {
                                StationRow(station: station, isCurrent: station.id == app.station?.id)
                            }
                        }
                        Button("新增測站", systemImage: "plus") { app.addStation(to: project) }
                        ExportLink(
                            title: "匯出整個專案",
                            stations: project.stations,
                            context: MeasurementCSV.Context(projectName: project.name)
                        )
                    } header: {
                        HStack {
                            NameField(title: "專案名稱", name: project.name) {
                                app.rename(project, to: $0)
                            }
                            .font(.headline)
                            Button("刪除專案", systemImage: "trash", role: .destructive) {
                                doomed = project
                            }
                            .labelStyle(.iconOnly)
                        }
                        .textCase(nil)
                    }
                }
            }
            .navigationTitle("紀錄")
            .toolbar {
                Button("新增專案", systemImage: "folder.badge.plus") { app.addProject() }
            }
            .confirmationDialog(
                "刪除「\(doomed?.name ?? "")」與其中所有量測？",
                isPresented: Binding(get: { doomed != nil }, set: { if !$0 { doomed = nil } }),
                titleVisibility: .visible
            ) {
                Button("刪除", role: .destructive) {
                    if let doomed { app.delete(doomed) }
                    doomed = nil
                }
            }
        }
    }
}

private struct StationRow: View {

    let station: StoredStation
    let isCurrent: Bool

    var body: some View {
        HStack {
            Text(station.name)
            if isCurrent {
                Text("目前測站")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text("\(station.measurements.count) 筆")
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }
}

/// Commits when editing ends rather than on every keystroke, each of which would be a
/// write to the store.
private struct NameField: View {

    let title: String
    let name: String
    let commit: (String) -> Void

    @State private var draft = ""
    @FocusState private var isEditing: Bool

    var body: some View {
        TextField(title, text: $draft)
            .focused($isEditing)
            .onAppear { draft = name }
            .onChange(of: name) { _, new in draft = new }
            .onSubmit(save)
            .onChange(of: isEditing) { _, editing in if !editing { save() } }
            .onDisappear(perform: save)
    }

    private func save() {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            draft = name
        } else if trimmed != name {
            commit(trimmed)
        }
    }
}

private struct StationView: View {

    let app: AppModel
    let station: StoredStation

    @Environment(\.dismiss) private var dismiss
    @State private var confirmsDelete = false

    private var measurements: [StoredMeasurement] {
        station.measurements.sorted { $0.timestamp > $1.timestamp }
    }

    var body: some View {
        let measurements = measurements
        List {
            Section {
                NameField(title: "測站名稱", name: station.name) { app.rename(station, to: $0) }
                if station.id == app.station?.id {
                    Label("目前量測存到這裡", systemImage: "checkmark.circle")
                        .foregroundStyle(.secondary)
                } else {
                    Button("改在這個測站量測", systemImage: "mappin.and.ellipse") {
                        app.select(station)
                    }
                }
                ExportLink(
                    title: "匯出這個測站",
                    stations: [station],
                    context: MeasurementCSV.Context(
                        projectName: station.project?.name, stationName: station.name
                    )
                )
            }
            Section("量測") {
                if measurements.isEmpty {
                    Text("還沒有量測").foregroundStyle(.secondary)
                }
                ForEach(measurements) { stored in
                    NavigationLink {
                        MeasurementEditor(app: app, stored: stored)
                    } label: {
                        MeasurementRow(record: stored.record, timestamp: stored.timestamp)
                    }
                }
                .onDelete { offsets in app.delete(offsets.map { measurements[$0] }) }
            }
            Section {
                Button("刪除測站", role: .destructive) { confirmsDelete = true }
            }
        }
        .navigationTitle(station.name)
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(
            "刪除「\(station.name)」與其中 \(measurements.count) 筆量測？",
            isPresented: $confirmsDelete,
            titleVisibility: .visible
        ) {
            Button("刪除", role: .destructive) {
                dismiss()
                app.delete(station)
            }
        }
    }
}

private struct MeasurementRow: View {

    let record: MeasurementRecord?
    let timestamp: Date

    var body: some View {
        if let record {
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(record.plane.map(AttitudeText.plane)
                         ?? record.lineation.map { "線 " + AttitudeText.line($0) } ?? "—")
                        .font(.body.weight(.semibold))
                        .monospacedDigit()
                    Text(record.discontinuityType.label)
                    Spacer()
                    Text(timestamp, format: .dateTime.month().day().hour().minute())
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let caution = caution(for: record) {
                    Text(caution)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
        } else {
            Text("這筆資料無法讀取").foregroundStyle(.red)
        }
    }

    /// Anything that would make a reader doubt the row stays on the row: a warning seen
    /// only at the moment of measuring is a warning nobody sees.
    private func caution(for record: MeasurementRecord) -> String? {
        if let environment = record.magneticEnvironment,
           MagneticAssessment.assess(environment).isDisturbed {
            return "量測時磁場受干擾，方位不可信"
        }
        if let deviation = record.angularStandardDeviation, deviation > 2 {
            return String(format: "取樣分散 %.1f°", deviation)
        }
        return nil
    }
}

/// Writes the file when tapped, then offers it, so what is shared is never out of date.
private struct ExportLink: View {

    let title: String
    let stations: [StoredStation]
    let context: MeasurementCSV.Context

    @State private var file: ExportedFile?
    @State private var problem: String?

    private struct ExportedFile: Identifiable {
        let url: URL
        var id: URL { url }
    }

    var body: some View {
        Button(title, systemImage: "square.and.arrow.up", action: export)
            .disabled(stations.allSatisfy(\.measurements.isEmpty))
            .sheet(item: $file) { ShareSheet(url: $0.url) }
            .alert(
                "匯出",
                isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })
            ) {
                Button("知道了", role: .cancel) {}
            } message: {
                Text(problem ?? "")
            }
    }

    private func export() {
        var rows: [[String]] = []
        var unreadable = 0
        for station in stations.sorted(by: { $0.createdAt < $1.createdAt }) {
            let place = MeasurementCSV.Context(
                projectName: context.projectName, stationName: station.name
            )
            for stored in station.measurements.sorted(by: { $0.timestamp < $1.timestamp }) {
                guard let record = stored.record else { unreadable += 1; continue }
                rows.append(MeasurementCSV.row(for: record, context: place))
            }
        }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(MeasurementCSV.filename(context: context, date: Date()))
        do {
            try CSV.document(header: MeasurementCSV.header, rows: rows)
                .write(to: url, atomically: true, encoding: .utf8)
        } catch {
            problem = "無法建立檔案：\(error.localizedDescription)"
            return
        }
        // An export that leaves rows out has to say so, and before it is sent anywhere.
        if unreadable > 0 {
            problem = "有 \(unreadable) 筆無法讀取，沒有匯出。"
        } else {
            file = ExportedFile(url: url)
        }
    }
}

private struct ShareSheet: UIViewControllerRepresentable {

    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
