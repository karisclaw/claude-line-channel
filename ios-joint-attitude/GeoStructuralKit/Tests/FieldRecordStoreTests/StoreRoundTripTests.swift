#if canImport(SwiftData)
import Foundation
import SwiftData
import XCTest
import OrientationCore
import FieldRecord
@testable import FieldRecordStore

/// Opens a real store. The models compiling says nothing about whether SwiftData accepts
/// the schema, which it only decides at run time.
final class StoreRoundTripTests: XCTestCase {

    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    private func openStore() throws -> ModelContext {
        let schema = Schema(FieldRecordSchema.models)
        let configuration = ModelConfiguration(
            schema: schema, url: folder.appendingPathComponent("test.store")
        )
        return ModelContext(try ModelContainer(for: schema, configurations: configuration))
    }

    /// Uses the shapes most likely to be mishandled: enums carrying values, hand-written
    /// coding, nested optionals.
    private var full: MeasurementRecord {
        MeasurementRecord(
            timestamp: Date(timeIntervalSince1970: 1_700_000_000.25),
            mode: .contact,
            plane: PlaneOrientation(dip: 61.25, dipDirection: 137.5),
            angularStandardDeviation: 0.4,
            sampleCount: 75,
            geometry: MeasurementGeometry(placement: .leftSideOnFace, edge: .leftEdge),
            magneticEnvironment: MagneticEnvironment(fieldStrength: 46, accuracy: .high),
            declination: MagneticDeclination(degreesEast: -4),
            surveyGeometry: .scanline(
                line: LineOrientation(trend: 20, plunge: 5), lengthMetres: 12
            ),
            location: MeasurementLocation(latitude: 24.9, longitude: 121.1, horizontalAccuracy: -1),
            discontinuityType: .other("擠壓帶"),
            isrm: DiscontinuityDescription(
                roughness: RoughnessClass(profile: .rough, waviness: .undulating),
                aperture: .estimated(.open),
                infilling: .clean,
                seepage: .unfilled(.damp),
                persistence: .measured(metres: 4)
            ),
            notes: "含泥, 約 2 mm"
        )
    }

    func testEverythingSurvivesClosingAndReopeningTheStore() throws {
        let record = full
        do {
            let context = try openStore()
            let made = try StoredProject.create(
                named: "北橫", firstStation: "ST-01", at: record.timestamp, in: context
            )
            context.insert(try StoredMeasurement(record: record, station: made.station))
            try context.save()
        }

        let context = try openStore()
        let projects = try context.fetch(FetchDescriptor<StoredProject>())
        XCTAssertEqual(projects.map(\.name), ["北橫"])
        let station = try XCTUnwrap(projects.first?.stations.first)
        XCTAssertEqual(station.name, "ST-01")
        XCTAssertEqual(station.measurements.count, 1)
        XCTAssertEqual(station.measurements.first?.record, record)
    }

    func testAnEditMovesTheColumnsWithTheRecord() throws {
        let context = try openStore()
        let stored = try StoredMeasurement(record: full)
        context.insert(stored)
        var edited = full
        edited.discontinuityType = .bedding
        try stored.apply(edited)
        try context.save()
        XCTAssertEqual(stored.discontinuityTypeRaw, "bedding")
        XCTAssertEqual(stored.record?.discontinuityType, .bedding)
    }

    func testDeletingAProjectTakesItsMeasurementsWithIt() throws {
        let context = try openStore()
        let made = try StoredProject.create(
            named: "P", firstStation: "S", at: Date(), in: context
        )
        context.insert(try StoredMeasurement(record: full, station: made.station))
        try context.save()
        context.delete(made.project)
        try context.save()
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<StoredStation>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<StoredMeasurement>()), 0)
    }
}
#endif
