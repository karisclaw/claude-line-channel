// swift-tools-version: 6.0
import PackageDescription

// GeoStructuralKit — pure-computation core for the field joint-attitude app.
//
// Every computational target here consumes plain numbers (quaternions, vectors,
// angles), so it is unit-testable on any platform, including Linux CI.
//
// Three targets reach outside that: `FieldRecordStore` (SwiftData), `FieldUI`
// (SwiftUI) and `FieldSensors` (CoreMotion, CoreLocation). Each is gated so the
// package still builds where the framework does not exist, and in `FieldSensors`
// the framework-facing code is kept down to reading fields off an object — every
// judgement it could get wrong lives in a pure function next to it.

let package = Package(
    name: "GeoStructuralKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "OrientationCore", targets: ["OrientationCore"]),
        .library(name: "FieldRecord", targets: ["FieldRecord"]),
        .library(name: "FieldRecordStore", targets: ["FieldRecordStore"]),
        .library(name: "FieldSession", targets: ["FieldSession"]),
        .library(name: "FieldSensors", targets: ["FieldSensors"]),
        .library(name: "FieldExport", targets: ["FieldExport"]),
        .library(name: "FieldUI", targets: ["FieldUI"]),
        .library(name: "FabricAnalysis", targets: ["FabricAnalysis"])
    ],
    targets: [
        // A1 + A2: attitude conversion, sampling, quality. Foundation only.
        .target(
            name: "OrientationCore",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "OrientationCoreTests",
            dependencies: ["OrientationCore"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),

        // B: the field record as plain values — the geology, the ISRM descriptors, the
        // survey geometry. Foundation only, so it runs in CI without Xcode.
        .target(
            name: "FieldRecord",
            dependencies: ["OrientationCore"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "FieldRecordTests",
            dependencies: ["FieldRecord", "OrientationCore"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),

        // B: SwiftData persistence. Everything in it is behind `#if canImport(SwiftData)`
        // so the package still builds where SwiftData does not exist; the target is then
        // empty rather than broken.
        .target(
            name: "FieldRecordStore",
            dependencies: ["FieldRecord"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),

        .testTarget(
            name: "FieldRecordStoreTests",
            dependencies: ["FieldRecordStore", "FieldRecord", "OrientationCore"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),

        // B2: the recording flow — what a trigger means in each state, what may be
        // confirmed without looking, how a finished burst becomes a record. All of it
        // Foundation-only and driven by injected events, because the screen it belongs
        // to cannot be tested here at all.
        .target(
            name: "FieldSession",
            dependencies: ["FieldRecord", "OrientationCore"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "FieldSessionTests",
            dependencies: ["FieldSession", "FieldRecord", "OrientationCore"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),

        // The sensors. Split deliberately: every translation from a framework's numbers
        // into this package's types is a pure function in `SensorMapping`, compiled and
        // tested everywhere, while the CoreMotion and CoreLocation files are iOS-only and
        // contain nothing but field access. What cannot be tested is therefore small
        // enough to read in one sitting.
        .target(
            name: "FieldSensors",
            dependencies: ["OrientationCore", "FieldRecord"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "FieldSensorsTests",
            dependencies: ["FieldSensors", "FieldRecord", "OrientationCore"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),

        // D: getting the data back off the phone. Foundation only and fully tested,
        // because an export that shifts one column is worse than no export at all and the
        // damage is found months later in somebody's spreadsheet.
        .target(
            name: "FieldExport",
            dependencies: ["OrientationCore", "FieldRecord"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "FieldExportTests",
            dependencies: ["FieldExport", "FieldRecord", "OrientationCore"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),

        // C: joint-set analysis — projection, density, grouping, per-set statistics.
        // Foundation only; the plots read from it rather than computing anything.
        .target(
            name: "FabricAnalysis",
            dependencies: ["OrientationCore"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "FabricAnalysisTests",
            dependencies: ["FabricAnalysis", "OrientationCore"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),

        // B2: the screens. Behind `#if canImport(SwiftUI)`, and deliberately thin —
        // every decision it could get wrong lives in FieldSession instead.
        .target(
            name: "FieldUI",
            dependencies: ["FieldSession", "FieldRecord", "OrientationCore"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        )
    ]
)
