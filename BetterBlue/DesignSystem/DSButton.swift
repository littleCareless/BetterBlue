//
//  DSButton.swift
//  BetterBlue
//
import SwiftUI

// MARK: - Primary

/// The single filled, high-contrast button on a screen.
struct DSPrimaryButton: View {
    let title: String
    var systemImage: String?
    var isBusy = false
    var isEnabled = true
    let action: () -> Void

    init(
        _ title: String,
        systemImage: String? = nil,
        isBusy: Bool = false,
        isEnabled: Bool = true,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.isBusy = isBusy
        self.isEnabled = isEnabled
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: DSSpacing.xs) {
                if isBusy {
                    ProgressView().tint(DSColor.textOnAccent)
                } else if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 15, weight: .semibold))
                }
                Text(title)
                    .font(.body.weight(.semibold))
            }
            .frame(maxWidth: .infinity)
            .foregroundStyle(DSColor.textOnAccent)
        }
        .controlSize(.large)
        .buttonStyle(.glassProminent)
        .tint(DSColor.accent)
        .disabled(!isEnabled || isBusy)
        .accessibilityValue(isBusy ? "处理中" : "")
    }
}

// MARK: - Secondary

/// A glass button for everything that isn't the primary action.
struct DSSecondaryButton: View {
    let title: String
    var systemImage: String?
    var isBusy = false
    var isEnabled = true
    let action: () -> Void

    init(
        _ title: String,
        systemImage: String? = nil,
        isBusy: Bool = false,
        isEnabled: Bool = true,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.isBusy = isBusy
        self.isEnabled = isEnabled
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: DSSpacing.xs) {
                if isBusy {
                    ProgressView().tint(DSColor.textSecondary)
                } else if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 15, weight: .semibold))
                }
                Text(title)
                    .font(.body.weight(.semibold))
            }
            .foregroundStyle(DSColor.textPrimary)
        }
        .controlSize(.large)
        .buttonStyle(.glass)
        .disabled(!isEnabled || isBusy)
        .accessibilityValue(isBusy ? "处理中" : "")
    }
}

// MARK: - Circular glyph

/// Give Liquid Glass its foreground directly. Inside a GlassEffectContainer
/// an overlay on an empty glass disc can be sampled as part of the backdrop.
struct DSGlassIcon<Foreground: View>: View {
    let diameter: CGFloat
    var material: DSGlassMaterial = .regular
    var tint: Color?
    @ViewBuilder var foreground: Foreground

    var body: some View {
        foreground
            .font(.system(size: diameter <= 44 ? 16 : 20, weight: .semibold))
            .symbolRenderingMode(.monochrome)
            .frame(width: diameter, height: diameter)
            .contentShape(Circle())
            .dsGlass(material, tint: tint, interactive: true, in: .circle,
                     fallbackFill: DSColor.surfaceElevated)
    }
}

/// A round icon button — the quick actions in the sheet. The glyph
/// carries the state colour; the circle itself stays neutral so four of
/// them in a row don't turn into a traffic light.
struct DSIconButton: View {
    let systemImage: String
    var title: String?
    var tint: Color = DSColor.textPrimary
    var diameter: CGFloat = 56
    var isBusy = false
    var isEnabled = true
    var isActive = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: DSSpacing.xs) {
                DSGlassIcon(diameter: diameter, tint: isActive ? DSColor.accentSoft : nil) {
                    if isBusy {
                        ProgressView()
                            .controlSize(.small)
                            .tint(tint)
                    } else {
                        Image(systemName: systemImage)
                            .foregroundStyle(isEnabled ? tint : DSColor.textTertiary)
                            .contentTransition(.symbolEffect(.replace))
                    }
                }
                if let title {
                    Text(title)
                        .font(DSTypography.label)
                        .foregroundStyle(isEnabled ? DSColor.textSecondary : DSColor.textTertiary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(DSPressStyle(scale: 0.94))
        .disabled(!isEnabled || isBusy)
        .accessibilityValue(isBusy ? "处理中" : "")
        .accessibilityLabel(title ?? systemImage)
    }
}

// MARK: - Icon-only chrome button

/// The round button used in card headers. Keep a 44pt hit area.
struct DSCircleGlyphButton: View {
    let systemImage: String
    var tint: Color = DSColor.textSecondary
    var isBusy = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            DSGlassIcon(diameter: 44) {
                if isBusy {
                    ProgressView().controlSize(.small).tint(tint)
                } else {
                    Image(systemName: systemImage)
                        .foregroundStyle(tint)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(DSPressStyle(scale: 0.94))
        .disabled(isBusy)
        .accessibilityValue(isBusy ? "处理中" : "")
    }
}

/// Keep the native Button's tap cancellation and hit region while animating
/// just the label. Use a smaller displacement for wide cards and rows.
struct DSPressStyle: ButtonStyle {
    var scale: CGFloat = 0.985
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let pressed = isEnabled && configuration.isPressed
        configuration.label
            .scaleEffect(pressed && !reduceMotion ? scale : 1)
            .opacity(pressed ? (reduceMotion ? 0.65 : 0.82) : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.09), value: pressed)
    }
}
