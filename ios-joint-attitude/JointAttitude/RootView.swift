import SwiftUI
import SwiftData
import UIKit
import OrientationCore
import FieldRecord
import FieldRecordStore
import FieldSession
import FieldSensors
import FieldUI

/// The whole app, for now: one station, one measurement at a time.
///
/// Project and station lists, the ISRM description form and the stereonet are the next
/// phase. What this screen is for is the step that has to come first — getting a real
/// attitude out of a real phone — and everything on it serves that.
struct RootView: View {

    @Environment(\.modelContext) private var context
    @Query(sort: \StoredProject.createdAt) private var projects: [StoredProject]

    @State private var model: MeasureFlowModel?
    @State private var station: StoredStation?
    @State private var gloved = false

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        if let station {
                            // The list is one tap from the button, not buried: checking
                            // the last reading is something done constantly at an outcrop,
                            // and an export that takes four taps to find is an export
                            // nobody uses until they are back at the office.
                            NavigationLink {
                                MeasurementListView(station: station)
                            } label: {
                                Label("紀錄", systemImage: "list.bullet")
                            }
                        }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Toggle("手套", isOn: $gloved)
                            .toggleStyle(.button)
                    }
                }
        }
        .environment(\.controlSizing, gloved ? .gloved : .standard)
        // Wrapped rather than passed by reference: `bootstrap` is main-actor isolated, as
        // everything on a `View` is, and `onAppear` takes a non-isolated closure.
        .onAppear { bootstrap() }
    }

    private var title: String {
        guard let model else { return "節理量測" }
        return "節理量測 · 已存 \(model.savedCount)"
    }

    @ViewBuilder
    private var content: some View {
        if let model {
            if let blocker = model.availability.blocker {
                BlockedView(blocker: blocker)
            } else {
                VStack(spacing: 0) {
                    LiveAttitudeReadout(
                        plane: model.livePlane,
                        line: model.liveLine,
                        magnetic: model.magneticAssessment
                    )
                    .padding(.top, 8)

                    MeasureScreen(
                        stage: model.stage,
                        onPress: model.press,
                        onDiscard: model.discard,
                        onConfirmOnScreen: model.confirmOnScreen
                    )
                }
            }
        } else {
            ProgressView()
        }
    }

    /// Creates the model once, on top of a station that exists.
    ///
    /// A project and a station are made on first launch rather than asked for. The
    /// specification wants a project creatable with no network, and the shortest honest
    /// reading of that is that the app must be usable the moment it opens, at the outcrop,
    /// with gloves on — naming things can wait until there is something to name.
    private func bootstrap() {
        guard model == nil else { return }

        let station: StoredStation
        if let existing = projects.first?.stations.min(by: { $0.createdAt < $1.createdAt }) {
            station = existing
        } else {
            let created = StoredProject.create(
                named: "未命名專案",
                firstStation: "ST-01",
                at: Date(),
                in: context
            )
            station = created.station
        }

        let wiring = SensorSetup.current()
        let context = self.context
        let model = MeasureFlowModel(
            session: FieldSessionState(
                projectID: station.project?.id ?? station.id,
                stationID: station.id
            ),
            motion: wiring.motion,
            location: wiring.location,
            availability: wiring.availability,
            persist: { record in
                context.insert(StoredMeasurement(record: record, station: station))
                // Saved at once rather than left to the autosave. A measurement that only
                // exists in memory is lost to a crash or a dead battery, and in the field
                // there is no second chance at that outcrop.
                try? context.save()
            }
        )

        self.station = station
        self.model = model
        model.start()
    }
}

/// Why no measurement can be taken, and what to do about it.
private struct BlockedView: View {

    let blocker: SensorAvailability.Blocker

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: symbol)
                .font(.system(size: 48))
                .foregroundStyle(.secondary)
            Text(headline)
                .font(.title3.weight(.semibold))
                .multilineTextAlignment(.center)
            Text(detail)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if blocker == .locationDenied,
               let url = URL(string: UIApplication.openSettingsURLString) {
                Link("打開「設定」", destination: url)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(32)
    }

    private var symbol: String {
        switch blocker {
        case .noDeviceMotion: "iphone.slash"
        case .locationNotRequested, .locationDenied: "location.slash"
        }
    }

    private var headline: String {
        switch blocker {
        case .noDeviceMotion: "這台裝置沒有可用的動作感測器"
        case .locationNotRequested: "正在請求定位權限"
        case .locationDenied: "需要定位權限才能量測"
        }
    }

    /// The denied case says why, because "we need your location" for an app that records
    /// an attitude sounds like data collection rather than a requirement. The real reason
    /// is that true north is computed from the position, and without it the azimuths would
    /// be magnetic ones stored as if they were true.
    private var detail: String {
        switch blocker {
        case .noDeviceMotion:
            "量測需要陀螺儀與磁力計。模擬器沒有這些感測器。"
        case .locationNotRequested:
            "請在系統詢問時允許。"
        case .locationDenied:
            """
            傾向是對**真北**定義的，而真北要由所在位置的磁偏角算出來。\
            沒有位置就只剩磁北，方位會差一個未知的磁偏角 —— \
            那樣的讀數會被當成真北存下來，事後無從分辨。\
            所以這裡選擇停下來，而不是默默改用磁北。
            """
        }
    }
}
