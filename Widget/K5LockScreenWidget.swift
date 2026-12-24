import AppIntents
import BetterBlueKit
import SwiftUI
import WidgetKit

struct LockScreenConfiguration: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "锁屏常用功能"
    static let description = IntentDescription("选择车辆和常用功能")
    @Parameter(title: "车辆") var vehicle: VehicleEntity?
    @Parameter(title: "智能场景（仅启动智能场景时使用）") var scene: ClimatePresetEntity?
    @Parameter(title: "常用功能", default: .lock) var action: K5RemoteAction
}

private struct RemoteEntry: TimelineEntry {
    var date = Date()
    let car: VehicleEntity?
    let action: K5RemoteAction
    let scene: ClimatePresetEntity?

    var presence: VehiclePresence {
        VehiclePresenceResolver.presence(
            lastReportedAt: car?.lastUpdated, engineOn: car?.engineOn, now: date
        )
    }
}

private struct RemoteProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> RemoteEntry {
        RemoteEntry(car: nil, action: .lock, scene: nil)
    }

    func snapshot(for configuration: LockScreenConfiguration, in context: Context) async -> RemoteEntry {
        let cars = (try? await VehicleQuery().suggestedEntities()) ?? []
        let car = cars.first { $0.id == configuration.vehicle?.id && $0.fuelType == .gas }
        return RemoteEntry(car: car, action: configuration.action, scene: configuration.action == .climate ? configuration.scene : nil)
    }

    func timeline(for configuration: LockScreenConfiguration, in context: Context) async -> Timeline<RemoteEntry> {
        let entry = await snapshot(for: configuration, in: context)
        var entries = [entry]
        let flip = VehiclePresenceResolver.nextTransitionDate(
            lastReportedAt: entry.car?.lastUpdated, engineOn: entry.car?.engineOn, now: entry.date
        )
        if let flip {
            entries.append(RemoteEntry(date: flip, car: entry.car, action: entry.action, scene: entry.scene))
        }
        return Timeline(entries: entries, policy: .after(flip ?? entry.date.addingTimeInterval(6 * 60 * 60)))
    }
}

struct K5LockScreenWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "K5LockScreenRemote", intent: LockScreenConfiguration.self,
                               provider: RemoteProvider()) { entry in
            Group {
                if let car = entry.car {
                    Button(intent: K5WidgetRemoteIntent(vehicle: car, action: entry.action, scene: entry.scene)) {
                        Label(entry.scene?.presetName ?? entry.action.label, systemImage: entry.scene?.presetIcon ?? entry.action.symbol)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .buttonStyle(.plain)
                    .overlay(alignment: .topTrailing) {
                        if entry.presence == .stale || entry.presence == .offline {
                            Image(systemName: "clock.fill")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                        }
                    }
                    .accessibilityLabel("\(car.displayName)，\(entry.scene?.presetName ?? entry.action.label)\(entry.presence == .live || entry.presence == .unknown ? "" : "，数据已过期")")
                } else {
                    Label("请选择车辆", systemImage: "car")
                }
            }
            .modifier(RemoteLabelStyle())
            .containerBackground(.clear, for: .widget)
        }
        .configurationDisplayName("锁屏遥控")
        .description("选择常用功能，验证身份后直接发送遥控请求。")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular])
    }
}

private struct RemoteLabelStyle: ViewModifier {
    @Environment(\.widgetFamily) var family
    func body(content: Content) -> some View {
        if family == .accessoryCircular {
            content.labelStyle(.iconOnly).font(.title2)
        } else {
            content.labelStyle(.titleAndIcon).font(.headline)
        }
    }
}

private extension K5RemoteAction {
    var symbol: String {
        switch self {
        case .lock: "lock.fill"
        case .unlock: "lock.open.fill"
        case .engine: "engine.combustion.fill"
        case .climate: "fan"
        case .stop: "power"
        case .horn: "light.beacon.max.fill"
        case .light: "lightbulb.fill"
        case .lowBeam: "headlight.low.beam"
        case .cool: "snowflake"
        case .heat: "sun.max.fill"
        case .windowOpen: "car.window.right"
        case .windowClose: "car.window.right"
        case .trunk: "car.side.rear.open"
        }
    }
}
