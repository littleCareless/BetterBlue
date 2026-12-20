import SwiftUI

struct StatusSectionData {
    var gasRange: String?
    var gasFuelPercentage: Double?
    var rangeText: String
    var isLocked: Bool?
    var isClimateOn: Bool?
    var gasColor: Color
    var showGasPercent: Bool = true
}

struct VehicleStatusColumn: View {
    let data: StatusSectionData
    let textColor: Color
    let isSmall: Bool
    /// When set (small widget), the status line leads with this text —
    /// the last-updated time, which has no room of its own there.
    var leadingTime: String?

    private func label(range: String, percent: Double?, showPercent: Bool) -> String {
        guard showPercent, let percent else { return range }
        return "\(range) · \(Int(percent.rounded()))%"
    }

    private var statusLineView: some View {
        HStack(spacing: 5) {
            if let leadingTime {
                Text(leadingTime).foregroundColor(textColor.opacity(0.7))
            }
            Text(label(range: data.gasRange ?? data.rangeText, percent: data.gasFuelPercentage, showPercent: data.showGasPercent))
                .foregroundColor(data.gasColor)
            if let locked = data.isLocked {
                Image(systemName: locked ? "lock.fill" : "lock.open.fill")
                    .font(glyphFont)
                    .foregroundColor(textColor)
            }
            if let climateOn = data.isClimateOn {
                Image(systemName: climateOn ? "fan.fill" : "fan.slash")
                    .font(glyphFont)
                    .foregroundColor(textColor)
            }
        }
        .font(isSmall ? .caption2 : .footnote)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }

    /// Lock/climate glyphs render a step smaller than the range.
    private var glyphFont: Font { isSmall ? .system(size: 9) : .caption2 }

    // Width of the status line, measured so the bars are exactly as wide
    // as the text above them rather than spanning the whole column.
    @State private var lineWidth: CGFloat = 0

    var body: some View {
        VStack(alignment: isSmall ? .center : .trailing, spacing: 3) {
            statusLineView
                .background(
                    GeometryReader { geo in
                        Color.clear.preference(key: StatusLineWidthKey.self, value: geo.size.width)
                    }
                )

            if let percent = data.gasFuelPercentage {
                percentageBar(fraction: percent / 100, color: data.gasColor)
            }
        }
        .onPreferenceChange(StatusLineWidthKey.self) { lineWidth = $0 }
    }

    private func percentageBar(fraction: Double, color: Color) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(textColor.opacity(0.22))
                Capsule()
                    .fill(color)
                    .frame(width: geo.size.width * min(max(fraction, 0), 1))
            }
        }
        .frame(width: lineWidth > 0 ? lineWidth : nil, height: 5)
    }

}
/// Reports the measured width of the status line so its percentage bars
/// can match it.
private struct StatusLineWidthKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}
