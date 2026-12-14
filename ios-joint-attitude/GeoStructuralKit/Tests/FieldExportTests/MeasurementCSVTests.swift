import XCTest
import OrientationCore
import FieldRecord
@testable import FieldExport

final class CSVEscapingTests: XCTestCase {

    /// The three characters that force quoting all occur in this app's data: a comma in a
    /// note, a newline from a phone keyboard, a double quote in a lithology description.
    /// Getting any of them wrong shifts every later column of that one row, silently.
    func testOnlyWhatNeedsQuotingIsQuoted() {
        XCTAssertEqual(CSV.escape("joint"), "joint")
        XCTAssertEqual(CSV.escape("42.0"), "42.0")
        XCTAssertEqual(CSV.escape(""), "")
        XCTAssertEqual(CSV.escape("bedding, sheared"), "\"bedding, sheared\"")
        XCTAssertEqual(CSV.escape("line one\nline two"), "\"line one\nline two\"")
        XCTAssertEqual(CSV.escape("so-called \"andesite\""), "\"so-called \"\"andesite\"\"\"")
    }

    /// A round trip through the parser, which is the only honest test of a writer:
    /// comparing its output against a string written by the same hand tests the typing.
    func testEveryAwkwardFieldSurvivesARoundTrip() {
        let awkward = [
            ["plain", "with, comma", "with \"quotes\""],
            ["", "trailing space ", " leading space"],
            ["multi\nline", "cr\r\nlf", "comma,and\"quote\""],
            ["節理", "安山岩，風化", "測站 ST-01"]
        ]
        let document = CSV.document(header: ["a", "b", "c"], rows: awkward)
        XCTAssertEqual(CSV.parse(document), [["a", "b", "c"]] + awkward)
    }

    /// The bug this whole round trip existed to find.
    ///
    /// `"\r\n"` is a **single** `Character` in Swift — one extended grapheme cluster — so
    /// `field.contains("\r")` is false for a field holding a Windows line ending. The
    /// writer let it through unquoted and the parser never saw a row break, so one row
    /// silently became two and every column after it was wrong. Both halves now work in
    /// Unicode scalars, which is the level a byte-oriented format is defined at.
    func testAFieldContainingCRLFIsQuotedAndSurvives() {
        XCTAssertEqual(CSV.escape("before\r\nafter"), "\"before\r\nafter\"")
        XCTAssertEqual(
            CSV.parse(CSV.document(header: ["note"], rows: [["before\r\nafter"]])),
            [["note"], ["before\r\nafter"]]
        )
    }

    /// Excel on Windows reads a BOM-less UTF-8 file as the system code page, which turns
    /// every Chinese character into mojibake. Three bytes buy a file a geologist can open.
    func testTheByteOrderMarkIsPresentByDefaultAndOptional() {
        XCTAssertTrue(CSV.document(header: ["a"], rows: []).hasPrefix("\u{FEFF}"))
        XCTAssertFalse(
            CSV.document(header: ["a"], rows: [], byteOrderMark: false).hasPrefix("\u{FEFF}")
        )
        // And a reader must not hand the mark back as part of the first column name.
        XCTAssertEqual(CSV.parse(CSV.document(header: ["dip"], rows: [])).first, ["dip"])
    }

    func testLineEndingsAreCRLF() {
        let document = CSV.document(header: ["a", "b"], rows: [["1", "2"]], byteOrderMark: false)
        XCTAssertEqual(document, "a,b\r\n1,2\r\n")
    }
}

final class MeasurementCSVTests: XCTestCase {

    private let epoch = Date(timeIntervalSince1970: 1_700_000_000)

    private func record(
        dip: Double = 42,
        dipDirection: Double = 137
    ) -> MeasurementRecord {
        MeasurementRecord(
            id: UUID(uuidString: "11111111-2222-3333-4444-555555555555")!,
            timestamp: epoch,
            mode: .contact,
            plane: PlaneOrientation(dip: dip, dipDirection: dipDirection),
            angularStandardDeviation: 0.42,
            sampleCount: 87,
            magneticEnvironment: MagneticEnvironment(
                fieldStrength: 46.2, accuracy: .high, headingAccuracy: 5
            ),
            declination: MagneticDeclination(degreesEast: -4),
            location: MeasurementLocation(
                latitude: 24.9,
                longitude: 121.1,
                altitude: 312.5,
                horizontalAccuracy: 4,
                verticalAccuracy: 6,
                timestamp: epoch
            ),
            discontinuityType: .bedding,
            observer: "KK"
        )
    }

    /// The header is pinned. Adding or renaming a column is then a deliberate act with a
    /// failing test attached, rather than something that quietly breaks every script
    /// anyone has written against last month's export.
    func testTheHeaderIsStable() {
        XCTAssertEqual(
            MeasurementCSV.header,
            [
                "project", "station", "measurement_id", "timestamp_iso8601", "mode",
                "convention_version",
                "dip_deg", "dip_direction_deg", "strike_rhr_deg", "plunge_deg", "trend_deg",
                "measured_face_azimuth_deg",
                "angular_sd_deg", "sample_count", "device_placement", "device_edge",
                "magnetic_field_uT", "magnetic_accuracy", "heading_accuracy_deg",
                "magnetic_verdict", "declination_east_deg",
                "latitude", "longitude", "altitude_m", "horizontal_accuracy_m",
                "discontinuity_type", "survey_geometry",
                "isrm_roughness_class", "isrm_jrc", "aperture_mm", "aperture_class",
                "infilling", "infilling_thickness_mm", "weathering", "seepage",
                "persistence_m", "persistence_class", "spacing_mm", "spacing_class",
                "termination", "zone_thickness_m",
                "joint_set_id", "observer", "notes", "photo_count"
            ]
        )
    }

