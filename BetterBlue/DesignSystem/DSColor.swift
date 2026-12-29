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
    /// 深色用近黑灰，而非纯黑——纯黑会让车辆场景悬空、层次消失。
    static let canvas = Color.dynamic(light: 0xF3F5F8, dark: 0x0C0F16)
    /// Card background — the standard content plane.
    static let surface = Color.dynamic(light: 0xFFFFFF, dark: 0x1B202B)
    /// A layer raised off a card (nested tile, pressed row, chip).
    static let surfaceElevated = Color.dynamic(light: 0xEDF1F7, dark: 0x252C39)
    /// A recessed well (progress-bar track, input field).
    static let surfaceSunken = Color.dynamic(light: 0xE6E9EE, dark: 0x14151A)

    // MARK: - Text

    /// Titles, large numbers, anything primary.
    static let textPrimary = Color.dynamic(light: 0x111114, dark: 0xF5F5F7)
    /// Supporting copy — status lines, captions, units.
    static let textSecondary = Color.dynamic(light: 0x495365, dark: 0xBAC2D0)
    /// Footnotes and de-emphasised metadata. Not for values the user needs.
    static let textTertiary = Color.dynamic(light: 0x596375, dark: 0xA0AABD)
    /// Text on a filled accent button.
    static let textOnAccent = Color.dynamic(light: 0xFFFFFF, dark: 0x0A0A0C)

    // MARK: - Lines

    /// Hairline between rows and around cards.
    static let separator = Color.dynamic(light: 0x111114, lightOpacity: 0.08,
                                        dark: 0xF5F5F7, darkOpacity: 0.10)
    /// Slightly stronger line for card outlines that must read at a glance.
    static let border = Color.dynamic(light: 0x111114, lightOpacity: 0.14,
                                      dark: 0xF5F5F7, darkOpacity: 0.16)

    // MARK: - Liquid Glass

    static let glassInsetCard = glassColor(light: surfaceElevated, dark: .black.withAlphaComponent(0.22))
    // Approximate 40% black over the dark card surface without sampling the backdrop.
    static let glassInsetCardReducedTransparency = glassColor(light: surfaceElevated, dark: UIColor(hex: 0x10131A))
    static let glassHighContrastStroke = glassColor(light: border, dark: .white.withAlphaComponent(0.30))
    static let glassHairline = glassColor(light: separator, dark: .white.withAlphaComponent(0.07))
    static let glassTextShadowDark = Color.black.opacity(0.32)
    static let glassTextShadowLight = Color.white.opacity(0.45)

    private static func glassColor(light: Color, dark: UIColor) -> Color {
        let day = UIColor(light)
        return Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? dark : day.resolvedColor(with: traits)
        })
    }

    // MARK: - Immersive hero

    /// 首屏沉浸区的背景渐变顶色（与 canvas 衔接）
    static let heroTop = Color.dynamic(light: 0xE0EAF7, dark: 0x0E182F)
    /// 首屏沉浸区的背景渐变底色（向 canvas 过渡）
    static let heroBottom = canvas
    /// 车模下方的接地阴影色
    static let heroShadow = Color.dynamic(light: 0x1B2836, lightOpacity: 0.16,
                                          dark: 0x000000, darkOpacity: 0.45)

    // MARK: - Accents

    /// The one saturated colour on a screen: primary actions and the
    /// single most important state.
    static let accent = Color.dynamic(light: 0x0059BF, dark: 0x74B9FF)
    /// A quieter fill derived from the accent, for selected chips and bars.
    static let accentSoft = Color.dynamic(light: 0x0066CC, lightOpacity: 0.12,
                                          dark: 0x63AEFF, darkOpacity: 0.18)
    /// Heating and defrost targets are settings, independent of safety warnings.
    static let climateHeat = Color.dynamic(light: 0xB33D0A, dark: 0xFF9F63)

    /// Healthy / locked / charging-complete state.
    static let success = Color.dynamic(light: 0x116A40, dark: 0x30D781)
    /// Attention: an open door, a low tyre, a pending confirmation.
    static let warning = Color.dynamic(light: 0x854900, dark: 0xFFB85B)
    /// Failure: a stopped action, a failed request, an open boot while driving.
    static let danger = Color.dynamic(light: 0xAD3029, dark: 0xFF8B83)

    // MARK: - Translucent helpers

    /// A neutral wash used for pressed states and icon backgrounds.
    static let fillSoft = Color.dynamic(light: 0x111114, lightOpacity: 0.05,
                                        dark: 0xF5F5F7, darkOpacity: 0.07)

    /// The card plane in a form AppKit/UIKit APIs want (sheet chrome).
    static var surfaceUIColor: UIColor {
        UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(hex: 0x1B202B)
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

    /// `Color(hex: 0x1E1F24)` — RGB, no alpha channel.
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
