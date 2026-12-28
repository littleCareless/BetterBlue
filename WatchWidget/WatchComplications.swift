//
//  WatchComplications.swift
//  WatchWidget
//
//  Created by Mark Schmidt on 1/25/26.
//

import BetterBlueKit
import SwiftData
import SwiftUI
import WidgetKit

@MainActor
enum WatchVehicleSelection {
    static func key(_ car: BBVehicle) -> String {
        "v2|\(car.accountId.uuidString)|\(car.id.uuidString)"
    }

    static func available(_ car: BBVehicle) -> Bool {
        !car.isDeleted && car.modelContext != nil && !car.isHidden &&
            car.account?.isDeleted == false && car.account?.modelContext === car.modelContext &&
            car.account?.id == car.accountId
    }

    static func resolve(_ selected: String?, among cars: [BBVehicle]) -> BBVehicle? {
        guard let selected, !selected.isEmpty else { return cars.first(where: { available($0) }) }
        let matches = cars.filter {
            selected.hasPrefix("v2|") ? selected == key($0) : $0.vin == selected
        }
        guard matches.count == 1, let car = matches.first, available(car) else { return nil }
        return car
    }
}

// Shared by the watch page and complications. Only vehicle reports date a
// China snapshot. A successful cache read can still return an old report.
struct WatchReadings {
    let reportedAt: Date?
    let engineOn: Bool?
    let range: String?
    let fuel: Double?

    @MainActor
    init(_ vehicle: BBVehicle, unit: Distance.Units) {
        reportedAt = vehicle.account?.requiresChinaManualRefresh == true ? vehicle.syncDate : vehicle.lastUpdated
        engineOn = vehicle.engineOn
        let gas = vehicle.gasRange
        if let value = gas?.percentage, value.isFinite, (0...100).contains(value) {
            fuel = value
        } else {
            fuel = nil
        }
        if let distance = gas?.range, distance.length.isFinite, distance.length > 0 {
            range = distance.units.format(distance.length, to: unit)
        } else {
            range = nil
        }
    }

    func presence(at date: Date) -> VehiclePresence {
        VehiclePresenceResolver.presence(lastReportedAt: reportedAt, engineOn: engineOn, now: date)
    }
}

extension VehiclePresence {
    var watchWarning: String? {
        switch self {
        case .live: nil
        case .unknown: "时间未知"
        case .stale: "车况已过期"
        case .offline: "长时间未更新"
        }
    }
}

// MARK: - Timeline Entry and Provider

struct WatchComplicationEntry: TimelineEntry {
    let date: Date
    let vehicleName: String?
    let rangeText: String?
    let fuelPercentage: Double?
    var reportedAt: Date?
    var engineOn: Bool?
    var presence: VehiclePresence {
        VehiclePresenceResolver.presence(lastReportedAt: reportedAt, engineOn: engineOn, now: date)
    }
    var warning: String? { vehicleName == nil ? nil : presence.watchWarning }
    var percentText: String? {
        guard let fuelPercentage, (0...100).contains(fuelPercentage) else { return nil }
        return "\(Int(fuelPercentage.rounded()))%"
    }
    var summary: String {
        guard let vehicleName else { return "驰弦，暂无车辆" }
        return [vehicleName, warning, "油量" + (percentText ?? "未知"), "续航" + (rangeText ?? "未知")]
            .compactMap { $0 }.joined(separator: "，")
    }
    /// User-selected ring tint; `.automatic` follows the watch face.
    var tint: WatchComplicationColor = .automatic

    /// Everything that renders, minus `date` — two entries with equal
    /// content draw the same complication.
    struct Content: Equatable {
        let vehicleName: String?
        let rangeText: String?
        let fuelPercentage: Double?
        let presence: VehiclePresence
        let tint: WatchComplicationColor
    }

    var content: Content {
        Content(
            vehicleName: vehicleName,
            rangeText: rangeText,
            fuelPercentage: fuelPercentage,
            presence: presence,
            tint: tint
        )
    }
}

