import BetterBlueKit
import SwiftUI

/// Shared by immediate remote starts and the reservation editor.
struct ClimateTemperatureControl: View {
    typealias Level = KiaEngineReservation.TemperatureLevel
    @Binding var temperature: Level
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var index: Int { Level.allLevels.firstIndex(of: temperature) ?? 5 }

    private var tint: Color {
        switch temperature {
        case .low: DSColor.accent
        case .high: DSColor.warning
        case .celsius(let value): value > 22 ? DSColor.warning : DSColor.accent
        }
    }

    private var readout: String {
        switch temperature {
        case .low: "最低温"
        case .high: "最高温"
        case .celsius: temperature.displayText
        }
    }

    var body: some View {
        let last = Level.allLevels.count - 1
        VStack(spacing: DSSpacing.xs) {
            HStack(spacing: DSSpacing.sm) {
                stepButton(-1)
                VStack(spacing: 0) {
                    Text("目标温度")
                        .dsText(DSTypography.caption, color: DSColor.textSecondary)
                    Text(readout)
                        .dsText(.largeTitle.weight(.medium).monospacedDigit(), color: tint)
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                        .contentTransition(.numericText())
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: index)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine)
                stepButton(1)
            }
            .dsGlassGroup()

            Slider(value: Binding(
                get: { Double(index) },
                set: { temperature = Level.allLevels[min(last, max(0, Int($0.rounded())))] }
            ), in: 0...Double(last), step: 1)
            .tint(tint)
            .accessibilityLabel("目标温度")
            .accessibilityValue(readout)

            HStack {
                Text("最低温")
                Spacer()
                Text("22°C")
                Spacer()
                Text("最高温")
            }
            .dsText(DSTypography.label, color: DSColor.textSecondary)
            .accessibilityHidden(true)

            ClimateChoiceLayout {
                extremeButton(.low, title: "急速降温", icon: "snowflake", color: DSColor.accent)
                extremeButton(.high, title: "急速升温", icon: "flame.fill", color: DSColor.warning)
            }
        }
        .sensoryFeedback(.selection, trigger: index)
    }

    private func stepButton(_ offset: Int) -> some View {
        let next = index + offset
        let canStep = Level.allLevels.indices.contains(next)
        return DSCircleGlyphButton(systemImage: offset < 0 ? "minus" : "plus",
                                   tint: canStep ? DSColor.textPrimary : DSColor.textTertiary) {
            // Re-evaluate the current level on every repeat, including at both limits.
            let target = index + offset
            if Level.allLevels.indices.contains(target) { temperature = Level.allLevels[target] }
        }
        .disabled(!canStep)
        .accessibilityLabel(offset < 0 ? "降低温度" : "提高温度")
        .accessibilityValue(readout)
        .buttonRepeatBehavior(.enabled)
    }

    private func extremeButton(_ level: Level, title: String, icon: String, color: Color) -> some View {
        ClimateChoiceButton(title: title, icon: icon, tint: color, isSelected: temperature == level) {
            temperature = temperature == level ? .celsius(22) : level
        }
        .accessibilityHint(temperature == level ? "再次轻点恢复到 22 摄氏度" : "只调整目标温度")
    }
}

/// Keep native button activation and the same selection cues across both editors.
struct ClimateChoiceLayout<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @ViewBuilder var content: Content

    var body: some View {
        let layout = typeSize >= .xxLarge
            ? AnyLayout(VStackLayout(spacing: DSSpacing.xs))
            : AnyLayout(HStackLayout(spacing: DSSpacing.xs))
        layout { content }
            .dsGlassGroup(spacing: DSSpacing.xs)
    }
}

struct ClimateChoiceButton: View {
    let title: String
    var icon: String?
    var tint: Color = DSColor.accent
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: DSSpacing.xxs) {
                if let symbol = isSelected ? "checkmark.circle.fill" : icon {
                    Image(systemName: symbol)
                        .accessibilityHidden(true)
                }
                Text(title)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .dsText(.subheadline.weight(isSelected ? .semibold : .medium),
                    color: isSelected ? tint : DSColor.textPrimary)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
            .dsGlass(.regular, tint: isSelected ? tint.opacity(0.15) : nil,
                     interactive: true, in: .rounded(DSRadius.button))
        }
        .buttonStyle(DSPressStyle())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
