//
//  DSRadius.swift
//  BetterBlue
//
//  One corner scale for the whole app. Cards are big and soft; the
//  tiles nested inside them step down by exactly the padding between
//  them, so the corners stay concentric rather than parallel.
//

import SwiftUI

enum DSRadius {
    static let xs: CGFloat = 8
    static let sm: CGFloat = 10
    static let md: CGFloat = 12
    static let lg: CGFloat = 14
    static let xl: CGFloat = 16
    static let xl2: CGFloat = 22
    static let xl3: CGFloat = 24
    static let xl4: CGFloat = 26
    static let full: CGFloat = 9999

    static func rounded(_ radius: CGFloat) -> RoundedRectangle {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
    }


    /// A full-bleed sheet or the hero card at the top of one.
    static let sheet: CGFloat = 38
    /// The standard card.
    static let card: CGFloat = xl
    /// A tile or well nested inside a card.
    static let inset: CGFloat = md
    /// A small chip, swatch or inline field.
    static let small: CGFloat = sm
    /// Buttons and list rows.
    static let button: CGFloat = lg
    /// A capsule: radius = half the height, any height.
    static let capsule: CGFloat = 999
}
