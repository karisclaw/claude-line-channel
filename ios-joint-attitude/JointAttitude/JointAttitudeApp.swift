import Foundation
import SwiftUI
import SwiftData
import FieldRecordStore

@main
struct JointAttitudeApp: App {

    /// Demo data goes into a store of its own that is gone when the app closes, so it can
    /// never sit among real measurements. Simulator only.
    private static var showsDemoData: Bool {
        #if targetEnvironment(simulator)
        ProcessInfo.processInfo.arguments.contains("-demo")
        #else
        false
        #endif
    }

    /// One local store, created at launch.
    ///
    /// Offline is not a mode here, it is the only mode: SwiftData writes to a file on the
    /// device and nothing in this app talks to a network. A failure to open the store is
    /// fatal on purpose — carrying on with nowhere to write would lose measurements
    /// silently, which is the one outcome worth crashing to avoid.
    private let container: ModelContainer = {
        do {
            let schema = Schema(FieldRecordSchema.models)
            return try ModelContainer(
                for: schema,
                configurations: ModelConfiguration(
                    schema: schema, isStoredInMemoryOnly: Self.showsDemoData
                )
            )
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
