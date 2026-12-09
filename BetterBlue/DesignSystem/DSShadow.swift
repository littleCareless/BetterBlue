//
//  DSShadow.swift
//  BetterBlue
//
//  Shadows are quiet. On the dark canvas they mostly disappear, which
//  is the point: depth on dark comes from the surface value (canvas →
//  card → elevated), not from a glow. On light they lift a card a few
//  pixels off the page and nothing more.
//

import SwiftUI

enum DSShadow {
    struct Style {
        let color: Color
        let radius: CGFloat
        let y: CGFloat
    }

    /// A resting card.
    static let card = Style(
        color: Color.dynamic(light: 0x111114, lightOpacity: 0.06,
                             dark: 0x000000, darkOpacity: 0.35),
        radius: 24,
        y: 8
    )

    /// A floating element above cards (menu, banner, sheet).
    static let floating = Style(
        color: Color.dynamic(light: 0x111114, lightOpacity: 0.10,
                             dark: 0x000000, darkOpacity: 0.50),
        radius: 32,
        y: 12
    )

    /// A pressed-in well: a very short shadow under the top edge.
    static let inset = Style(
        color: Color.dynamic(light: 0x111114, lightOpacity: 0.05,
                             dark: 0x000000, darkOpacity: 0.30),
        radius: 4,
        y: 1
    )
}

extension View {
    /// Apply one of the design system's shadows.
    func dsShadow(_ style: DSShadow.Style) -> some View {
        shadow(color: style.color, radius: style.radius, x: 0, y: style.y)
    }
}
