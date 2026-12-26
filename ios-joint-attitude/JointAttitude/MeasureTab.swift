import SwiftUI
import UIKit
import OrientationCore
import FieldRecord
import FieldSession
import FieldSensors
import FieldUI

struct MeasureTab: View {

    let app: AppModel

    @AppStorage("placement") private var placement = DeviceAttitude.defaultPlacement
    @AppStorage("edge") private var edge = DeviceAttitude.defaultLineationEdge
    @State private var showsSettings = false

    var body: some View {
        NavigationStack {
            Group {
                if let blocker = app.flow.availability.blocker {
                    BlockedView(blocker: blocker)
                } else {
                    VStack(spacing: 8) {
                        controls
                        LiveAttitudeReadout(
                            plane: app.flow.livePlane,
                            line: app.flow.liveLine,
                            magnetic: app.flow.magneticAssessment
                        )
                        MeasureScreen(
                            stage: app.flow.stage,
                            onPress: { app.flow.press() },
                            onDiscard: { app.flow.discard() },
                            onConfirmOnScreen: { app.flow.confirmOnScreen() }
                        )
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("設定", systemImage: "gearshape") { showsSettings = true }
                }
            }
            .sheet(isPresented: $showsSettings) { SettingsView() }
        }
        .onAppear {
            applyGeometry()
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        .onChange(of: placement) { applyGeometry() }
        .onChange(of: edge) { applyGeometry() }
    }

    private var title: String {
        guard let station = app.station else { return "節理量測" }
        return "\(station.name)・\(station.measurements.count) 筆"
    }

    private func applyGeometry() {
        app.flow.geometry = MeasurementGeometry(placement: placement, edge: edge)
    }

    /// Set before measuring, and always visible: the placement cannot be recovered from
    /// the numbers afterwards, so a wrong one has to be noticeable at a glance.
    private var controls: some View {
        @Bindable var flow = app.flow
        return VStack(spacing: 8) {
            HStack {
                Picker("量測對象", selection: $flow.target) {
                    ForEach(MeasurementTarget.allCases, id: \.self) { Text($0.label) }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 120)
                Spacer()
                TypeMenu(selection: $flow.discontinuityType)
            }
            HStack {
                Text(flow.target == .plane ? "貼合面" : "對齊邊")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if flow.target == .plane {
                    Picker("貼合面", selection: $placement) {
                        ForEach(DevicePlacement.fieldSelectable, id: \.self) { Text($0.label) }
                    }
                    .pickerStyle(.segmented)
                } else {
                    Picker("對齊邊", selection: $edge) {
                        ForEach(DeviceEdge.fieldSelectable, id: \.self) { Text($0.label) }
                    }
                    .pickerStyle(.segmented)
                }
            }
        }
        .padding(.horizontal)
        .disabled(isBusy)
    }

    /// Changing the setup halfway through a burst would label it with a setup it was not
    /// taken with.
    private var isBusy: Bool {
        switch app.flow.stage {
        case .idle, .saved: false
        case .settling, .collecting, .review: true
        }
    }
}

/// The common types one tap away, the rest under them, and room for a local name.
struct TypeMenu: View {

    @Binding var selection: DiscontinuityType
    @State private var asksForName = false
    @State private var name = ""

    var body: some View {
        Menu {
            ForEach(DiscontinuityType.commonCases, id: \.self, content: option)
            Menu("更多") {
                ForEach(
                    DiscontinuityType.standardCases.filter {
                        !DiscontinuityType.commonCases.contains($0)
                    },
                    id: \.self,
                    content: option
                )
                Button("自訂…") { asksForName = true }
            }
        } label: {
            Label(selection.label, systemImage: "chevron.up.chevron.down")
                .font(.headline)
        }
        .accessibilityIdentifier("discontinuityType")
        .alert("自訂類型", isPresented: $asksForName) {
            TextField("名稱", text: $name)
            Button("確定") { if !name.isEmpty { selection = .other(name) } }
            Button("取消", role: .cancel) {}
        }
    }

    private func option(_ type: DiscontinuityType) -> some View {
        Button(type.label) { selection = type }
    }
}

struct SettingsView: View {

    @Environment(\.dismiss) private var dismiss
    @AppStorage("gloved") private var gloved = false
    @AppStorage("observer") private var observer = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("紀錄") {
                    TextField("量測者", text: $observer)
                }
                Section {
                    Toggle("手套模式", isOn: $gloved)
                } footer: {
                    Text("放大按鈕與間距。藍牙鍵盤型遙控器的 Enter、空白、上、下鍵等同「量測」按鈕。")
                }
                Section("使用前") {
                    Text("開始工作前，先在同一個面上用傾斜儀比對傾角與傾向。手機磁力計在鋼筋、護欄、車輛或含磁鐵礦岩石附近會偏。")
                        .font(.callout)
                }
            }
            .navigationTitle("設定")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("完成") { dismiss() } }
        }
    }
}

/// Why no measurement can be taken, and what to do about it.
private struct BlockedView: View {

    let blocker: SensorAvailability.Blocker

    var body: some View {
        ContentUnavailableView {
            Label(headline, systemImage: symbol)
        } description: {
            Text(detail)
        } actions: {
            if blocker == .locationDenied,
               let url = URL(string: UIApplication.openSettingsURLString) {
                Link("打開「設定」", destination: url)
                    .buttonStyle(.borderedProminent)
            }
        }
    }

    private var symbol: String {
        switch blocker {
        case .noDeviceMotion: "iphone.slash"
        case .locationNotRequested, .locationDenied: "location.slash"
        case .attitudeContradictsGravity: "exclamationmark.triangle"
        }
    }

    private var headline: String {
        switch blocker {
        case .noDeviceMotion: "這台裝置沒有可用的動作感測器"
        case .locationNotRequested: "正在請求定位權限"
        case .locationDenied: "需要定位權限才能量測"
        case .attitudeContradictsGravity: "姿態與重力方向不符"
        }
    }

    private var detail: String {
        switch blocker {
        case .noDeviceMotion:
            "量測需要陀螺儀與磁力計。"
        case .locationNotRequested:
            "請在系統詢問時允許。"
        case .locationDenied:
            "傾向以真北為準，真北要由所在位置的磁偏角算出。沒有位置就只剩磁北，而那樣的讀數事後分辨不出來，所以先停下來。"
        case .attitudeContradictsGravity:
            "這是程式的錯誤，不是操作問題。為避免存下錯誤的位態，量測已停用，請回報。"
        }
    }
}