struct WatchComplicationProvider: TimelineProvider {
    func placeholder(in context: Context) -> WatchComplicationEntry {
        WatchComplicationEntry(
            date: Date(),
            vehicleName: "凯酷",
            rangeText: "328 km",
            fuelPercentage: 58,
            reportedAt: Date()
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (WatchComplicationEntry) -> Void) {
        Task { @MainActor in
            let entry = await fetchEntry()
            completion(entry)
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<WatchComplicationEntry>) -> Void) {
        Task { @MainActor in
            let entry = await fetchEntry()
            let nextUpdate = Calendar.current.date(byAdding: .minute, value: 15, to: Date())!
            // Change the caption locally without moving the existing reload.
            var entries = [entry]
            if let flip = VehiclePresenceResolver.nextTransitionDate(
                lastReportedAt: entry.reportedAt, engineOn: entry.engineOn, now: entry.date,
                horizon: nextUpdate.timeIntervalSince(entry.date)
            ) {
                entries.append(WatchComplicationEntry(
                    date: flip, vehicleName: entry.vehicleName, rangeText: entry.rangeText,
                    fuelPercentage: entry.fuelPercentage, reportedAt: entry.reportedAt,
                    engineOn: entry.engineOn, tint: entry.tint
                ))
            }
            let timeline = Timeline(entries: entries, policy: .after(nextUpdate))
            completion(timeline)
        }
    }

    @MainActor
    private func fetchEntry() async -> WatchComplicationEntry {
        do {
            let modelContainer = try createSharedModelContainer(enableCloudKit: false)
            return try Self.entry(in: ModelContext(modelContainer))
        } catch {
            BBLogger.error(.app, "WatchComplicationProvider: \(error)")
            return WatchComplicationEntry(date: Date(), vehicleName: nil, rangeText: nil, fuelPercentage: nil)
        }
    }

    /// What the complication shows for the store's current contents.
    /// Also compiled into the watch app, which compares it before and
    /// after a change to decide whether a reload is worth spending.
    @MainActor
    static func entry(in context: ModelContext) throws -> WatchComplicationEntry {
        let vehicles = try context.fetch(FetchDescriptor<BBVehicle>(sortBy: [SortDescriptor(\.sortOrder)]))

        // The watch app's Settings can pin the complication to a
        // specific vehicle; otherwise the first visible one. Live
        // read — this extension process outlives settings changes.
        let selected = AppSettings.liveWatchComplicationSelection()
        guard let vehicle = WatchVehicleSelection.resolve(selected, among: vehicles) else {
            return WatchComplicationEntry(date: Date(), vehicleName: nil, rangeText: nil, fuelPercentage: nil)
        }

        // Live read, same reason as the selection above: the cached
        // singleton would keep this process's launch-time unit.
        let readings = WatchReadings(vehicle, unit: AppSettings.liveDistanceUnit())
        return WatchComplicationEntry(
            date: Date(),
            vehicleName: vehicle.displayName,
            rangeText: readings.range,
            fuelPercentage: readings.fuel,
            reportedAt: readings.reportedAt,
            engineOn: readings.engineOn,
            tint: AppSettings.liveWatchComplicationColor()
        )
    }
}

// MARK: - Vehicle Status Complication

struct VehicleStatusComplication: Widget {
    let kind = "com.betterblue.watch.status"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: WatchComplicationProvider()) { entry in
            VehicleStatusComplicationView(entry: entry)
                .containerBackground(.clear, for: .widget)
        }
        .configurationDisplayName("驰弦")
        .description("查看油量与续航")
        .supportedFamilies([
            .accessoryCircular,
            .accessoryCorner,
            .accessoryRectangular,
            .accessoryInline
        ])
    }
}

