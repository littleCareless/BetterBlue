//
//  VehicleTimelineProvider.swift
//  BetterBlueWidget
//
//  Created by Mark Schmidt on 8/29/25.
//

import BetterBlueKit
import SwiftData
import SwiftUI
import WidgetKit

struct VehicleWidgetEntry: TimelineEntry {
    let date: Date
    let vehicle: VehicleEntity?
    let configuration: VehicleWidgetIntent
    let appearance = WidgetVehicleSummary.readTheme() ?? "system"

    /// Presence grade as of this entry's date, so a flip entry
    /// renders stale without any reload or network access.
    var presence: VehiclePresence {
        VehiclePresenceResolver.presence(
            lastReportedAt: vehicle?.lastUpdated, engineOn: vehicle?.engineOn, now: date
        )
    }
}

struct VehicleTimelineProvider: AppIntentTimelineProvider {
    func placeholder(in _: Context) -> VehicleWidgetEntry {
        VehicleWidgetEntry(date: Date(), vehicle: nil, configuration: VehicleWidgetIntent())
    }

    func snapshot(for configuration: VehicleWidgetIntent, in _: Context) async -> VehicleWidgetEntry {
        if let shared = WidgetVehicleSummary.read() {
            return VehicleWidgetEntry(date: Date(), vehicle: target(configuration, in: shared), configuration: configuration)
        }
        if let vehicle = configuration.vehicle {
            return VehicleWidgetEntry(date: Date(), vehicle: vehicle, configuration: configuration)
        }

        // Try to get the first available vehicle
        do {
            let vehicles = try await VehicleQuery().suggestedEntities()
            let firstVehicle = vehicles.first
            return VehicleWidgetEntry(date: Date(), vehicle: firstVehicle, configuration: configuration)
        } catch {
            return VehicleWidgetEntry(date: Date(), vehicle: nil, configuration: configuration)
        }
    }

    func timeline(for configuration: VehicleWidgetIntent, in context: Context) async -> Timeline<VehicleWidgetEntry> {
        let currentDate = Date()
        // Read only the published snapshot or local SwiftData. App events invalidate the timeline.
        let vehicles = (try? await VehicleQuery().suggestedEntities()) ?? []
        let updatedVehicle = target(configuration, in: vehicles)

        #if DEBUG
        // No VIN, address, account or vehicle readings in this diagnostic.
        if context.family == .systemMedium || context.family == .systemSmall {
            let report = [
                "medium": context.family == .systemMedium,
                "vehicle": updatedVehicle != nil,
                "fuel": updatedVehicle?.gasFuelPercentage != nil,
                "timestamp": updatedVehicle?.lastUpdated != nil,
                "artwork": UIImage(named: "WidgetK5") != nil,
                "fourControls": updatedVehicle?.homeControls.count == 4
            ]
            let file = URL.cachesDirectory.appendingPathComponent("widget-timeline.json")
            try? JSONEncoder().encode(report).write(to: file, options: .atomic)
        }
        #endif

        // Flip entry: at the presence transition instant the system
        // swaps in the stale caption by itself — no reload budget
        // spent, no network. Policy asks for a reload after the
        // flip (or in 6h) so fresh data can replace the snapshot.
        var entries = [VehicleWidgetEntry(date: currentDate, vehicle: updatedVehicle, configuration: configuration)]
        let flip = VehiclePresenceResolver.nextTransitionDate(
            lastReportedAt: updatedVehicle?.lastUpdated, engineOn: updatedVehicle?.engineOn, now: currentDate
        )
        if let flip {
            entries.append(VehicleWidgetEntry(date: flip, vehicle: updatedVehicle, configuration: configuration))
        }
        let nextRefresh = flip ?? currentDate.addingTimeInterval(6 * 60 * 60)
        return Timeline(entries: entries, policy: .after(nextRefresh))
    }

    private func target(_ configuration: VehicleWidgetIntent, in vehicles: [VehicleEntity]) -> VehicleEntity? {
        guard let selected = configuration.vehicle else { return vehicles.first }
        return vehicles.first { $0.vin == selected.vin }
    }

}
