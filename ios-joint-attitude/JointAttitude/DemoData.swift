#if targetEnvironment(simulator)
import Foundation
import SwiftData
import OrientationCore
import FieldRecord
import FieldRecordStore

/// Fills an empty store with an invented fabric when launched with `-demo`, so that the
/// screens can be looked at with something on them. Compiled for the simulator only: it
/// must not be possible for invented measurements to reach a field record.
enum DemoData {

    static func seedIfAsked(in context: ModelContext) {
        guard ProcessInfo.processInfo.arguments.contains("-demo"),
              (try? context.fetchCount(FetchDescriptor<StoredMeasurement>())) == 0 else { return }
        do {
            let made = try StoredProject.create(
                named: "示範資料", firstStation: "ST-01", at: Date(), in: context
            )
            let sets: [(dip: Double, direction: Double, count: Int)] = [
                (78, 35, 22), (68, 128, 16), (24, 265, 12)
            ]
            var clock = Date(timeIntervalSinceNow: -7200)
            for set in sets {
                for index in 0..<set.count {
                    let turn = Double(index) * 2.399963
                    let spread = 9 * (Double(index) / Double(set.count)).squareRoot()
                    clock.addTimeInterval(60)
                    let record = MeasurementRecord(
                        timestamp: clock,
                        mode: .contact,
                        plane: PlaneOrientation(
                            dip: min(set.dip + spread * cos(turn), 90),
                            dipDirection: set.direction + spread * sin(turn)
                        ),
                        angularStandardDeviation: 0.4,
                        sampleCount: 75
                    )
                    context.insert(try StoredMeasurement(record: record, station: made.station))
                }
            }
            try context.save()
        } catch {
            assertionFailure("demo data: \(error)")
        }
    }
}
#endif
