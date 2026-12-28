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
                Text(context.activityCaption)
                    .font(.caption2)
                    .lineLimit(1)
            } minimal: {
                ActivityIndicator(context: context)
            }
        }
    }
}

private extension ActivityViewContext where Attributes == VehicleActivityAttributes {
    var activityCaption: String {
        if isStale { return "状态已过期" }
        if state.activityType == .charging { return "活动已结束" }
        if state.activityState == .failed { return "操作未完成" }
        if state.isRefreshing { return "读取中" }
        switch state.activityType {
        case .climate:
            if state.activityState == .starting { return "启动中" }
            guard state.status.hasClimateReading != false,
                  state.status.climateStatus.airControlOn else { return "空调待确认" }
            return "空调运行中"
        case .debug: return state.activityState == .starting ? "调试启动中" : "调试中"
        case .none: return state.activityState == .starting ? "更新中" : "已更新"
        case .charging: return "活动已结束"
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
                Text(context.state.vehicleName ?? context.attributes.vehicleName)
                    .font(.headline).lineLimit(1).minimumScaleFactor(0.8)
                Text(context.activityCaption).font(.subheadline.weight(.medium))
                if let preset = context.state.climatePresetName {
                    Text(preset).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                if let reported = context.state.status.syncDate {
                    Text("上报 " + ChinaDisplayTime.compact(reported)).font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("记录 " + ChinaDisplayTime.compact(context.state.status.lastUpdated))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if context.state.activityType == .climate || context.state.activityType == .debug {
                let vin = context.attributes.vin.isEmpty ? context.state.status.vin : context.attributes.vin
                Button(intent: StopLiveActivityIntent(vin: vin, vehicleID: context.attributes.vehicleId,
                                                      activityType: context.state.activityType)) {
                    Label(context.state.activityType == .debug ? "结束调试" : "停止空调", systemImage: "power")
                        .font(.caption.weight(.medium))
                        .lineLimit(1)
                        .frame(minHeight: 36)
                }
                .accessibilityHint(context.state.activityType == .debug ? "结束调试活动" : "向车辆发送停止请求")
                .disabled(context.state.isRefreshing)
            }
        }
    }
}
