import SwiftUI
import SwiftData
import OrientationCore
import FieldRecord
import FieldRecordStore
import FabricAnalysis
import FieldUI

struct AnalysisTab: View {

    enum Scope: Hashable { case station, project }

    let app: AppModel

    @State private var scope = Scope.station
    @State private var projection = StereonetProjection.equalArea
    @State private var showsContours = true
    /// `nil` lets the data choose.
    @State private var setCount: Int?
    @State private var result: FabricResult?
    @State private var assigned = false

    var body: some View {
        let measurements = measurements
        let planes = measurements.compactMap { stored in
            stored.record?.plane.map { (stored: stored, plane: $0) }
        }
        NavigationStack {
            Group {
                if planes.isEmpty {
                    ContentUnavailableView(
                        "還沒有面的量測", systemImage: "circle.grid.cross",
                        description: Text("在「量測」頁存下節理面之後，這裡會畫出極點。")
                    )
                } else {
                    List {
                        Section {
                            StereonetView(
                                poles: planes.map(\.plane.upwardNormal),
                                result: result,
                                projection: projection,
                                showsContours: showsContours
                            )
                            .aspectRatio(1, contentMode: .fit)
                            .accessibilityIdentifier("stereonet")
                            Text("下半球，\(planes.count) 個極點"
                                 + (showsContours && projection == .equalArea ? "，底色為 Kamb 密度" : ""))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        sets(planes.map(\.stored))
                        options
                    }
                }
            }
            .navigationTitle("分析")
            .navigationBarTitleDisplayMode(.inline)
        }
        .task(id: Request(planes: planes.map(\.plane), setCount: setCount)) {
            assigned = false
            let axes = planes.map(\.plane.upwardNormal)
            let count = setCount
            // Off the main actor: the work grows with the square of the sample.
            let computed = await Task.detached {
                FabricResult(axes: axes, setCount: count)
            }.value
            if !Task.isCancelled { result = computed }
        }
    }

    private struct Request: Equatable {
        let planes: [PlaneOrientation]
        let setCount: Int?
    }

    private var measurements: [StoredMeasurement] {
        guard let station = app.station else { return [] }
        let chosen = switch scope {
        case .station: station.measurements
        case .project: station.project?.stations.flatMap(\.measurements) ?? station.measurements
        }
        return chosen.sorted { $0.timestamp < $1.timestamp }
    }

    private var options: some View {
        Section {
            Picker("範圍", selection: $scope) {
                Text("目前測站").tag(Scope.station)
                Text("整個專案").tag(Scope.project)
            }
            .pickerStyle(.segmented)
            Picker("投影", selection: $projection) {
                Text("等面積 Schmidt").tag(StereonetProjection.equalArea)
                Text("等角 Wulff").tag(StereonetProjection.equalAngle)
            }
            .pickerStyle(.segmented)
            // The density is counted on an equal-area grid, and would be misleading
            // stretched onto the other net.
            Toggle("密度底色", isOn: $showsContours)
                .disabled(projection != .equalArea)
            Picker("節理組數", selection: $setCount) {
                Text("自動").tag(Int?.none)
                ForEach(2...6, id: \.self) { Text("\($0) 組").tag(Int?.some($0)) }
            }
        }
    }

    @ViewBuilder
    private func sets(_ stored: [StoredMeasurement]) -> some View {
        Section("節理組") {
            if stored.count < FabricResult.minimumForGrouping {
                Text("至少要 \(FabricResult.minimumForGrouping) 個面才分組，目前 \(stored.count) 個。")
                    .foregroundStyle(.secondary)
            } else if let grouping = result?.grouping {
                if grouping.silhouette < 0.25 {
                    Label("資料看不出明確的分組，下面僅供參考。", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                }
                ForEach(Array(grouping.sets.enumerated()), id: \.element.id) { index, set in
                    HStack {
                        Circle()
                            .fill(StereonetView.color(index))
                            .frame(width: 12, height: 12)
                        VStack(alignment: .leading) {
                            Text("第 \(index + 1) 組　\(set.plane.map(AttitudeText.plane) ?? "—")")
                                .font(.body.weight(.semibold))
                                .monospacedDigit()
                            Text("\(set.plane?.quadrantDescription ?? "")　平均偏離 \(set.meanAngularDeviation, specifier: "%.0f")°")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("\(set.count) 筆").monospacedDigit()
                    }
                }
                LabeledContent("分組清晰度（−1 到 1）") {
                    Text(grouping.silhouette, format: .number.precision(.fractionLength(2)))
                }
                Button(assigned ? "已寫入" : "把分組寫入紀錄") {
                    app.assign(grouping.sets.map { set in
                        (id: set.id, members: set.memberIndices.compactMap {
                            stored.indices.contains($0) ? stored[$0] : nil
                        })
                    })
                    assigned = true
                }
                .disabled(assigned)
            } else {
                ProgressView()
            }
        }
    }
}

/// Everything the net draws, computed once per change.
struct FabricResult: Sendable {

    /// Below this a grouping says more about the sampling than about the rock.
    static let minimumForGrouping = 10

    let grid: DensityGrid?
    let grouping: JointSetGrouping?

    init(axes: [Vector3], setCount: Int?) {
        grid = KambDensity.grid(of: axes, resolution: 61)
        guard axes.count >= Self.minimumForGrouping else {
            grouping = nil
            return
        }
        grouping = JointSetAnalysis.group(
            poles: axes,
            options: JointSetAnalysis.Options(clusterCounts: setCount.map { $0...$0 } ?? 2...6)
        )
    }
}

struct StereonetView: View {

    let poles: [Vector3]
    let result: FabricResult?
    let projection: StereonetProjection
    let showsContours: Bool

    static func color(_ index: Int) -> Color {
        [.blue, .orange, .green, .purple, .red, .brown][index % 6]
    }

    var body: some View {
        Canvas { context, size in
            let radius = min(size.width, size.height) / 2 - 18
            let centre = CGPoint(x: size.width / 2, y: size.height / 2)
            func place(_ point: StereonetPoint) -> CGPoint {
                CGPoint(
                    x: centre.x + point.east * radius,
                    y: centre.y - point.north * radius
                )
            }
            let net = Path(ellipseIn: CGRect(
                x: centre.x - radius, y: centre.y - radius,
                width: 2 * radius, height: 2 * radius
            ))

            if showsContours, projection == .equalArea, let grid = result?.grid {
                var clipped = context
                clipped.clip(to: net)
                let cell = 2 * radius / Double(grid.resolution)
                let peak = max(grid.maximum, 1)
                for row in 0..<grid.resolution {
                    for column in 0..<grid.resolution {
                        guard let value = grid.value(column: column, row: row), value > 0
                        else { continue }
                        let point = place(grid.point(column: column, row: row))
                        // Slightly oversized, so that neighbours leave no seams.
                        let square = CGRect(
                            x: point.x - cell / 2, y: point.y - cell / 2,
                            width: cell + 0.5, height: cell + 0.5
                        )
                        clipped.fill(
                            Path(square), with: .color(.teal.opacity(0.65 * value / peak))
                        )
                    }
                }
            }

            context.stroke(net, with: .color(.primary), lineWidth: 1.5)
            for (label, azimuth) in [("N", 0.0), ("E", 90), ("S", 180), ("W", 270)] {
                let angle = azimuth * .pi / 180
                let rim = StereonetPoint(east: sin(angle), north: cos(angle))
                let out = 1 + 10 / radius
                var tick = Path()
                tick.move(to: place(rim))
                tick.addLine(to: place(StereonetPoint(east: rim.east * 0.96, north: rim.north * 0.96)))
                context.stroke(tick, with: .color(.primary), lineWidth: 1)
                context.draw(
                    Text(label).font(.caption.bold()),
                    at: place(StereonetPoint(east: rim.east * out, north: rim.north * out))
                )
            }

            let sets = result?.grouping?.sets ?? []
            var owner = [Int](repeating: -1, count: poles.count)
            for (index, set) in sets.enumerated() {
                for member in set.memberIndices where member < owner.count { owner[member] = index }
            }
            for (index, pole) in poles.enumerated() {
                guard let point = Stereonet.project(axis: pole, using: projection) else { continue }
                let spot = place(point)
                let dot = Path(ellipseIn: CGRect(x: spot.x - 3, y: spot.y - 3, width: 6, height: 6))
                let colour = owner[index] >= 0 ? Self.color(owner[index]) : .primary
                context.fill(dot, with: .color(colour))
                context.stroke(dot, with: .color(.white), lineWidth: 0.5)
            }
            for (index, set) in sets.enumerated() {
                guard let plane = set.plane else { continue }
                var trace = Path()
                trace.addLines(Stereonet.greatCircle(of: plane, using: projection).map(place))
                context.stroke(trace, with: .color(Self.color(index)), lineWidth: 2)
            }
        }
        .accessibilityLabel("赤平投影圖，\(poles.count) 個極點")
    }
}
