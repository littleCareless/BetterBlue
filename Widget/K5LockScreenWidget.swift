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
        guard let car = configuration.vehicle?.current(in: cars), car.fuelType == .gas, car.isSimulated != true else {
            return RemoteEntry(car: nil, action: configuration.action, scene: nil)
        }
        let scene = configuration.action == .climate ? configuration.scene : nil
        return RemoteEntry(car: car, action: configuration.action, scene: scene.flatMap {
            car.accepts($0, in: cars) ? $0 : nil
        })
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
                if let car = entry.car, entry.action != .climate || entry.scene != nil {
                    RemoteButton(entry: entry, car: car)
                } else {
                    Label(entry.car == nil ? "请选择车辆" : "请重选场景", systemImage: "car")
                        .font(.caption)
                        .minimumScaleFactor(0.75)
                }
            }
            .containerBackground(.clear, for: .widget)
        }
        .configurationDisplayName("锁屏遥控")
        .description("选择常用功能，验证身份后直接发送遥控请求。")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular])
    }
}

private struct RemoteButton: View {
    let entry: RemoteEntry
    let car: VehicleEntity
    @Environment(\.widgetFamily) private var family

    private var title: String {
        entry.scene.map { "启动" + $0.presetName } ?? entry.action.label
    }

    var body: some View {
        let warning = entry.presence.widgetWarning
        Button(intent: K5WidgetRemoteIntent(vehicle: car, action: entry.action, scene: entry.scene)) {
            if family == .accessoryCircular {
                VStack(spacing: 2) {
                    Image(systemName: entry.scene?.presetIcon ?? entry.action.symbol)
                        .font(.body)
                    Text(entry.action.shortTitle)
                        .font(.system(size: 11, weight: .semibold))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .topTrailing) {
                    if warning != nil { Image(systemName: "clock.fill").font(.caption2) }
                }
            } else {
                HStack(spacing: 8) {
                    Image(systemName: entry.scene?.presetIcon ?? entry.action.symbol).font(.title3)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title).font(.headline)
                        Text(car.displayName).font(.caption)
                        if let warning { Text(warning).font(.caption2) }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
        }
        .buttonStyle(.plain)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .accessibilityLabel([car.displayName, title, warning].compactMap { $0 }.joined(separator: "，"))
        .accessibilityHint([K5RemoteAction.engine, .climate, .heat, .cool].contains(entry.action)
            ? "验证身份并确认后远程启动发动机" : "验证身份后直接发送遥控请求")
    }
}

private extension K5RemoteAction {
    var shortTitle: String {
        switch self {
        case .lock: "上锁"
        case .unlock: "解锁"
        case .engine: "启动"
        case .climate: "启动"
        case .stop: "熄火"
        case .horn: "鸣笛"
        case .light: "闪灯"
        case .lowBeam: "鸣笛"
        case .cool: "降温"
        case .heat: "升温"
        case .windowOpen: "开窗"
        case .windowClose: "关窗"
        case .trunk: "解锁"
        }
    }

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
        case .windowOpen: "arrow.down.square"
        case .windowClose: "arrow.up.square"
        case .trunk: "car.side.rear.open"
        }
    }
}
