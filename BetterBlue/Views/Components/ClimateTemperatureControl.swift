import BetterBlueKit
import SwiftUI

/// Shared by immediate remote starts and the reservation editor.
struct ClimateTemperatureControl: View {
    @Binding var temperature: KiaEngineReservation.TemperatureLevel

    private var temperatureLevels: [KiaEngineReservation.TemperatureLevel] {
        KiaEngineReservation.TemperatureLevel.allLevels
    }

    private var temperatureIndex: Int {
        temperatureLevels.firstIndex(of: temperature) ?? 5
    }

    private var temperatureReadoutColor: Color {
        if temperature.isFastCooling { return DSColor.accent }
        if temperature.isFastHeating { return DSColor.warning }
        return DSColor.accent
    }

    var body: some View {
        let levels = temperatureLevels
        let maxIndex = levels.count - 1
        let indexBinding = Binding<Double>(
            get: { Double(temperatureIndex) },
            set: { newValue in
                let idx = min(max(Int(newValue.rounded()), 0), maxIndex)
                temperature = levels[idx]
            }
        )

        return VStack(alignment: .leading, spacing: DSSpacing.sm) {
            HStack(alignment: .firstTextBaseline) {
                HStack(spacing: DSSpacing.md) {
                    Image(systemName: "thermometer.medium")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(temperatureReadoutColor)
                        .frame(width: 26, height: 26)
                    Text("设定温度")
                        .dsText(DSTypography.rowLabel)
                }
                Spacer()
                Text(temperature.displayText)
                    .dsText(DSTypography.title, color: temperatureReadoutColor)
                    .monospacedDigit()
            }

            HStack(spacing: DSSpacing.xs) {
                quickClimateChip(
                    title: "急速降温",
                    systemImage: "snowflake",
                    isActive: temperature.isFastCooling,
                    activeTint: DSColor.accent,
                    activeBackground: DSColor.accentSoft
                ) {
                    withAnimation(.easeOut(duration: 0.16)) {
                        temperature = temperature.isFastCooling ? .celsius(22) : .low
                    }
                }

                quickClimateChip(
                    title: "急速升温",
                    systemImage: "flame.fill",
                    isActive: temperature.isFastHeating,
                    activeTint: DSColor.warning,
                    activeBackground: DSColor.warning.opacity(0.14)
                ) {
                    withAnimation(.easeOut(duration: 0.16)) {
                        temperature = temperature.isFastHeating ? .celsius(22) : .high
                    }
                }
            }

            HStack(spacing: DSSpacing.sm) {
                temperatureStepButton(systemImage: "minus") {
                    let next = max(0, temperatureIndex - 1)
                    withAnimation(.easeOut(duration: 0.12)) {
                        temperature = levels[next]
                    }
                }
                .disabled(temperatureIndex <= 0)

                Slider(value: indexBinding, in: 0...Double(maxIndex), step: 1)
                    .tint(temperatureReadoutColor)
                    .accessibilityLabel("设定温度")
                    .accessibilityValue(temperature.displayText)

                temperatureStepButton(systemImage: "plus") {
                    let next = min(maxIndex, temperatureIndex + 1)
                    withAnimation(.easeOut(duration: 0.12)) {
                        temperature = levels[next]
                    }
                }
                .disabled(temperatureIndex >= maxIndex)
            }

            HStack {
                Text("Low")
                    .dsText(DSTypography.label, color: temperature.isFastCooling ? DSColor.accent : DSColor.textTertiary)
                Spacer()
                Text("22°C")
                    .dsText(DSTypography.label, color: DSColor.textTertiary)
                Spacer()
                Text("High")
                    .dsText(DSTypography.label, color: temperature.isFastHeating ? DSColor.warning : DSColor.textTertiary)
            }
            .padding(.horizontal, 44)
        }
    }

    private func quickClimateChip(
        title: String,
        systemImage: String,
        isActive: Bool,
        activeTint: Color,
        activeBackground: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.system(size: 13, weight: .semibold))
                Text(title)
                    .font(.system(size: 13, weight: isActive ? .semibold : .medium, design: .rounded))
            }
            .foregroundStyle(isActive ? activeTint : DSColor.textPrimary)
            .frame(maxWidth: .infinity, minHeight: 36)
            .glassEffect(.regular.tint(isActive ? activeBackground : nil).interactive(), in: .rect(cornerRadius: DSRadius.button))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    private func temperatureStepButton(systemImage: String, action: @escaping () -> Void) -> some View {
        DSCircleGlyphButton(systemImage: systemImage, tint: DSColor.textPrimary, action: action)
            .accessibilityLabel(systemImage == "minus" ? "降低温度" : "提高温度")
            .buttonRepeatBehavior(.enabled)
    }
}
