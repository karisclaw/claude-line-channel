import SwiftUI
import OrientationCore
import FieldSession
// For the `controlSizing` environment value, which is declared in FieldUI even though the
// `ControlSizing` value it carries lives in FieldSession.
import FieldUI

/// The attitude as it is right now, large enough to read at arm's length.
///
/// Its first job is not measurement — it is the acceptance check for the whole sensor
/// chain. Hold the phone's back flat against a steep face whose direction is known and
/// this should read a dip near 90° and a dip direction matching the face. If the dip
/// direction is reflected instead, the attitude is being taken as the conjugate and every
/// measurement the app could make would be wrong; nothing else in the app would show it.
struct LiveAttitudeReadout: View {

    @Environment(\.controlSizing) private var sizing

    let plane: PlaneOrientation?
    let line: LineOrientation?
    let magnetic: MagneticAssessment?

    var body: some View {
        VStack(spacing: 4) {
            if let plane {
                Text(reading(dip: plane.dip, azimuth: plane.dipDirection))
                    .font(.system(size: 34 * sizing.textScale, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Text("傾角 / 傾向")
                    .font(.system(size: 13 * sizing.textScale))
                    .foregroundStyle(.secondary)
                if plane.isDipDirectionAmbiguous {
                    Text("接近垂直，傾向二義")
                        .font(.system(size: 13 * sizing.textScale))
                        .foregroundStyle(.orange)
                }
            } else if let line {
                Text(reading(dip: line.plunge, azimuth: line.trend))
                    .font(.system(size: 34 * sizing.textScale, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Text("傾伏角 / 傾伏向")
                    .font(.system(size: 13 * sizing.textScale))
                    .foregroundStyle(.secondary)
            } else {
                Text("—")
                    .font(.system(size: 34 * sizing.textScale, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
            }

            if let magnetic, magnetic.verdict != .good {
                Text(magnetic.verdict == .disturbed ? "磁場受干擾：方位不可信" : "磁場邊緣")
                    .font(.system(size: 13 * sizing.textScale, weight: .medium))
                    .foregroundStyle(magnetic.verdict == .disturbed ? .red : .orange)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// Three digits for the azimuth, as a field notebook is written: 042/137, never 42/137.
    ///
    /// Normalized after rounding, not before: 359.6 rounds to 360, and an azimuth of 360
    /// is a reading no notebook contains.
    private func reading(dip: Double, azimuth: Double) -> String {
        String(
            format: "%02.0f / %03.0f",
            dip.rounded(),
            GeoAngle.normalizedAzimuth(azimuth.rounded())
        )
    }
}