/// Battery-complication-style ring: `.accessoryCircularCapacity` — the
/// SAME style as the system watch battery complication, so the arc FILLS
/// proportionally instead of the plain accessoryCircular dot-on-a-track
/// marker. No gap glyph in this style, which also stops the unit text
/// from crowding an icon. Tintable from the watch app's Settings.
struct WatchRingGauge: View {
    enum Center { case percentage, range }
    let entry: WatchComplicationEntry
    let center: Center
    @Environment(\.widgetRenderingMode) private var renderingMode

    private var reading: some View {
        let value = center == .percentage ? entry.percentText : entry.rangeText
        let parts = value?.split(separator: " ", maxSplits: 1) ?? []
        return VStack(spacing: 0) {
            Text(String(parts.first ?? "—"))
                .font(.system(size: 16, weight: .semibold, design: .rounded))
                .minimumScaleFactor(0.7)
            if parts.count == 2 {
                Text(String(parts[1])).font(.system(size: 10, weight: .medium))
            }
        }.lineLimit(1)
    }

    var body: some View {
        Group {
            if let percentage = entry.fuelPercentage {
                let ring = Gauge(value: percentage, in: 0...100) {
                    EmptyView()
                } currentValueLabel: {
                    reading
                }
                .gaugeStyle(.accessoryCircularCapacity)
                .widgetAccentable()
                if renderingMode == .fullColor, let color = entry.tint.color {
                    ring.tint(color)
                } else {
                    ring
                }
            } else {
                ZStack {
                    AccessoryWidgetBackground()
                    if entry.vehicleName == nil {
                        Image(systemName: "car.fill")
                    } else {
                        reading
                    }
                }
            }
        }
        .overlay(alignment: .topTrailing) {
            if entry.warning != nil {
                Image(systemName: entry.presence == .unknown ? "questionmark.circle.fill" : "clock.fill")
                    .font(.system(size: 12, weight: .bold))
                    .background(.black, in: Circle())
                    .foregroundStyle(.white)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(entry.summary)
    }
}

struct VehicleStatusComplicationView: View {
    let entry: WatchComplicationEntry
    @Environment(\.widgetFamily) var family

    var body: some View {
        Group {
            switch family {
            case .accessoryCircular:
                WatchRingGauge(entry: entry, center: .percentage)
            case .accessoryCorner:
                Image(systemName: entry.warning == nil ? "car.fill" : "clock.fill")
                    .font(.title2)
                    .widgetLabel {
                        Text(entry.rangeText ?? entry.percentText ?? entry.vehicleName ?? "驰弦")
                    }
            case .accessoryRectangular:
                HStack(spacing: 6) {
                    WatchRingGauge(entry: entry, center: .percentage).frame(width: 46)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(entry.vehicleName ?? "驰弦").font(.caption)
                        Text(entry.rangeText ?? (entry.vehicleName == nil ? "暂无车辆" : "续航未知"))
                            .font(.headline.monospacedDigit())
                        if let warning = entry.warning { Text(warning).font(.caption2) }
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                }
            case .accessoryInline:
                let parts = [entry.warning, entry.rangeText, entry.percentText].compactMap { $0 }
                Label(parts.isEmpty ? entry.vehicleName ?? "驰弦" : parts.joined(separator: " · "),
                      systemImage: entry.warning == nil ? "car.fill" : "clock.fill")
            default:
                Image(systemName: "car.fill")
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(entry.summary)
    }
}

// MARK: - Vehicle Range Complication

/// Circular ring with the remaining RANGE in the center instead of the
/// percentage. Its own kind so it sits alongside the existing percentage
/// complication in the gallery — existing placements keep working and
/// pick up the refreshed ring automatically.
struct VehicleRangeComplication: Widget {
    let kind = "com.betterblue.watch.range"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: WatchComplicationProvider()) { entry in
            WatchRingGauge(entry: entry, center: .range)
                .containerBackground(for: .widget) {
                    Color.clear
                }
        }
        .configurationDisplayName("剩余续航")
        .description("查看油量与剩余续航")
        .supportedFamilies([.accessoryCircular])
    }
}
