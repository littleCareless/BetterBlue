//
//  DSButton.swift
//  BetterBlue
//
//  Three buttons and no more: a filled primary, an outlined secondary,
//  and a circular glyph for the quick actions. Presses are a small
//  scale change plus a slight dim — no bounce, no ripple.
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
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
            }
            .foregroundStyle(DSColor.textOnAccent)
            .padding(.horizontal, DSSpacing.xl)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(
                Capsule(style: .continuous)
                    .fill(DSColor.accent)
            )
            .opacity(isEnabled ? 1 : 0.4)
        }
        .buttonStyle(DSButtonPressStyle())
        .disabled(!isEnabled || isBusy)
    }
}

// MARK: - Secondary

/// An outlined button for everything that isn't the primary action.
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
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
            }
            .foregroundStyle(DSColor.textPrimary)
            .padding(.horizontal, DSSpacing.lg)
            .frame(minHeight: 44)
            .background(
                Capsule(style: .continuous)
                    .fill(DSColor.surfaceElevated)
            )
            .overlay(
                Capsule(style: .continuous)
                    .stroke(DSColor.border, lineWidth: 1)
            )
            .opacity(isEnabled ? 1 : 0.4)
        }
        .buttonStyle(DSButtonPressStyle())
        .disabled(!isEnabled || isBusy)
    }
}

// MARK: - Circular glyph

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
                ZStack {
                    Circle()
                        .fill(isActive ? DSColor.accentSoft : DSColor.surfaceElevated)
                    Circle()
                        .stroke(isActive ? DSColor.accent.opacity(0.45) : DSColor.border,
                                lineWidth: 1)
                    if isBusy {
                        ProgressView()
                            .controlSize(.small)
                            .tint(tint)
                    } else {
                        Image(systemName: systemImage)
                            .font(.system(size: diameter * 0.36, weight: .medium))
                            .foregroundStyle(isEnabled ? tint : DSColor.textTertiary)
                            .contentTransition(.symbolEffect(.replace))
                    }
                }
                .frame(width: diameter, height: diameter)
                if let title {
                    Text(title)
                        .font(DSTypography.label)
                        .foregroundStyle(isEnabled ? DSColor.textSecondary : DSColor.textTertiary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
            }
        }
        .buttonStyle(DSButtonPressStyle())
        .disabled(!isEnabled || isBusy)
        .accessibilityLabel(title ?? systemImage)
    }
}

// MARK: - Press feedback

/// Scale to 0.96 and dim slightly on press. Deliberately short.
struct DSButtonPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

// MARK: - Icon-only chrome button

/// The small round button used in card headers (refresh, close). 36pt,
/// no label.
struct DSCircleGlyphButton: View {
    let systemImage: String
    var tint: Color = DSColor.textSecondary
    var isBusy = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().fill(DSColor.fillSoft)
                if isBusy {
                    ProgressView().controlSize(.small).tint(tint)
                } else {
                    Image(systemName: systemImage)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(tint)
                }
            }
            .frame(width: 36, height: 36)
        }
        .buttonStyle(DSButtonPressStyle())
        .disabled(isBusy)
    }
}
