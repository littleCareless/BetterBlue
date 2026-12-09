//
//  VehicleHeroCard.swift
//  BetterBlue
//
//  The top of the vehicle sheet: the car itself, drawn with SF Symbols
//  over a soft glow in the vehicle's own colour, with a row of status
//  chips (lock, doors, boot, tyres) underneath.
//
//  State is carried by three things, in this order of loudness: the
//  outline (danger only when something is actually wrong), the chip
//  colours, and the car's tint. Everything else stays in the neutral
//  scale.
//

import BetterBlueKit
import SwiftUI

struct VehicleHeroCard: View {
    struct StatusChip: Identifiable {
        enum State {
            /// Nothing to report — normal state.
            case neutral
            /// Fine, worth showing as fine (locked, closed).
            case ok
            /// Needs attention (open door, low tyre).
            case warning
        }

        let id: String
        let icon: String
        let text: String
        var state: State = .neutral
    }

    /// The vehicle's customised accent, used only for the glow behind
    /// the car. At this size it reads as ambient light, not as a colour.
    /// 首屏的实时 3D 场景。为空时退回 SF Symbol 剪影。
    var vehicle: BBVehicle?
    var primaryColor: Color
    var isLocked: Bool
    var hasWarning = false
    var chips: [StatusChip] = []
    /// 四轮胎压（前左、前右、后左、后右），供俯视车模显示。
    var tireStates: [StatusChip.State] = []

    /// Art area + chip row + card padding. Fixed so the page's layout
    /// doesn't depend on the vehicle.
    static let height: CGFloat = 288
    private static let artHeight: CGFloat = 196

    /// 0 → 侧视；1 → 俯视。由页面下拉的距离驱动（见
    /// `PersistentVehicleSheet` 的滚动回调），只影响透明度与缩放，
    /// 不参与布局。
    var pull: CGFloat = 0

    var body: some View {
        DSCard(
            variant: .standard,
            padding: DSSpacing.md,
            outline: hasWarning ? DSColor.danger.opacity(0.55) : nil
        ) {
            VStack(spacing: DSSpacing.sm) {
                ZStack {
                    // 俯视车模在这一层淡入；侧视车模缩放淡出。两张视图
                    // 的交叠就是下拉时的"变身"。
                    VehicleTopView(
                        tireStates: tireStates,
                        hasWarning: hasWarning,
                        progress: pull
                    )
                    .scaleEffect(0.62)
                    .opacity(Double(pull))

                    sideView
                        .scaleEffect(1 - 0.08 * pull)
                        .opacity(Double(1 - pull))
                }
                .frame(height: Self.artHeight)
                .clipped()
                chipsRow
                    .opacity(Double(1 - pull))
            }
        }
        .frame(height: Self.height)
    }

    // MARK: - Art

    /// 侧视车模：有真实车辆时是实时 3D 场景，否则是 SF Symbol 剪影。
    @ViewBuilder
    private var sideView: some View {
        if let vehicle {
            VehicleSceneView(
                vehicle: vehicle,
                allowsOrbit: false,
                showsFloor: false,
                paintColor: UIColor(primaryColor)
            )
                .frame(maxWidth: .infinity)
                .allowsHitTesting(false)
        } else {
            carArt
        }
    }

    private var carArt: some View {
        ZStack {
            // Ambient glow in the vehicle's colour.
            Ellipse()
                .fill(
                    RadialGradient(
                        colors: [glowColor.opacity(0.34), glowColor.opacity(0)],
                        center: .center,
                        startRadius: 0,
                        endRadius: 120
                    )
                )
                .frame(width: 320, height: 180)
                .blur(radius: 6)
                .allowsHitTesting(false)

            // Ground line — grounds the silhouette instead of floating it.
            Capsule()
                .fill(DSColor.separator)
                .frame(width: 150, height: 2)
                .offset(y: 52)

            Image(systemName: "car.side.fill")
                .font(.system(size: 104, weight: .regular))
                .foregroundStyle(
                    LinearGradient(
                        colors: [carTopColor, carBottomColor],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .offset(y: -2)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity)
    }

    private var glowColor: Color {
        if hasWarning { return DSColor.danger }
        return isLocked ? DSColor.accent : primaryColor
    }

    private var carTopColor: Color {
        if hasWarning { return DSColor.danger.opacity(0.9) }
        return DSColor.textPrimary.opacity(isLocked ? 0.86 : 0.95)
    }

    private var carBottomColor: Color {
        DSColor.textPrimary.opacity(0.45)
    }

    // MARK: - Chips

    private var chipsRow: some View {
        HStack(spacing: DSSpacing.xxs) {
            ForEach(chips) { chip in
                chipView(chip)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func chipView(_ chip: StatusChip) -> some View {
        HStack(spacing: 4) {
            Image(systemName: chip.icon)
                .font(.system(size: 10, weight: .semibold))
            Text(chip.text)
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .foregroundStyle(chipForeground(chip.state))
        .padding(.horizontal, DSSpacing.xs)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity)
        .background(DSColor.surfaceSunken, in: Capsule())
        .accessibilityElement(children: .combine)
    }

    private func chipForeground(_ state: StatusChip.State) -> Color {
        switch state {
        case .neutral: return DSColor.textSecondary
        case .ok: return DSColor.success
        case .warning: return DSColor.warning
        }
    }
}
