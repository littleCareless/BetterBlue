//
//  VehicleStatusBar.swift
//  BetterBlue
//
//  A one-line state strip that opens into its controls: climate
//  ("空调 · 22°C · 运行中") and charging ("充电 · 充电中 · 6.2 kW").
//  Collapsed it is a readout; expanded it is the place the commands
//  live, so the sheet's top stays quiet once the user is done with it.
//

import SwiftUI

struct VehicleStatusBar<Expanded: View>: View {
    var icon: String
    var tint: Color = DSColor.textSecondary
    let title: String
    let value: String
    /// A second line shown only when expanded.
    var detail: String?
    /// Shown at the trailing edge while collapsed (a state glyph).
    var trailingIcon: String?
    var isExpandable = true
    @ViewBuilder var expanded: Expanded

    @State private var isExpanded = false

    var body: some View {
        DSCard(variant: .standard, padding: DSSpacing.md) {
            VStack(alignment: .leading, spacing: 0) {
                Button {
                    guard isExpandable else { return }
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.9)) {
                        isExpanded.toggle()
                    }
                } label: {
                    header
                }
                .buttonStyle(.plain)
                .disabled(!isExpandable)

                if isExpanded {
                    VStack(alignment: .leading, spacing: DSSpacing.sm) {
                        Rectangle()
                            .fill(DSColor.separator)
                            .frame(height: 1)
                        expanded
                    }
                    .padding(.top, DSSpacing.sm)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
    }

    private var header: some View {
        HStack(spacing: DSSpacing.sm) {
            ZStack {
                Circle().fill(DSColor.surfaceElevated)
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(tint)
                    .symbolEffect(.pulse, isActive: trailingIcon == "bolt.fill")
            }
            .frame(width: 36, height: 36)

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .dsText(DSTypography.label, color: DSColor.textSecondary)
                Text(value)
                    .dsText(DSTypography.rowLabel)
                    .lineLimit(1)
            }

            Spacer(minLength: DSSpacing.xs)

            if let trailingIcon {
                Image(systemName: trailingIcon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(tint)
            }

            if isExpandable {
                Image(systemName: "chevron.down")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(DSColor.textTertiary)
                    .rotationEffect(.degrees(isExpanded ? 180 : 0))
            }
        }
        .contentShape(Rectangle())
    }
}

// MARK: - Expanded content helpers

/// A row of small action buttons inside an expanded status bar.
struct DSStatusActionRow: View {
    let actions: [DSStatusAction]

    var body: some View {
        HStack(spacing: DSSpacing.xs) {
            ForEach(actions) { action in
                Button(action: action.action) {
                    VStack(spacing: DSSpacing.xxs) {
                        Image(systemName: action.systemImage)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(action.isDestructive ? DSColor.danger : DSColor.textPrimary)
                        Text(action.title)
                            .font(DSTypography.label)
                            .foregroundStyle(DSColor.textSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(DSColor.surfaceElevated, in: RoundedRectangle(cornerRadius: DSRadius.inset, style: .continuous))
                }
                .buttonStyle(DSButtonPressStyle())
                .disabled(action.isBusy)
            }
        }
    }
}

struct DSStatusAction: Identifiable {
    let id: String
    let title: String
    let systemImage: String
    var isDestructive = false
    var isBusy = false
    let action: () -> Void
}
