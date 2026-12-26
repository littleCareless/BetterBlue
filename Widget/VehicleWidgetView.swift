//
//  VehicleWidgetView.swift
//  BetterBlueWidget
//
//  Created by Mark Schmidt on 8/29/25.
//

import AppIntents
import BetterBlueKit
import SwiftUI
import WidgetKit

struct VehicleWidgetEntryView: View {
    let entry: VehicleWidgetEntry

    @Environment(\.colorScheme) private var scheme
    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        let dark = entry.appearance == "dark" || (entry.appearance != "light" && scheme == .dark)
        let ink: Color = renderingMode == .fullColor ? (dark ? .white : .black) : .primary
        if let vehicle = entry.vehicle {
            let name = entry.configuration.effectiveBackgroundName(for: vehicle)
            VehicleControlsWidget(
                vehicle: vehicle,
                buttons: entry.configuration.slotButtons,
                followHome: entry.configuration.followHome,
                textColor: ink,
                showGasPercent: entry.configuration.showGasPercentage,
                presence: entry.presence
            )
            .containerBackground(for: .widget) {
                LinearGradient(
                    gradient: Gradient(colors: WidgetBackground.gradient(name, dark: dark)),
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
        } else {
            VStack {
                Image(systemName: "car.fill")
                    .font(.largeTitle)
                    .foregroundColor(ink.opacity(0.72))
                Text("暂无车辆")
                    .font(.headline)
                Text("请打开应用并确认车辆")
                    .font(.caption)
                    .foregroundColor(ink.opacity(0.72))
            }
            .containerBackground(for: .widget) {
                dark ? Color.black : Color.white
            }
        }
    }
}

struct VehicleControlsWidget: View {
    let vehicle: VehicleEntity
    let buttons: [ConfiguredWidgetButton]
    let followHome: Bool
    let textColor: Color
    let showGasPercent: Bool
    var presence: VehiclePresence = .live
    @Environment(\.widgetFamily) private var family

    var body: some View {
        GarageWidget(vehicle: vehicle, ink: textColor, customButtons: followHome ? nil : buttons,
                     family: family, showGasPercent: showGasPercent, presence: presence)
    }
}

// WidgetKit supplies the appearance for each rendering, even with a suspended host.
enum WidgetBackground {
    static func gradient(_ name: String, dark: Bool) -> [Color] {
        let base: [Color] = dark
            ? [Color(red: 0.075, green: 0.085, blue: 0.115), Color(red: 0.14, green: 0.16, blue: 0.205)]
            : [.white, .white]
        guard name != "default",
              let colors = BBVehicle.availableBackgrounds.first(where: { $0.name == name })?.gradient,
              !colors.isEmpty else { return base }
        // Keep the chosen hue but bound luminance for the matching foreground.
        return colors.map { $0.mix(with: dark ? .black : .white, by: 0.68) }
    }
}

extension WidgetActionEntity {
    /// Maps a configured action onto its concrete control intent,
    /// targeting the widget's vehicle (or, for a preset-specific
    /// action, the preset's own vehicle). Lives here — not next to the
    /// entity — because the control intents are iOS-only while the
    /// entity is shared with the watch widget target.
    func makeIntent(for vehicle: VehicleEntity) -> (any AppIntent)? {
        switch kind {
        case .lock:
            let intent = LockVehicleControlIntent()
            intent.vehicle = vehicle
            return intent
        case .unlock:
            let intent = UnlockVehicleControlIntent()
            intent.vehicle = vehicle
            return intent
        case .stopClimate:
            let intent = StopClimateControlIntent()
            intent.vehicle = vehicle
            return intent
        case .startClimate:
            let intent = StartClimateControlIntent()
            if let presetId, let presetVin {
                guard presetVin == vehicle.vin else { return nil }
                intent.preset = ClimatePresetEntity(
                    id: presetId,
                    vehicleVin: presetVin,
                    vehicleName: presetVehicleName ?? vehicle.displayName,
                    presetName: presetName ?? "Climate",
                    presetIcon: presetIcon ?? "fan",
                    isSelected: false
                )
            } else {
                intent.preset = vehicle.selectedPreset
            }
            return intent
        case .none:
            return nil
        }
    }

