import SwiftUI
import SwiftData
import FieldSession
import FieldUI

struct RootView: View {

    enum Tab: Hashable { case measure, records, analysis }

    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("gloved") private var gloved = false
    @AppStorage("observer") private var observer = ""

    @State private var app: AppModel?
    @State private var tab = Tab.measure

    var body: some View {
        Group {
            if let app {
                tabs(app)
            } else {
                ProgressView()
            }
        }
        .environment(\.controlSizing, gloved ? .gloved : .standard)
        .onAppear {
            guard app == nil else { return }
            #if targetEnvironment(simulator)
            DemoData.seedIfAsked(in: context)
            #endif
            let model = AppModel(context: context)
            model.flow.observer = observer
            app = model
            model.flow.start()
        }
        .onChange(of: observer) { _, name in app?.flow.observer = name }
        .onChange(of: scenePhase) { _, phase in
            // The sensors are the biggest drain in the app, and nothing can be measured
            // from the background.
            switch phase {
            case .active: app?.flow.start()
            case .background: app?.flow.stop()
            default: break
            }
        }
    }

    private func tabs(_ app: AppModel) -> some View {
        @Bindable var app = app
        return TabView(selection: $tab) {
            MeasureTab(app: app)
                .tabItem { Label("量測", systemImage: "iphone.gen3") }
                .tag(Tab.measure)
            RecordsTab(app: app)
                .tabItem { Label("紀錄", systemImage: "list.bullet") }
                .tag(Tab.records)
            AnalysisTab(app: app)
                .tabItem { Label("分析", systemImage: "circle.grid.cross") }
                .tag(Tab.analysis)
        }
        .alert(
            "儲存失敗",
            isPresented: Binding(
                get: { app.storageFailure != nil },
                set: { if !$0 { app.storageFailure = nil } }
            )
        ) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text(app.storageFailure ?? "")
        }
    }
}
