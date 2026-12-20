import ActivityKit
import AppIntents
import BetterBlueKit
import SwiftUI
import WidgetKit

struct VehicleActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: VehicleActivityAttributes.self) { context in
            VehicleActivitySummary(context: context)
                .padding()
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.center) {
                    VehicleActivitySummary(context: context)
                }
            } compactLeading: {
                ActivityIndicator(context: context)
            } compactTrailing: {
                Text(context.isStale ? "待刷新" : context.state.activityType.message(for: context.state.activityState))
                    .font(.caption2)
                    .lineLimit(1)
            } minimal: {
                ActivityIndicator(context: context)
            }
        }
    }
}

private struct ActivityIndicator: View {
    let context: ActivityViewContext<VehicleActivityAttributes>

    var body: some View {
        if context.isStale || context.state.activityType == .charging {
            Image(systemName: "clock").foregroundStyle(.secondary)
        } else if context.state.activityState == .failed {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
        } else if context.state.isRefreshing || context.state.activityState == .starting {
            ProgressView()
        } else {
            Image(systemName: context.state.climatePresetIcon ?? "fan.fill").foregroundStyle(.blue)
        }
    }
}

private struct VehicleActivitySummary: View {
    let context: ActivityViewContext<VehicleActivityAttributes>

    var body: some View {
        HStack(spacing: 12) {
            ActivityIndicator(context: context)
            VStack(alignment: .leading) {
                Text(context.state.vehicleName ?? context.attributes.vehicleName).font(.headline)
                Text(context.isStale ? "状态待刷新" : context.state.activityType.message(for: context.state.activityState))
                if let preset = context.state.climatePresetName {
                    Text(preset).font(.caption).foregroundStyle(.secondary)
                }
                Text(ChinaDisplayTime.compact(context.state.status.lastUpdated)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if context.state.activityType == .climate || context.state.activityType == .debug {
                Button(intent: StopLiveActivityIntent(vin: context.attributes.vin, activityType: context.state.activityType)) {
                    Label("停止", systemImage: "power")
                }
                .disabled(context.state.isRefreshing)
            }
        }
    }
}
