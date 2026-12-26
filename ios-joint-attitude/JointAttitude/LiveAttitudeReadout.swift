import SwiftUI
import OrientationCore
import FieldSession
import FieldUI

/// The attitude as it is right now, large enough to read at arm's length.
struct LiveAttitudeReadout: View {

    @Environment(\.controlSizing) private var sizing

    let plane: PlaneOrientation?
    let line: LineOrientation?
    let magnetic: MagneticAssessment?

    var body: some View {
        VStack(spacing: 4) {
            Text(plane.map(AttitudeText.plane) ?? line.map(AttitudeText.line) ?? "—")
                .font(.system(size: 56 * sizing.textScale, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .accessibilityIdentifier("liveAttitude")
            Text(plane?.quadrantDescription ?? line?.quadrantDescription ?? " ")
                .font(.system(size: 17 * sizing.textScale))
                .monospacedDigit()
            Text(line == nil ? "傾角／傾向" : "傾沒角／傾沒方位")
                .font(.system(size: 13 * sizing.textScale))
                .foregroundStyle(.secondary)

            // One line kept for both, so the button below does not jump as they come
            // and go.
            Text(caution ?? " ")
                .font(.system(size: 15 * sizing.textScale, weight: .medium))
                .foregroundStyle(.red)
        }
        .accessibilityElement(children: .contain)
    }

    private var caution: String? {
        if let magnetic, magnetic.isDisturbed { return "磁場受干擾：方位不可信" }
        if let magnetic, magnetic.verdict == .marginal { return "方位精度偏低" }
        if let plane, plane.isDipDirectionAmbiguous { return "接近垂直：傾向可差 180°" }
        return nil
    }
}
