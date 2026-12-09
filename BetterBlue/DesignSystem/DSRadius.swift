//
//  DSRadius.swift
//  BetterBlue
//
//  One corner scale for the whole app. Cards are big and soft; the
//  tiles nested inside them step down by exactly the padding between
//  them, so the corners stay concentric rather than parallel.
//

import CoreGraphics

enum DSRadius {
    /// A full-bleed sheet or the hero card at the top of one.
    static let sheet: CGFloat = 38
    /// The standard card.
    static let card: CGFloat = 24
    /// A tile or well nested inside a card (card − 8pt of padding).
    static let inset: CGFloat = 16
    /// A small chip, swatch or inline field.
    static let small: CGFloat = 10
    /// Buttons and list rows.
    static let button: CGFloat = 14
    /// A capsule: radius = half the height, any height.
    static let capsule: CGFloat = 999
}
