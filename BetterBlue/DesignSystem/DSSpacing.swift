//
//  DSSpacing.swift
//  BetterBlue
//
//  A 4-point grid. Every gap, inset and padding in the app comes from
//  here (or is derived from here), so screens share a rhythm instead of
//  each inventing its own numbers.
//
//      4 · 8 · 12 · 16 · 20 · 24 · 32
//

import CoreGraphics

enum DSSpacing {
    /// Hairline separation inside a chip or between an icon and its label.
    static let xxs: CGFloat = 4
    /// Tight stack: icon → text, title → subtitle.
    static let xs: CGFloat = 8
    static let xs2_5: CGFloat = 10
    /// Rows within a group.
    static let sm: CGFloat = 12
    /// Padding inside a compact card; gap between tiles.
    static let md: CGFloat = 16
    /// Page margin; padding inside a standard card.
    static let lg: CGFloat = 20
    /// Padding inside a large card; gap between cards.
    static let xl: CGFloat = 24
    /// Between a page's major sections.
    static let xxl: CGFloat = 32

    /// Left and right page margin for a full-screen page.
    static let pageMargin = md
    /// Gap between two stacked cards.
    static let cardGap = sm
    /// Optical spacing for adjacent glass controls.
    static let glassGroup: CGFloat = 10
    /// Gutter between the columns of a two-up metric row.
    static let columnGap: CGFloat = 10
}
