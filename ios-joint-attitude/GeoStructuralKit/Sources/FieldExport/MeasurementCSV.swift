import Foundation
import OrientationCore
import FieldRecord

/// The field notebook as a spreadsheet.
///
/// Until there is an export, every measurement is trapped on the phone, and an app that
/// cannot give the data back is not a field tool whatever else it does. This is the
/// smallest form of that — one row per measurement, everything the record holds — and it
/// is deliberately the first one, because CSV is the format every downstream program
/// reads, including the ones a geologist already has.
public enum MeasurementCSV {

    /// Where the measurements came from. Not on the record itself, because a record
    /// belongs to a station and the station holds the name — but an exported row has to
    /// be self-describing, or two files cannot be concatenated.
    public struct Context: Equatable, Sendable {

        public var projectName: String?
        public var stationName: String?

        public init(projectName: String? = nil, stationName: String? = nil) {
            self.projectName = projectName
            self.stationName = stationName
        }

        public static let none = Context()
    }

    /// One column, as a name and the function that produces it.
    ///
    /// Bound together on purpose: a header and a row built from two separate lists drift
    /// the moment a field is inserted, and the failure is silent — every value lands under
    /// the wrong heading, which is worse than no export at all. Here they cannot drift,
    /// because there is only one list.
    public struct Column: Sendable {

        public let name: String
        public let value: @Sendable (MeasurementRecord, Context) -> String

        public init(
            _ name: String,
            _ value: @escaping @Sendable (MeasurementRecord, Context) -> String
        ) {
            self.name = name
            self.value = value
        }
    }

    public static let columns: [Column] = [
        // Identity and provenance
        Column("project") { _, context in context.projectName ?? "" },
        Column("station") { _, context in context.stationName ?? "" },
        Column("measurement_id") { record, _ in record.id.uuidString },
        Column("timestamp_iso8601") { record, _ in iso8601(record.timestamp) },
        Column("mode") { record, _ in record.mode.rawValue },
        // Nothing in a dip/dip-direction pair reveals the convention that produced it, so
        // the version travels with every row.
        Column("convention_version") { record, _ in String(record.conventionVersion) },

        // Attitude
        Column("dip_deg") { record, _ in number(record.plane?.dip, 1) },
        Column("dip_direction_deg") { record, _ in number(record.plane?.dipDirection, 1) },
        // Right-hand-rule strike, derived rather than stored. Included because half the
        // literature and most old field notebooks are written in strike/dip.
        Column("strike_rhr_deg") { record, _ in number(record.plane?.strike, 1) },
        Column("plunge_deg") { record, _ in number(record.lineation?.plunge, 1) },
        Column("trend_deg") { record, _ in number(record.lineation?.trend, 1) },
        // The one thing a dip/dip-direction pair cannot hold: which face of a vertical
        // joint the phone was held against.
        Column("measured_face_azimuth_deg") { record, _ in
            number(record.measuredFaceAzimuth, 1)
        },

        // How good the reading is
        Column("angular_sd_deg") { record, _ in number(record.angularStandardDeviation, 2) },
        Column("sample_count") { record, _ in integer(record.sampleCount) },
        Column("device_placement") { record, _ in record.geometry.placement.rawValue },
        Column("device_edge") { record, _ in record.geometry.edge.rawValue },

        // The magnetic environment, which is what says whether the azimuth can be trusted
        Column("magnetic_field_uT") { record, _ in
            number(record.magneticEnvironment?.fieldStrength, 1)
        },
        Column("magnetic_accuracy") { record, _ in
            record.magneticEnvironment.map { String($0.accuracy.rawValue) } ?? ""
        },
        Column("heading_accuracy_deg") { record, _ in
            number(record.magneticEnvironment?.headingAccuracy, 1)
        },
        Column("magnetic_verdict") { record, _ in
            record.magneticEnvironment.map { MagneticAssessment.assess($0).verdict.rawValue } ?? ""
        },
        // Positive east. Kept so a reading can be converted back to the magnetic azimuth
        // that a compass in the same spot would have shown.
        Column("declination_east_deg") { record, _ in
            number(record.declination?.degreesEast, 2)
        },

        // Where
        Column("latitude") { record, _ in number(record.location?.latitude, 6) },
        Column("longitude") { record, _ in number(record.location?.longitude, 6) },
        Column("altitude_m") { record, _ in number(record.location?.altitude, 1) },
        // The usable accuracy, so a row never carries `-1` where a reader expects metres.
        Column("horizontal_accuracy_m") { record, _ in
            number(record.location?.usableHorizontalAccuracy, 1)
        },

        // Geology
        Column("discontinuity_type") { record, _ in record.discontinuityType.storageKey },
        Column("survey_geometry") { record, _ in record.surveyGeometry?.kindName ?? "" },

        // ISRM descriptors. Each observation that can be either measured or estimated gets
        // two columns — the measured value and the class — because the record keeps that
        // distinction deliberately and flattening it would lose which one it was.
        Column("isrm_roughness_class") { record, _ in
            record.isrm.roughness.map { String($0.isrmClass) } ?? ""
        },
        Column("isrm_jrc") { record, _ in integer(record.isrm.jrc?.value) },
        Column("aperture_mm") { record, _ in number(record.isrm.aperture?.millimetres, 2) },
        Column("aperture_class") { record, _ in
            record.isrm.aperture?.apertureClass?.rawValue ?? ""
        },
        Column("infilling") { record, _ in record.isrm.infilling?.material.rawValue ?? "" },
        Column("infilling_thickness_mm") { record, _ in
            number(record.isrm.infilling?.thicknessMillimetres, 1)
        },
        Column("weathering") { record, _ in record.isrm.weathering?.rawValue ?? "" },
        // Qualified, never a bare roman numeral: III on the unfilled table and III on the
        // filled one are different observations.
        Column("seepage") { record, _ in record.isrm.seepage?.qualifiedDescription ?? "" },
        Column("persistence_m") { record, _ in number(record.isrm.persistence?.metres, 2) },
        Column("persistence_class") { record, _ in
            record.isrm.persistence?.persistenceClass?.rawValue ?? ""
        },
        Column("spacing_mm") { record, _ in number(record.isrm.spacing?.millimetres, 1) },
        Column("spacing_class") { record, _ in
            record.isrm.spacing?.spacingClass?.rawValue ?? ""
        },
        Column("termination") { record, _ in record.isrm.termination?.rawValue ?? "" },
        Column("zone_thickness_m") { record, _ in number(record.isrm.zoneThicknessMetres, 2) },

        // Bookkeeping
        Column("joint_set_id") { record, _ in record.jointSetID?.uuidString ?? "" },
        Column("observer") { record, _ in record.observer ?? "" },
        Column("notes") { record, _ in record.notes ?? "" },
        Column("photo_count") { record, _ in String(record.photos.count) }
    ]

