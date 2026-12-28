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
                Text("请编辑小组件并重新选择车辆")
                    .font(.caption)
                    .foregroundColor(ink.opacity(0.72))
            }
            .foregroundStyle(ink)
            .multilineTextAlignment(.center)
            .padding(8)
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
            : [Color(red: 0.89, green: 0.93, blue: 0.98), .white]
        guard name != "default",
              let colors = BBVehicle.availableBackgrounds.first(where: { $0.name == name })?.gradient,
              !colors.isEmpty else { return base }
        // Keep the chosen hue but bound luminance for the matching foreground.
        return colors.map { $0.mix(with: dark ? .black : .white, by: 0.68) }
    }
}

extension WidgetActionEntity {
    /// Maps a configured action onto its concrete control intent,
    /// targeting only the widget's vehicle. Lives here — not next to the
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
            guard let preset = climatePreset(for: vehicle) else { return nil }
            let intent = StartClimateControlIntent()
            intent.preset = preset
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
    let vehicle = VehicleEntity(id: .init(), displayName: "凯酷", vin: "preview", fuelType: .gas,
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
                .accessibilityLabel("驰弦，暂无车辆")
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

    var presence: VehiclePresence = .live

    private var reading: String {
        switch center {
        case .percentage: vehicle.displayFuel ?? "—"
        case .range: vehicle.displayRange ?? "—"
        }
    }

    private var symbol: String {
        switch presence {
        case .live: "fuelpump.fill"
        case .stale, .offline: "clock.fill"
        case .unknown: "questionmark.circle"
        }
    }

    private var valueLabel: some View {
        let parts = reading.split(separator: " ", maxSplits: 1)
        return VStack(spacing: 0) {
            Text(String(parts.first ?? "—"))
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .minimumScaleFactor(0.7)
            if parts.count == 2 {
                Text(String(parts[1])).font(.system(size: 10, weight: .medium))
            }
        }
        .lineLimit(1)
    }

    var body: some View {
        Group {
            if let percentage = vehicle.validFuel {
                Gauge(value: percentage, in: 0...100) {
                    Image(systemName: symbol)
                } currentValueLabel: {
                    valueLabel
                }
                .gaugeStyle(.accessoryCircular)
            } else {
                // A missing fuel report must not draw an empty-tank ring.
                VStack(spacing: 1) {
                    Image(systemName: symbol).font(.caption)
                    valueLabel
                }
            }
        }
        .widgetAccentable()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(vehicle.displayName)
        .accessibilityValue([presence.widgetWarning, "油量" + (vehicle.displayFuel ?? "未知"),
                             "续航" + (vehicle.displayRange ?? "未知")].compactMap { $0 }.joined(separator: "，"))
    }
}

struct LockScreenRangeWidget: View {
    let vehicle: VehicleEntity
    var center: VehicleRingGauge.Center = .percentage
    var presence: VehiclePresence = .live

    var body: some View {
        VehicleRingGauge(vehicle: vehicle, center: center, presence: presence)
    }
}

struct LockScreenWideRangeWidget: View {
    let vehicle: VehicleEntity
    var presence: VehiclePresence = .live

