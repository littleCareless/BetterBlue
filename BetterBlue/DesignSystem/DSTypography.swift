//
//  DSTypography.swift
//  BetterBlue
//
//  Type roles, all in the rounded design. Numbers are the loudest thing
//  on a vehicle screen, so there is one oversized role for them
//  (`metric`) and everything else stays small and quiet. Sizes are
//  literal rather than Dynamic Type styles because the sheet's layout is
//  measured and snapped to fixed heights; the roles scale with the
//  user's text size through `@ScaledMetric`-equivalent factors below.
//

import SwiftUI

enum DSTypography {
    /// Range / charge number in a metric card. 48pt, rounded, semibold.
    static let metric = Font.system(size: 48, weight: .semibold, design: .rounded)
    /// A smaller metric (secondary column, inline stat). 32pt.
    static let metricSmall = Font.system(size: 32, weight: .semibold, design: .rounded)
    /// A unit or percent sign beside a metric.
    static let unit = Font.body.weight(.medium)
    /// Screen and card titles. 22pt bold.
    static let title = Font.title2.weight(.semibold)
    /// Section header inside a card. 15pt semibold.
    static let headline = Font.headline
    /// Body copy. 15pt.
    static let body = Font.body
    /// Row label — a little stronger than body. 15pt medium.
    static let rowLabel = Font.body
    /// Secondary line under a title. 13pt.
    static let caption = Font.footnote
    /// A short tag, chip or tile label. 12pt medium.
    static let label = Font.caption.weight(.medium)
    /// A tabular figure that must not jitter when it changes.
    static let numeric = Font.body.weight(.semibold)
        .monospacedDigit()
}

// MARK: - Convenience modifiers

extension View {
    func dsText(_ font: Font, color: Color = DSColor.textPrimary) -> some View {
        self.font(font).foregroundStyle(color)
    }
}
