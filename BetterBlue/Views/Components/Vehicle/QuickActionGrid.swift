//
//  QuickActionGrid.swift
//  BetterBlue
//
//  The four round actions under the metrics: lock, climate, charge and
//  navigate. Tap runs the action; a long press opens the same menu the
//  row used to, so both directions of every command stay reachable
//  without a second row of controls.
//

import SwiftUI

struct QuickAction: Identifiable {
    let id: String
    let title: String
    let systemImage: String
    var tint: Color = DSColor.textPrimary
    /// State is "on" — filled accent circle.
    var isActive = false
    var isBusy = false
    var isEnabled = true
    /// Long-press menu. `nil` for actions with only one direction.
    var menu: AnyView?
    let action: () -> Void
}

struct QuickActionGrid: View {
    let actions: [QuickAction]

    static let height: CGFloat = 78

    var body: some View {
        HStack(alignment: .top, spacing: DSSpacing.md) {
            ForEach(actions) { action in
                cell(action)
                    .frame(maxWidth: .infinity)
            }
        }
        .dsGlassGroup()
        .frame(height: Self.height, alignment: .top)
    }

    @ViewBuilder
    private func cell(_ action: QuickAction) -> some View {
        if let menu = action.menu {
            Menu {
                menu
            } label: {
                label(action)
            } primaryAction: {
                action.action()
            }
            .buttonStyle(DSPressStyle(scale: 0.94))
            .disabled(!action.isEnabled || action.isBusy)
        } else {
            Button(action: action.action) {
                label(action)
            }
            .buttonStyle(DSPressStyle(scale: 0.94))
            .disabled(!action.isEnabled || action.isBusy)
        }
    }

    private func label(_ action: QuickAction) -> some View {
        VStack(spacing: DSSpacing.xs) {
            ZStack {
                if action.isBusy {
                    ProgressView()
                        .controlSize(.small)
                        .tint(action.isActive ? .white : action.tint)
                } else {
                    Image(systemName: action.systemImage)
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundStyle(
                            action.isActive
                                ? Color.white
                                : (action.isEnabled ? action.tint : DSColor.textTertiary)
                        )
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .frame(width: 56, height: 56)
            .dsGlass(tint: action.isActive ? DSColor.accent : nil, interactive: true,
                     in: .circle, fallbackFill: action.isActive ? DSColor.accent : DSColor.surfaceElevated)

            Text(action.title)
                .font(DSTypography.label)
                .foregroundStyle(
                    action.isEnabled ? DSColor.textSecondary : DSColor.textTertiary
                )
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(action.title)
        .accessibilityAddTraits(.isButton)
    }
}
