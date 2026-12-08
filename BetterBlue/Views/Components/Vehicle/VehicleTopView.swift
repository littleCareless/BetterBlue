//
//  VehicleTopView.swift
//  BetterBlue
//
//  上帝视角的车模：俯视轮廓 + 四轮 + 胎压状态。
//
//  Drawn with SwiftUI shapes rather than a 3D asset：下拉时侧视图缩小
//  淡出、俯视图放大淡入，两张图之间的过渡就是"变身"本身。
//

import SwiftUI

struct VehicleTopView: View {
    /// Where each tyre stands, clockwise from the front left:
    /// front-left, front-right, rear-left, rear-right.
    var tireStates: [VehicleHeroCard.StatusChip.State] = []
    var hasWarning = false
    /// 0 → 侧视仍在，1 → 完全俯视。驱动缩放与透明度。
    var progress: CGFloat = 1

    private let designSize = CGSize(width: 240, height: 360)

    private var glowColor: Color { hasWarning ? DSColor.danger : DSColor.accent }

    var body: some View {
        ZStack {
            // 车身光影：俯视时顶面受光更强。
            Ellipse()
                .fill(
                    RadialGradient(
                        colors: [
                            glowColor.opacity(0.30 * progress),
                            glowColor.opacity(0),
                        ],
                        center: .center,
                        startRadius: 0,
                        endRadius: 150
                    )
                )
                .frame(width: 300, height: 340)
                .blur(radius: 10)

            wheels
            carBody
            tireLabels
        }
        .frame(width: designSize.width, height: designSize.height)
        .scaleEffect(0.86 + 0.14 * progress)
        .opacity(Double(progress))
    }

    // MARK: - Body

    private var carBody: some View {
        ZStack {
            // 车身
            RoundedRectangle(cornerRadius: 56, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            DSColor.textPrimary.opacity(0.92),
                            DSColor.textPrimary.opacity(0.52),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(width: 146, height: 300)
                .overlay(
                    RoundedRectangle(cornerRadius: 56, style: .continuous)
                        .stroke(DSColor.textPrimary.opacity(0.10), lineWidth: 1)
                )

            // 座舱 / 车顶
            RoundedRectangle(cornerRadius: 34, style: .continuous)
                .fill(DSColor.surface.opacity(0.35))
                .frame(width: 104, height: 146)

            // 前挡风
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(DSColor.canvas.opacity(0.55))
                .frame(width: 96, height: 38)
                .offset(y: -84)

            // 后窗
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(DSColor.canvas.opacity(0.45))
                .frame(width: 88, height: 28)
                .offset(y: 96)

            // 车头灯
            HStack(spacing: 84) {
                Capsule().fill(DSColor.surface.opacity(0.55)).frame(width: 18, height: 6)
                Capsule().fill(DSColor.surface.opacity(0.55)).frame(width: 18, height: 6)
            }
            .offset(y: -136)

            // 尾灯
            HStack(spacing: 84) {
                Capsule().fill(DSColor.danger.opacity(0.55)).frame(width: 20, height: 5)
                Capsule().fill(DSColor.danger.opacity(0.55)).frame(width: 20, height: 5)
            }
            .offset(y: 136)
        }
    }

    // MARK: - Wheels + tyre badges

    private var wheels: some View {
        ZStack {
            ForEach(0 ..< 4, id: \.self) { index in
                let x: CGFloat = index % 2 == 0 ? -84 : 84
                let y: CGFloat = index < 2 ? -92 : 92
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(DSColor.canvas)
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .stroke(DSColor.border, lineWidth: 1)
                    )
                    .frame(width: 22, height: 58)
                    .offset(x: x, y: y)
            }
        }
    }

    /// 四枚胎压徽标贴在轮子外侧。
    private var tireLabels: some View {
        ZStack {
            ForEach(0 ..< 4, id: \.self) { index in
                let x: CGFloat = index % 2 == 0 ? -100 : 100
                let y: CGFloat = index < 2 ? -92 : 92
                tireBadge(index: index)
                    .offset(x: x, y: y)
            }
        }
    }

    /// 胎压徽标：只在车模变成俯视时淡入，贴在四个轮子外侧。
    private func tireBadge(index: Int) -> some View {
        let state = index < tireStates.count ? tireStates[index] : .neutral
        let text: String = switch state {
        case .ok: "正常"
        case .warning: "偏低"
        case .neutral: "—"
        }
        let color: Color = switch state {
        case .ok: DSColor.success
        case .warning: DSColor.warning
        case .neutral: DSColor.textTertiary
        }
        return Text(text)
            .font(.system(size: 10, weight: .semibold, design: .rounded))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(DSColor.surfaceElevated, in: Capsule())
            .overlay(Capsule().stroke(DSColor.border, lineWidth: 1))
    }
}
