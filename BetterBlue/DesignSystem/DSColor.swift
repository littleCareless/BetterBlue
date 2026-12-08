//
//  DSColor.swift
//  BetterBlue
//
//  The app's colour vocabulary. Every view asks for a role
//  (`DSColor.surface`, `DSColor.textSecondary`, …) instead of naming
//  a system colour, so the palette can be tuned in one place and every
//  screen follows.
//
//  All colours are dynamic: a light value and a dark value, resolved by
//  the system from the effective appearance. The dark palette leads —
//  near-black canvas, well-separated card and floating layers — because
//  the vehicle UI is read in the car, at night, more often than not.
//
//  Every foreground role clears 4.5:1 against the surface it is meant
//  to sit on. `DSColor.textTertiary` is the floor (≈4.6:1 on the
//  lightest light surface); use `textSecondary` for anything the user
//  must read.
//

import SwiftUI
import UIKit

enum DSColor {
    // MARK: - Surfaces

    /// Page background, behind every card.
    static let canvas = Color.dynamic(light: 0xF4F4F6, dark: 0x0A0A0C)
    /// Card background — the standard content plane.
    static let surface = Color.dynamic(light: 0xFFFFFF, dark: 0x16161A)
    /// A layer raised off a card (nested tile, pressed row, chip).
    static let surfaceElevated = Color.dynamic(light: 0xF1F1F4, dark: 0x22222A)
    /// A recessed well (progress-bar track, input field).
    static let surfaceSunken = Color.dynamic(light: 0xE7E7EC, dark: 0x0F0F12)

    // MARK: - Text

    /// Titles, large numbers, anything primary.
    static let textPrimary = Color.dynamic(light: 0x111114, dark: 0xF5F5F7)
    /// Supporting copy — status lines, captions, units.
    static let textSecondary = Color.dynamic(light: 0x5C5C66, dark: 0xA1A1AA)
    /// Footnotes and de-emphasised metadata. Not for values the user needs.
    static let textTertiary = Color.dynamic(light: 0x6E6E78, dark: 0x8E8E96)
    /// Text on a filled accent button.
    static let textOnAccent = Color.dynamic(light: 0xFFFFFF, dark: 0x0A0A0C)

    // MARK: - Lines

    /// Hairline between rows and around cards.
    static let separator = Color.dynamic(light: 0x111114, lightOpacity: 0.08,
                                        dark: 0xF5F5F7, darkOpacity: 0.10)
    /// Slightly stronger line for card outlines that must read at a glance.
    static let border = Color.dynamic(light: 0x111114, lightOpacity: 0.14,
                                      dark: 0xF5F5F7, darkOpacity: 0.16)

    // MARK: - Accents

    /// The one saturated colour on a screen: primary actions and the
    /// single most important state.
    static let accent = Color.dynamic(light: 0x1F5FCC, dark: 0x64A8FF)
    /// A quieter fill derived from the accent, for selected chips and bars.
    static let accentSoft = Color.dynamic(light: 0x1F5FCC, lightOpacity: 0.12,
                                          dark: 0x64A8FF, darkOpacity: 0.18)

    /// Healthy / locked / charging-complete state.
    static let success = Color.dynamic(light: 0x1E7F4A, dark: 0x4CC38A)
    /// Attention: an open door, a low tyre, a pending confirmation.
    static let warning = Color.dynamic(light: 0x8F4E00, dark: 0xE8A33D)
    /// Failure: a stopped action, a failed request, an open boot while driving.
    static let danger = Color.dynamic(light: 0xC4342B, dark: 0xE5726A)

    // MARK: - Translucent helpers

    /// A neutral wash used for pressed states and icon backgrounds.
    static let fillSoft = Color.dynamic(light: 0x111114, lightOpacity: 0.05,
                                        dark: 0xF5F5F7, darkOpacity: 0.07)

    /// The card plane in a form AppKit/UIKit APIs want (sheet chrome).
    static var surfaceUIColor: UIColor {
        UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(hex: 0x16161A)
                : UIColor(hex: 0xFFFFFF)
        }
    }
}

// MARK: - Construction helpers

extension Color {
    /// A colour that resolves to one hex value in light mode and another
    /// in dark mode.
    static func dynamic(
        light: UInt32,
        lightOpacity: Double = 1,
        dark: UInt32,
        darkOpacity: Double = 1
    ) -> Color {
        Color(uiColor: UIColor { traits in
            if traits.userInterfaceStyle == .dark {
                UIColor(hex: dark).withAlphaComponent(darkOpacity)
            } else {
                UIColor(hex: light).withAlphaComponent(lightOpacity)
            }
        })
    }

    /// `Color(hex: 0x16161A)` — RGB, no alpha channel.
    init(hex: UInt32, opacity: Double = 1) {
        self.init(uiColor: UIColor(hex: hex).withAlphaComponent(opacity))
    }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}