    /// Icon to render on the button. A preset-specific start-climate
    /// action carries the preset's own icon; the generic "Start
    /// Climate" resolves to the vehicle's selected-preset icon so the
    /// button matches what it'll actually run.
    func displayIcon(for vehicle: VehicleEntity) -> String {
        if kind == .startClimate, presetId == nil {
            return vehicle.selectedPreset?.presetIcon ?? iconName
        }
        return iconName
    }
}

private func garagePreview() -> VehicleWidgetEntry {
    var vehicle = VehicleEntity(id: .init(), displayName: "凯酷", vin: "preview", fuelType: .gas,
                                rangeText: "328 公里", gasFuelPercentage: 58, timestamp: .now, backgroundColorName: "default")
    vehicle.gasRange = "328 公里"
    vehicle.isLocked = true
    vehicle.lastUpdated = .now
    vehicle.isClimateOn = false
    return VehicleWidgetEntry(date: .now, vehicle: vehicle, configuration: VehicleWidgetIntent())
}

#Preview(as: .systemSmall) { BetterBlueWidget() } timeline: { garagePreview() }
#Preview(as: .systemMedium) { BetterBlueWidget() } timeline: { garagePreview() }
#Preview(as: .systemLarge) { BetterBlueWidget() } timeline: { garagePreview() }

struct LockScreenVehicleWidgetView: View {
    let entry: VehicleWidgetEntry
    /// What the circular ring shows in its center — the percentage
    /// widget and the range widget share this one view.
    var circularCenter: VehicleRingGauge.Center = .percentage
    @Environment(\.widgetFamily) private var family

    var body: some View {
        if let vehicle = entry.vehicle {
            switch family {
            case .accessoryCircular:
                LockScreenRangeWidget(vehicle: vehicle, center: circularCenter, presence: entry.presence)
                    .containerBackground(for: .widget) {
                        Color.clear
                    }
            case .accessoryRectangular:
                LockScreenWideRangeWidget(vehicle: vehicle, presence: entry.presence)
                    .containerBackground(for: .widget) {
                        Color.clear
                    }
            default:
                LockScreenRangeWidget(vehicle: vehicle, presence: entry.presence)
                    .containerBackground(for: .widget) {
                        Color.clear
                    }
            }
        } else {
            Image(systemName: "car.fill")
                .foregroundColor(.secondary)
                .font(.title2)
                .containerBackground(for: .widget) {
                    Color.clear
                }
        }
    }
}

/// Battery-widget-style ring: the SYSTEM accessoryCircular gauge (270°
/// arc with a bottom gap and rounded caps — the exact rendering Apple's
/// Batteries lock-screen widget uses, unlike the old hand-drawn full
/// circle), with the fuel glyph in the gap and a configurable center.
struct VehicleRingGauge: View {
    enum Center { case percentage, range }
    let vehicle: VehicleEntity
    let center: Center

    private var percentage: Double { vehicle.gasFuelPercentage ?? 0 }

    /// "203 mi" → ("203", "mi") so the unit can render small under the
    /// number inside the ring; non-splittable text passes through whole.
    private var rangeParts: (String, String?) {
        let parts = vehicle.rangeText.split(separator: " ", maxSplits: 1)
        guard parts.count == 2 else { return (vehicle.rangeText, nil) }
        return (String(parts[0]), String(parts[1]))
    }