    /// Every row has to have exactly as many fields as the header, whatever is missing
    /// from the record. A short row is how a spreadsheet silently shifts columns.
    func testEveryRowMatchesTheHeaderWidth() {
        let records = [
            record(),
            MeasurementRecord(timestamp: epoch, mode: .manual),
            MeasurementRecord(
                timestamp: epoch,
                mode: .contact,
                lineation: LineOrientation(trend: 20, plunge: 35)
            )
        ]
        for record in records {
            XCTAssertEqual(MeasurementCSV.row(for: record).count, MeasurementCSV.header.count)
        }
        let parsed = CSV.parse(MeasurementCSV.document(records))
        for row in parsed {
            XCTAssertEqual(row.count, MeasurementCSV.header.count)
        }
    }

    /// A dip of 0 is a horizontal joint — a real measurement. So "not recorded" can never
    /// also be 0; it has to be empty. This is the single most dangerous thing an export
    /// of this data could get wrong.
    func testMissingIsEmptyAndNeverZero() {
        let bare = MeasurementRecord(timestamp: epoch, mode: .manual)
        let fields = Dictionary(
            uniqueKeysWithValues: zip(MeasurementCSV.header, MeasurementCSV.row(for: bare))
        )
        for column in ["dip_deg", "dip_direction_deg", "plunge_deg", "angular_sd_deg",
                       "sample_count", "latitude", "magnetic_field_uT", "aperture_mm"] {
            XCTAssertEqual(fields[column], "", "\(column) should be empty when absent")
        }

        let horizontal = MeasurementRecord(
            timestamp: epoch,
            mode: .contact,
            plane: PlaneOrientation(dip: 0, dipDirection: 0)
        )
        let horizontalFields = Dictionary(
            uniqueKeysWithValues: zip(MeasurementCSV.header, MeasurementCSV.row(for: horizontal))
        )
        XCTAssertEqual(horizontalFields["dip_deg"], "0.0", "a horizontal joint is a reading")
    }

    func testTheValuesThatMatterLandInTheRightColumns() {
        let context = MeasurementCSV.Context(projectName: "北橫", stationName: "ST-01")
        let fields = Dictionary(
            uniqueKeysWithValues: zip(
                MeasurementCSV.header,
                MeasurementCSV.row(for: record(), context: context)
            )
        )
        XCTAssertEqual(fields["project"], "北橫")
        XCTAssertEqual(fields["station"], "ST-01")
        XCTAssertEqual(fields["dip_deg"], "42.0")
        XCTAssertEqual(fields["dip_direction_deg"], "137.0")
        // Right-hand-rule strike is dip direction − 90, derived rather than stored.
        XCTAssertEqual(fields["strike_rhr_deg"], "47.0")
        XCTAssertEqual(fields["discontinuity_type"], "bedding")
        XCTAssertEqual(fields["sample_count"], "87")
        XCTAssertEqual(fields["angular_sd_deg"], "0.42")
        XCTAssertEqual(fields["declination_east_deg"], "-4.00")
        XCTAssertEqual(fields["magnetic_verdict"], "good")
        XCTAssertEqual(fields["observer"], "KK")
        XCTAssertEqual(fields["timestamp_iso8601"], "2023-11-14T22:13:20Z")
    }

    /// A note with a comma in it is the ordinary case, not the awkward one.
    func testANoteWithPunctuationDoesNotShiftTheRow() {
        var withNote = record()
        withNote.notes = "沿層面剪動，含泥質充填, 約 2 mm"
        let document = MeasurementCSV.document([withNote])
        let parsed = CSV.parse(document)

        XCTAssertEqual(parsed.count, 2)
        XCTAssertEqual(parsed[1].count, MeasurementCSV.header.count)
        let fields = Dictionary(uniqueKeysWithValues: zip(parsed[0], parsed[1]))
        XCTAssertEqual(fields["notes"], "沿層面剪動，含泥質充填, 約 2 mm")
        XCTAssertEqual(fields["dip_deg"], "42.0", "the attitude must survive the note")
    }

    /// The calendar is passed in rather than defaulted here: the app names a file by the
    /// local date, which is what a geologist means by "today's measurements", but a test
    /// that inherited the runner's time zone would pass in Taipei and fail in UTC.
    func testTheFilenameIsRecognizable() {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!

        XCTAssertEqual(
            MeasurementCSV.filename(
                context: MeasurementCSV.Context(projectName: "North Cross", stationName: "ST-01"),
                date: epoch,
                calendar: utc
            ),
            "North-Cross_ST-01_2023-11-14.csv"
        )
        XCTAssertEqual(
            MeasurementCSV.filename(context: .none, date: epoch, calendar: utc),
            "2023-11-14.csv"
        )
    }
}