    var body: some View {
        HStack(spacing: 7) {
            VehicleRingGauge(vehicle: vehicle, center: .percentage, presence: presence)
                .frame(width: 48)
            VStack(alignment: .leading, spacing: 1) {
                Text(vehicle.displayName).font(.caption).fontWeight(.medium)
                Text(vehicle.displayRange ?? "续航未知")
                    .font(.headline.monospacedDigit())
                if let warning = presence.widgetWarning {
                    Text(warning).font(.caption2).fontWeight(.semibold)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

#Preview(as: .accessoryCircular) { BetterBlueLockScreenWidget() } timeline: { garagePreview() }
#Preview(as: .accessoryRectangular) { BetterBlueLockScreenWidget() } timeline: { garagePreview() }
#Preview(as: .accessoryCircular) { BetterBlueLockScreenRangeWidget() } timeline: { garagePreview() }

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
        K5FactoryImage(compactCrop: true)
            .shadow(color: .black.opacity(0.22), radius: 3, y: 4)
            .accessibilityHidden(true)
    }

    private var lock: String {
        guard presence == .live else { return "锁态待核对" }
        return vehicle.isLocked.map { $0 ? "已上锁" : "未上锁" } ?? "锁态未知"
    }

    private var update: String {
        if let warning = presence.widgetWarning { return warning }
        guard let date = vehicle.lastUpdated else { return "时间未知" }
        return ChinaDisplayTime.compact(date)
    }

    private var header: some View {
        HStack(spacing: 5) {
            Text(vehicle.displayName).font(.system(size: compact ? 13 : 16, weight: .semibold))
            Spacer(minLength: 0)
            if presence == .live, let locked = vehicle.isLocked {
                Image(systemName: locked ? "lock.fill" : "lock.open.fill")
                if !compact { Text(lock) }
            } else {
                Image(systemName: "questionmark.circle")
                if !compact { Text(lock) }
            }
            if large, presence == .live, let climate = vehicle.isClimateOn {
                Label(climate ? "空调已开" : "空调已关", systemImage: "fan")
            }
        }
        .font(.system(size: compact ? 12 : 13, weight: .medium))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([vehicle.displayName, lock, large && presence == .live
            ? vehicle.isClimateOn.map { $0 ? "空调已开" : "空调已关" } : nil].compactMap { $0 }.joined(separator: "，"))
    }

    private var readings: some View {
        let parts = vehicle.displayRange?.split(separator: " ", maxSplits: 1) ?? []
        return VStack(alignment: .leading, spacing: compact ? 2 : 4) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(String(parts.first ?? "—"))
                    .font(.system(size: compact ? 23 : 32, weight: .semibold, design: .rounded))
                Text(parts.count == 2 ? String(parts[1]) : "续航")
                    .font(.system(size: compact ? 11 : 14, weight: .medium))
            }
            HStack(spacing: 4) {
                Image(systemName: "fuelpump.fill")
                if showGasPercent || vehicle.validFuel == nil {
                    Text(vehicle.displayFuel ?? "—")
                }
                if let fuel = vehicle.validFuel {
                    Capsule().fill(ink.opacity(0.15))
                        .overlay(alignment: .leading) {
                            GeometryReader { bar in
                                Capsule()
                                    .fill(presence != .live ? ink.opacity(0.55) : (fuel <= 15 ? Color.orange : Color.green))
                                    .frame(width: bar.size.width * fuel / 100)
                            }
                        }
                        .frame(maxWidth: compact ? 36 : 70, minHeight: 4, maxHeight: 4)
                }
            }
            .font(.system(size: compact ? 11 : 13, weight: .medium))
        }
        .monospacedDigit()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("续航\(vehicle.displayRange ?? "未知")，油量\(vehicle.displayFuel ?? "未知")")
    }

    private var report: some View {
        HStack(spacing: 4) {
            Image(systemName: presence == .live ? "clock" : "exclamationmark.circle.fill")
            Text(update)
            if !compact, presence != .live, let date = vehicle.lastUpdated {
                Text(ChinaDisplayTime.compact(date))
            }
        }
        .font(.system(size: compact ? 11 : 12, weight: presence == .live ? .regular : .semibold))
        .foregroundStyle(ink.opacity(presence == .live ? 0.74 : 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([presence.widgetWarning, vehicle.lastUpdated.map { "车辆上报于" + ChinaDisplayTime.record($0) }]
            .compactMap { $0 }.joined(separator: "，"))
    }

    private func controlIcon(_ icon: String, title: String, color: Color? = nil) -> some View {
        VStack(spacing: compact ? 2 : 4) {
            Image(systemName: icon)
                .font(.system(size: compact ? 15 : 18, weight: .medium))
                .foregroundStyle(color ?? ink)
                .frame(height: compact ? 17 : 22)
            Text(title)
                .font(.system(size: compact ? 10 : 12, weight: .medium))
                .lineLimit(1)
                .minimumScaleFactor(compact ? 0.9 : 0.8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
    }

    private var controls: some View {
        HStack(spacing: 0) {
            if let customButtons {
                ForEach(Array(customButtons.enumerated()), id: \.offset) { _, button in
                    if let intent = button.action.makeIntent(for: vehicle) {
                        let action = button.action
                        let title = action.presetName.map { "启动" + $0 } ?? action.kind.defaultTitle
                        Button(intent: intent) {
                            controlIcon(action.displayIcon(for: vehicle),
                                        title: compact ? action.kind.shortTitle : title,
                                        color: button.color(for: vehicle).mix(with: ink, by: 0.2))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(vehicle.displayName)，\(title)")
                        .accessibilityHint(action.kind == .startClimate ? "确认后远程启动发动机" : "发送遥控请求")
                    } else if button.action.kind == .startClimate {
                        controlIcon("exclamationmark.circle", title: "重选场景")
                    }
                }
            } else if let url = vehicle.widgetURL {
                ForEach(Array(vehicle.homeControls.enumerated()), id: \.offset) { _, control in
                    Link(destination: url.appending(queryItems: [URLQueryItem(name: "control", value: control.id)])) {
                        controlIcon(control.icon, title: compact ? control.shortTitle : control.title)
                    }
                    .accessibilityLabel("\(vehicle.displayName)，\(control.title)")
                    .accessibilityHint("打开驰弦选择操作")
                }
            } else {
                Text("请在驰弦中重新选择车辆").font(.caption)
            }
        }
        .frame(height: compact ? 44 : large ? 64 : 50)
        .background(ink.opacity(0.055))
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: compact ? 2 : 4) {
                header
                if large {
                    HStack {
                        readings.frame(width: 155)
                        Spacer(minLength: 4)
                        report
                    }
                    artwork.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    HStack(spacing: 2) {
                        readings.frame(maxWidth: .infinity, alignment: .leading)
                        artwork.frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    report
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, compact ? 11 : 16)
            .padding(.vertical, compact ? 7 : 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if customButtons?.isEmpty != true { controls }
        }
        .foregroundStyle(ink)
        .widgetURL(vehicle.widgetURL)
    }
}

private extension GarageControl {
    var shortTitle: String {
        switch id {
        case "doors": "车锁"
        case "hornLight": "鸣笛"
        case "trunk": "尾箱"
        default: title
        }
    }
}

private extension WidgetActionKind {
    var shortTitle: String {
        switch self {
        case .startClimate: "启动"
        case .stopClimate: "停止"
        default: defaultTitle
        }
    }
}
