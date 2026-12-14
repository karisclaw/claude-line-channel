import SwiftUI
import SwiftData
import FieldRecordStore

@main
struct JointAttitudeApp: App {

    /// One local store, created at launch.
    ///
    /// Offline is not a mode here, it is the only mode: SwiftData writes to a file on the
    /// device and nothing in this app talks to a network. A failure to open the store is
    /// fatal on purpose — carrying on with nowhere to write would lose measurements
    /// silently, which is the one outcome worth crashing to avoid.
    private let container: ModelContainer = {
        do {
            return try ModelContainer(for: Schema(FieldRecordSchema.models))
        } catch {
            fatalError("could not open the measurement store: \(error)")
        }
    }()

    var body: some Scene {
        WindowGroup {
            RootView()
        }
        .modelContainer(container)
    }
}