    var body: some View {
        Gauge(value: percentage, in: 0 ... 100) {
            Image(systemName: "fuelpump.fill")
        } currentValueLabel: {
            switch center {
            case .percentage:
                Text(vehicle.gasFuelPercentage == nil ? "—" : "\(Int(percentage.rounded()))%")
                    .minimumScaleFactor(0.6)
            case .range:
                let (value, unit) = rangeParts
                // Explicit fonts so BOTH lines reliably fit the gauge's
                // small center slot — with the default text size the unit
                // line gets squeezed out entirely.
                VStack(spacing: -1) {
                    Text(value)
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .minimumScaleFactor(0.5)
                    if let unit {
                        Text(unit)
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .gaugeStyle(.accessoryCircular)
        .widgetAccentable()
    }
}

struct LockScreenRangeWidget: View {
    let vehicle: VehicleEntity
    var center: VehicleRingGauge.Center = .percentage
    var presence: VehiclePresence = .live

    var body: some View {
        VehicleRingGauge(vehicle: vehicle, center: center)
            .opacity(presence == .offline ? 0.55 : 1)
            .accessibilityLabel(presence == .live ? vehicle.displayName : "\(vehicle.displayName)，数据已过期")
    }
}

struct LockScreenWideRangeWidget: View {
    let vehicle: VehicleEntity
    var presence: VehiclePresence = .live

    var body: some View {
        HStack(spacing: 10) {
            // Percentage ring on the left, name + range beside it.
            VehicleRingGauge(vehicle: vehicle, center: .percentage)

            VStack(alignment: .leading, spacing: 1) {
                Text(vehicle.displayName)
                    .fontWeight(.medium)
                    .lineLimit(1)

                if presence == .live || presence == .unknown {
                    Text(vehicle.rangeText)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                } else {
                    Label(presence == .offline ? "多日未更新" : "数据已过期", systemImage: "clock")
                        .font(.caption)
                        .foregroundColor(.orange)
                        .lineLimit(1)
                }
            }

            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

#Preview(as: .accessoryCircular) {
    BetterBlueLockScreenWidget()
} timeline: {
    let placeholderVehicle = VehicleEntity(
        id: .init(),
        displayName: "Model Y",
        vin: "test",
        fuelType: .gas,
        rangeText: "280 mi",
        gasFuelPercentage: 75.0,
        timestamp: Date(),
        backgroundColorName: "white"
    )

    VehicleWidgetEntry(date: .now, vehicle: placeholderVehicle, configuration: VehicleWidgetIntent())
}

#Preview(as: .accessoryRectangular) {
    BetterBlueLockScreenWidget()
} timeline: {
    let placeholderVehicle = VehicleEntity(
        id: .init(),
        displayName: "Ioniq 5",
        vin: "test",
        fuelType: .gas,
        rangeText: "250 mi",
        gasFuelPercentage: 85.0,
        timestamp: Date(),
        backgroundColorName: "white"
    )

    VehicleWidgetEntry(date: .now, vehicle: placeholderVehicle, configuration: VehicleWidgetIntent())
}

#Preview(as: .accessoryCircular) {
    BetterBlueLockScreenRangeWidget()
} timeline: {
    let placeholderVehicle = VehicleEntity(
        id: .init(),
        displayName: "Model Y",
        vin: "test",
        fuelType: .gas,
        rangeText: "280 mi",
        gasFuelPercentage: 75.0,
        timestamp: Date(),
        backgroundColorName: "white"
    )

    VehicleWidgetEntry(date: .now, vehicle: placeholderVehicle, configuration: VehicleWidgetIntent())
}

private struct GarageWidget: View {
    let vehicle: VehicleEntity
    let ink: Color
    let customButtons: [ConfiguredWidgetButton]?
    let family: WidgetFamily
    let showGasPercent: Bool
    var presence: VehiclePresence = .live
    private var compact: Bool { family == .systemSmall }
    private var large: Bool { family == .systemLarge }

    private var artwork: some View {
        (UIImage(named: "WidgetK5").map { Image(uiImage: $0) } ?? Image(systemName: "car.side.fill")).resizable().scaledToFit()
            .shadow(color: .black.opacity(0.22), radius: 3, y: 4)
            .accessibilityHidden(true)
    }

    private var fuel: Double? {
        guard let value = vehicle.gasFuelPercentage, value.isFinite, (0...100).contains(value) else { return nil }
        return value
    }

    private func controlIcon(_ icon: String, title: String) -> some View {
        VStack(spacing: 5) {
            Image(systemName: icon)
            if large { Text(title).font(.caption).lineLimit(1).minimumScaleFactor(0.75) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
    }

    private var readings: some View {
        VStack(alignment: large ? .trailing : .leading, spacing: 3) {
            Text(status).font(.system(size: compact ? 12 : 14, weight: .medium))
                .foregroundStyle(presence == .offline ? ink.opacity(0.55) : ink)
            HStack(spacing: 3) {
                if presence == .stale || presence == .offline {
                    Image(systemName: "clock")
                }
                Text(update)
            }
            .font(.system(size: compact ? 10 : 12))
            .foregroundStyle(presence == .stale || presence == .offline ? Color.orange : ink.opacity(0.62))
        }.frame(maxWidth: family == .systemMedium ? 135 : nil, alignment: .leading)
    }

    private var status: String {
        let lock = vehicle.isLocked.map { $0 ? "已落锁" : "未落锁" }
        let range = vehicle.gasRange.flatMap { $0.contains("暂无") ? nil : $0 }
        let values = [lock, range].compactMap { $0 }
        return values.isEmpty ? "暂无车况" : values.joined(separator: " · ")
    }

    private var update: String {
        guard let date = vehicle.lastUpdated else { return "暂无更新时间" }
        switch presence {
        case .live, .unknown:
            return ChinaDisplayTime.compact(date) + " 更新"
        case .stale:
            return "更新于 " + ChinaDisplayTime.compact(date) + " · 数据可能已过期"
        case .offline:
            return "多日未更新 · " + ChinaDisplayTime.compact(date)
        }
    }

    private var url: URL {
        URL(string: "betterblue://vehicle")!.appendingPathComponent(vehicle.vin)
    }

    var body: some View {
        GeometryReader { geo in
            let footer = compact ? 44.0 : large ? 64.0 : max(44, geo.size.height * 0.315)
            let bar = compact ? geo.size.width * 0.36 : 96.0
            VStack(spacing: 0) {
                if large {
                    HStack {
                        Text(vehicle.displayName).font(.headline).lineLimit(1)
                        Spacer()
                        if let climate = vehicle.isClimateOn {
                            Label(climate ? "空调已开启" : "空调已关闭", systemImage: "fan")
                                .font(.caption).foregroundStyle(ink.opacity(0.7))
                        }
                    }.padding(.horizontal, 18).padding(.top, 16)
                    artwork.frame(maxWidth: .infinity, maxHeight: .infinity).padding(.horizontal, 28)
                }
                VStack(alignment: .leading, spacing: compact ? 3 : 5) {
                    HStack(spacing: 6) {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(alignment: .firstTextBaseline, spacing: 2) {
                                if showGasPercent {
                                    Text(fuel.map { String(Int($0.rounded())) } ?? "—")
                                    Text("%").font(.system(size: compact ? 12 : 15, weight: .semibold, design: .rounded))
                                } else {
                                    Image(systemName: "fuelpump.fill").font(.headline)
                                }
                            }
                            .font(.system(size: compact ? 24 : 34, weight: .semibold, design: .rounded))
                            Capsule().fill(ink.opacity(0.16))
                                .overlay(alignment: .leading) {
                                    if let fuel, fuel > 0 {
                                        Capsule().fill(presence == .offline ? Color.gray : (fuel <= 15 ? Color.orange : Color.green))
                                            .frame(width: bar * fuel / 100)
                                    }
                                }.frame(width: bar, height: 3)
                        }
                        if compact { artwork.frame(height: geo.size.height * 0.29) }
                        if large { Spacer(); readings }
                    }
                    if !large { readings }
                }
                .lineLimit(1).minimumScaleFactor(0.72)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, compact ? 12 : 16).padding(.trailing, large ? 16 : 8)
                .padding(.vertical, large ? 14 : 0)
                .frame(maxHeight: large ? nil : .infinity)
                .overlay(alignment: .trailing) {
                    if family == .systemMedium {
                        artwork.frame(width: geo.size.width * 0.48).padding(.trailing, 9)
                    }
                }
                Rectangle().fill(ink.opacity(0.13)).frame(height: 0.5)
                HStack(spacing: 0) {
                    if let customButtons {
                        ForEach(Array(customButtons.enumerated()), id: \.offset) { _, button in
                            if let intent = button.action.makeIntent(for: vehicle) {
                                Button(intent: intent) {
                                    controlIcon(button.action.displayIcon(for: vehicle), title: button.action.title)
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(button.color(for: vehicle))
                                .accessibilityLabel(button.action.title)
                            }
                        }
                    } else {
                        ForEach(Array(vehicle.homeControls.enumerated()), id: \.offset) { index, control in
                            if index > 0 { Rectangle().fill(ink.opacity(0.13)).frame(width: 0.5) }
                            Link(destination: url.appending(queryItems: [URLQueryItem(name: "control", value: control.id)])) {
                                controlIcon(control.icon, title: control.title)
                            }.accessibilityLabel(control.title)
                        }
                    }
                }.font(.system(size: compact ? 17 : 21)).frame(height: footer)
            }.foregroundStyle(ink)
        }
        .widgetURL(url)
    }
}
