import Foundation
import OrientationCore
import FieldRecord

// The words on the screen, kept in one file so that a term can be corrected once.
// Nothing here is stored: records and exports keep the language-neutral raw values.

public extension DevicePlacement {
    var label: String {
        switch self {
        case .backOnFace: "背面"
        case .leftSideOnFace: "左側"
        case .rightSideOnFace: "右側"
        case .bottomEdgeOnFace: "下緣"
        case .topEdgeOnFace: "上緣"
        case .screenOnFace: "螢幕"
        }
    }
}

public extension DeviceAxisPair {
    var label: String {
        switch self {
        case .x: "左／右側"
        case .y: "上／下緣"
        case .z: "背面"
        }
    }
}

public extension DeviceEdge {
    var label: String {
        switch self {
        case .leftEdge: "左緣"
        case .rightEdge: "右緣"
        case .topEdge: "上緣"
        case .bottomEdge: "下緣"
        }
    }
}

public extension MeasurementTarget {
    var label: String {
        switch self {
        case .plane: "面"
        case .lineation: "線"
        }
    }
}

public extension DiscontinuityType {
    var label: String {
        switch self {
        case .joint: "節理"
        case .sheetingJoint: "解壓節理"
        case .bedding: "層面"
        case .fault: "斷層"
        case .faultZone: "斷層帶"
        case .shearZone: "剪裂帶"
        case .foliation: "葉理"
        case .schistosity: "片理"
        case .cleavage: "劈理"
        case .vein: "脈"
        case .tensionGash: "張裂隙"
        case .stylolite: "縫合線"
        case .unconformity: "不整合面"
        case .intrusiveContact: "侵入接觸"
        case .flowBanding: "流紋構造"
        case .other(let name): name.isEmpty ? "其他" : name
        }
    }
}

public extension RoughnessClass {
    var label: String {
        let shape = switch waviness {
        case .stepped: "階梯狀"
        case .undulating: "波狀"
        case .planar: "平面狀"
        }
        let surface = switch profile {
        case .rough: "粗糙"
        case .smooth: "平滑"
        case .slickensided: "擦痕"
        }
        return "\(romanNumeral) \(shape)・\(surface)"
    }
}

public extension ApertureClass {
    var label: String {
        switch self {
        case .veryTight: "非常緊閉 <0.1"
        case .tight: "緊閉 0.1–0.25"
        case .partlyOpen: "部分張開 0.25–0.5"
        case .open: "張開 0.5–2.5"
        case .moderatelyWide: "中等寬 2.5–10"
        case .wide: "寬 >10"
        case .veryWide: "很寬 10–100"
        case .extremelyWide: "極寬 100–1000"
        case .cavernous: "洞穴狀 >1000"
        }
    }
}

public extension InfillingMaterial {
    var label: String {
        switch self {
        case .clean: "無充填"
        case .clay: "黏土"
        case .silt: "粉土"
        case .sand: "砂"
        case .calcite: "方解石"
        case .quartz: "石英"
        case .gypsum: "石膏"
        case .chlorite: "綠泥石"
        case .breccia: "角礫"
        case .gouge: "斷層泥"
        case .ironOxide: "氧化鐵"
        case .other: "其他"
        }
    }
}

public extension WeatheringGrade {
    var label: String {
        let name = switch self {
        case .fresh: "新鮮"
        case .slightlyWeathered: "輕微風化"
        case .moderatelyWeathered: "中度風化"
        case .highlyWeathered: "高度風化"
        case .completelyWeathered: "完全風化"
        case .residualSoil: "殘留土"
        }
        return "\(code) \(name)"
    }
}

public extension SeepageObservation {
    /// Every value on the scale that suits the infilling, so the two tables are never
    /// offered together.
    static func options(filled: Bool) -> [SeepageObservation] {
        filled
            ? FilledSeepageRating.allCases.map { .filled($0) }
            : UnfilledSeepageRating.allCases.map { .unfilled($0) }
    }

    var label: String {
        let text = switch self {
        case .unfilled(.tightAndDry): "緊閉乾燥"
        case .unfilled(.dryWithEvidenceOfFlow): "乾燥，有水流痕跡"
        case .unfilled(.damp): "潮濕"
        case .unfilled(.seepage): "滲水"
        case .unfilled(.continuousFlow): "持續流水"
        case .filled(.fillingConsolidatedAndDry): "充填物壓密乾燥"
        case .filled(.fillingDamp): "充填物潮濕"
        case .filled(.fillingWetWithOccasionalDrops): "充填物濕，偶有滴水"
        case .filled(.fillingShowsOutwashWithContinuousFlow): "充填物沖刷，持續流水"
        case .filled(.fillingWashedOutWithHeavyFlow): "充填物沖失，大量流水"
        }
        return "\(romanNumeral) \(text)"
    }
}

public extension PersistenceClass {
    var label: String {
        switch self {
        case .veryLow: "很低 <1"
        case .low: "低 1–3"
        case .medium: "中 3–10"
        case .high: "高 10–20"
        case .veryHigh: "很高 >20"
        }
    }
}

public extension SpacingClass {
    var label: String {
        switch self {
        case .extremelyClose: "極密 <20"
        case .veryClose: "很密 20–60"
        case .close: "密 60–200"
        case .moderate: "中等 200–600"
        case .wide: "寬 600–2000"
        case .veryWide: "很寬 2000–6000"
        case .extremelyWide: "極寬 >6000"
        }
    }
}

public extension TerminationType {
    var label: String {
        switch self {
        case .extendsBeyondExposure: "x 延伸出露頭"
        case .terminatesInRock: "r 止於岩石內"
        case .terminatesAgainstDiscontinuity: "d 止於其他不連續面"
        }
    }
}

public extension DescriptionInconsistency {
    var label: String {
        switch self {
        case .seepageScale(.filledScaleOnCleanDiscontinuity): "無充填，卻用了有充填的含水表"
        case .seepageScale(.unfilledScaleOnFilledDiscontinuity): "有充填，卻用了無充填的含水表"
        case .zoneThickness(.missingForZoneType): "帶狀構造還沒填厚度"
        case .zoneThickness(.presentForSurfaceType): "非帶狀構造填了帶厚度"
        }
    }
}

/// An attitude as a notebook writes it: `42/137`, azimuth always three digits.
public enum AttitudeText {

    public static func plane(_ plane: PlaneOrientation) -> String {
        pair(plane.dip, plane.dipDirection)
    }

    public static func line(_ line: LineOrientation) -> String {
        pair(line.plunge, line.trend)
    }

    /// Wrapped after rounding: 359.6 rounds to 360, which no notebook contains.
    private static func pair(_ inclination: Double, _ azimuth: Double) -> String {
        String(
            format: "%02.0f/%03.0f",
            inclination.rounded(),
            GeoAngle.normalizedAzimuth(azimuth.rounded())
        )
    }
}
