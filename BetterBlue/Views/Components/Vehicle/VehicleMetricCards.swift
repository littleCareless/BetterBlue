//
//  VehicleMetricCards.swift
//  BetterBlue
//
//  The two big numbers: range and charge. Each is a card of its own so
//  they read as separate readings, side by side, with a progress bar
//  for the value that has a ceiling (percentage) and none for the one
//  that doesn't (remaining range).
//

import SwiftUI

struct VehicleMetric: Identifiable {
    let id: String
    /// Small label above the number ("续航", "电量", "油量").
    let title: String
    /// The number itself, pre-formatted ("412", "78").
    let value: String
    /// Unit or percent sign beside the number ("km", "%").
    var unit: String?
    /// One line under the number ("纯电续航", "预计可行驶").
    var caption: String?
    /// 0…100 fill for the bar, when the value has a meaningful ceiling.
    var progress: Double?
    var tint: Color = DSColor.textPrimary
}

struct VehicleMetricCards: View {
    /// Exactly two are drawn; extras are ignored.
    let metrics: [VehicleMetric]

    static let height: CGFloat = 112

    var body: some View {
        HStack(spacing: DSSpacing.columnGap) {
            ForEach(Array(metrics.prefix(2))) { metric in
                card(metric)
            }
        }
        .frame(height: Self.height)
    }

    private func card(_ metric: VehicleMetric) -> some View {
        DSCard(variant: .standard, padding: DSSpacing.md) {
            VStack(alignment: .leading, spacing: 2) {
                Text(metric.title)
                    .dsText(DSTypography.label, color: DSColor.textSecondary)

                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(metric.value)
                        .font(.system(size: 40, weight: .semibold, design: .rounded))
                        .foregroundStyle(metric.tint)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .contentTransition(.numericText())
                    if let unit = metric.unit {
                        Text(unit)
                            .font(DSTypography.unit)
                            .foregroundStyle(DSColor.textSecondary)
                    }
                }
                .frame(height: 44, alignment: .leading)

                if let caption = metric.caption {
                    Text(caption)
                        .font(.system(size: 11, weight: .regular, design: .rounded))
                        .foregroundStyle(DSColor.textTertiary)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)

                if let progress = metric.progress {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(DSColor.surfaceSunken)
                            Capsule()
                                .fill(metric.tint.opacity(0.85))
                                .frame(
                                    width: geo.size.width
                                        * max(0, min(1, progress / 100))
                                )
                        }
                    }
                    .frame(height: 4)
                }
            }
        }
    }
}
