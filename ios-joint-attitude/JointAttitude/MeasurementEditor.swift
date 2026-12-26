import SwiftUI
import OrientationCore
import FieldRecord
import FieldRecordStore
import FieldUI

/// One measurement: what was read, which cannot be changed, and how it is described,
/// which can.
struct MeasurementEditor: View {

    let app: AppModel
    let stored: StoredMeasurement

    @State private var draft: MeasurementRecord?

    var body: some View {
        Group {
            if let record = Binding($draft) {
                form(record)
            } else {
                ContentUnavailableView("這筆資料無法讀取", systemImage: "exclamationmark.triangle")
            }
        }
        .navigationTitle("量測內容")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if draft == nil { draft = stored.record } }
        .onDisappear {
            if let draft, draft != stored.record { app.update(stored, with: draft) }
        }
    }

    private func form(_ record: Binding<MeasurementRecord>) -> some View {
        Form {
            reading(record.wrappedValue)
            Section("類型") {
                TypeMenu(selection: record.discontinuityType)
                if record.wrappedValue.discontinuityType.isZone
                    || record.wrappedValue.isrm.zoneThicknessMetres != nil {
                    NumberField(title: "帶厚度", unit: "m", value: record.isrm.zoneThicknessMetres)
                }
            }
            DescriptionSections(description: record.isrm)
            let issues = record.wrappedValue.isrm.inconsistencies(
                for: record.wrappedValue.discontinuityType
            )
            if !issues.isEmpty {
                Section {
                    ForEach(issues, id: \.label) {
                        Label($0.label, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    }
                }
            }
            Section("備註") {
                TextField("備註", text: record.notes.orEmpty, axis: .vertical)
                    .lineLimit(3...)
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func reading(_ record: MeasurementRecord) -> some View {
        Section("讀數") {
            if let plane = record.plane {
                LabeledContent("傾角／傾向", value: AttitudeText.plane(plane))
                LabeledContent("象限記法", value: plane.quadrantDescription)
            }
            if let line = record.lineation {
                LabeledContent("傾沒角／傾沒方位", value: AttitudeText.line(line))
                LabeledContent("象限記法", value: line.quadrantDescription)
            }
            if let deviation = record.angularStandardDeviation, let count = record.sampleCount {
                LabeledContent("取樣分散", value: String(format: "±%.2f°（%d 次）", deviation, count))
            }
            LabeledContent(
                record.plane == nil ? "對齊邊" : "貼合面",
                value: record.plane == nil
                    ? record.geometry.edge.label : record.geometry.placement.label
            )
            if let strength = record.magneticEnvironment?.fieldStrength {
                LabeledContent("磁場強度", value: String(format: "%.0f µT", strength))
            }
            if let declination = record.declination {
                LabeledContent("磁偏角", value: String(format: "%+.1f°（東為正）", declination.degreesEast))
            }
            if let location = record.location, let accuracy = location.usableHorizontalAccuracy {
                LabeledContent(
                    "位置",
                    value: String(
                        format: "%.5f, %.5f（±%.0f m）",
                        location.latitude, location.longitude, accuracy
                    )
                )
            }
        }
    }
}

/// The ISRM fields. Every one may be left out, and says so rather than defaulting.
private struct DescriptionSections: View {

    @Binding var description: DiscontinuityDescription

    var body: some View {
        Section("表面") {
            OptionPicker(
                title: "粗糙度", options: RoughnessClass.allCases,
                selection: $description.roughness, label: \.label
            )
            Picker("JRC", selection: $description.jrc) {
                Text("未記錄").tag(JointRoughnessCoefficient?.none)
                ForEach(Array(JointRoughnessCoefficient.validRange), id: \.self) { value in
                    Text("\(value)").tag(JointRoughnessCoefficient(value))
                }
            }
            OptionPicker(
                title: "風化程度", options: WeatheringGrade.allCases,
                selection: $description.weathering, label: \.label
            )
        }
        Section("張開度與充填") {
            NumberField(title: "張開度（量測）", unit: "mm", value: measuredAperture)
            OptionPicker(
                title: "張開度（目估）", options: ApertureClass.derivable,
                selection: estimatedAperture, label: \.label
            )
            OptionPicker(
                title: "充填物", options: InfillingMaterial.allCases,
                selection: material, label: \.label
            )
            if let infilling = description.infilling, infilling.material != .clean {
                NumberField(title: "充填厚度", unit: "mm", value: infillingThickness)
            }
            OptionPicker(
                title: "含水",
                options: SeepageObservation.options(
                    filled: description.impliedSeepageScaleUsesFilledTable ?? false
                ),
                selection: $description.seepage, label: \.label
            )
        }
        Section("幾何") {
            NumberField(title: "延續性（量測）", unit: "m", value: measuredPersistence)
            OptionPicker(
                title: "延續性（目估）", options: PersistenceClass.allCases,
                selection: estimatedPersistence, label: \.label
            )
            NumberField(title: "間距（量測）", unit: "mm", value: measuredSpacing)
            OptionPicker(
                title: "間距（目估）", options: SpacingClass.allCases,
                selection: estimatedSpacing, label: \.label
            )
            OptionPicker(
                title: "端點", options: TerminationType.allCases,
                selection: $description.termination, label: \.label
            )
        }
    }

    // A measured value and an estimated class are one observation made two ways, so
    // entering either replaces the other.

    private var measuredAperture: Binding<Double?> {
        Binding(
            get: { description.aperture?.millimetres },
            set: { description.aperture = $0.map { .measured(millimetres: $0) } }
        )
    }

    private var estimatedAperture: Binding<ApertureClass?> {
        Binding(
            get: { if case .estimated(let value) = description.aperture { value } else { nil } },
            set: { description.aperture = $0.map { .estimated($0) } }
        )
    }

    private var measuredPersistence: Binding<Double?> {
        Binding(
            get: { description.persistence?.metres },
            set: { description.persistence = $0.map { .measured(metres: $0) } }
        )
    }

    private var estimatedPersistence: Binding<PersistenceClass?> {
        Binding(
            get: { if case .estimated(let value) = description.persistence { value } else { nil } },
            set: { description.persistence = $0.map { .estimated($0) } }
        )
    }

    private var measuredSpacing: Binding<Double?> {
        Binding(
            get: { description.spacing?.millimetres },
            set: { description.spacing = $0.map { .measured(millimetres: $0) } }
        )
    }

    private var estimatedSpacing: Binding<SpacingClass?> {
        Binding(
            get: { if case .estimated(let value) = description.spacing { value } else { nil } },
            set: { description.spacing = $0.map { .estimated($0) } }
        )
    }

    /// Changing between clean and filled changes which seepage table applies, so a rating
    /// from the other table is dropped rather than left to mean something else.
    private var material: Binding<InfillingMaterial?> {
        Binding(
            get: { description.infilling?.material },
            set: { new in
                description.infilling = new.map {
                    Infilling(
                        material: $0,
                        thicknessMillimetres: $0 == .clean
                            ? nil : description.infilling?.thicknessMillimetres,
                        notes: description.infilling?.notes
                    )
                }
                if description.seepageScaleMismatch() != nil { description.seepage = nil }
            }
        )
    }

    private var infillingThickness: Binding<Double?> {
        Binding(
            get: { description.infilling?.thicknessMillimetres },
            set: { description.infilling?.thicknessMillimetres = $0 }
        )
    }
}

private struct OptionPicker<Option: Hashable>: View {

    let title: String
    let options: [Option]
    @Binding var selection: Option?
    let label: (Option) -> String

    var body: some View {
        Picker(title, selection: $selection) {
            Text("未記錄").tag(Option?.none)
            ForEach(options, id: \.self) { option in
                Text(label(option)).tag(Option?.some(option))
            }
        }
    }
}

private struct NumberField: View {

    let title: String
    let unit: String
    @Binding var value: Double?

    var body: some View {
        LabeledContent(title) {
            HStack {
                TextField("未記錄", value: checked, format: .number)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                Text(unit).foregroundStyle(.secondary)
            }
        }
    }

    /// A length cannot be negative.
    private var checked: Binding<Double?> {
        Binding(get: { value }, set: { value = $0.flatMap { $0 >= 0 ? $0 : nil } })
    }
}

private extension Binding where Value == String? {
    var orEmpty: Binding<String> {
        Binding<String>(
            get: { wrappedValue ?? "" },
            set: { wrappedValue = $0.isEmpty ? nil : $0 }
        )
    }
}