    public static var header: [String] { columns.map(\.name) }

    public static func row(
        for record: MeasurementRecord,
        context: Context = .none
    ) -> [String] {
        columns.map { $0.value(record, context) }
    }

    public static func document(
        _ records: [MeasurementRecord],
        context: Context = .none,
        byteOrderMark: Bool = true
    ) -> String {
        CSV.document(
            header: header,
            rows: records.map { row(for: $0, context: context) },
            byteOrderMark: byteOrderMark
        )
    }

    /// A filename a geologist can recognize in a share sheet six weeks later.
    public static func filename(
        context: Context = .none,
        date: Date,
        calendar: Calendar = Calendar(identifier: .gregorian)
    ) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        let stamp = String(
            format: "%04d-%02d-%02d",
            components.year ?? 0,
            components.month ?? 0,
            components.day ?? 0
        )
        let parts = [context.projectName, context.stationName]
            .compactMap { $0 }
            .map(sanitize)
            .filter { !$0.isEmpty }
        return (parts + [stamp]).joined(separator: "_") + ".csv"
    }

    // MARK: - Formatting

    /// Absent is empty, never a zero and never the word "nil".
    ///
    /// A zero where a reading is missing is the single most dangerous thing an export can
    /// do here: a dip of 0 is a horizontal joint, which is a real and meaningful
    /// measurement, so it cannot also mean "not recorded".
    private static func number(_ value: Double?, _ decimals: Int) -> String {
        guard let value, value.isFinite else { return "" }
        // `String(format:)` with no locale uses a dot, whatever the phone's region is.
        // A comma as the decimal separator inside a comma-separated file would be quoted
        // correctly and still read wrong by half the tools downstream.
        return String(format: "%.\(decimals)f", value)
    }

    private static func integer(_ value: Int?) -> String {
        value.map(String.init) ?? ""
    }

    /// Keeps a filename to characters that survive every filesystem and share sheet.
    private static func sanitize(_ name: String) -> String {
        let allowed = name.unicodeScalars.map { scalar -> Character in
            if CharacterSet.alphanumerics.contains(scalar) { return Character(scalar) }
            return "-"
        }
        return String(allowed)
            .split(separator: "-", omittingEmptySubsequences: true)
            .joined(separator: "-")
    }

    /// A fresh formatter per call rather than one shared instance.
    ///
    /// `ISO8601DateFormatter` is a class and not `Sendable`, so a `static let` holding one
    /// is rejected outright in language mode 6. Asserting it safe with
    /// `nonisolated(unsafe)` would most likely hold — Foundation's formatters are
    /// documented as thread-safe for formatting — but an export runs once per share over a
    /// few hundred rows at most, so an allocation per row buys correctness that needs no
    /// argument to defend.
    private static func iso8601(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }
}
