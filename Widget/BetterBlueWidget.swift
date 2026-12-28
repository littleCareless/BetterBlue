//
//  BetterBlueWidget.swift
//  BetterBlueWidget
//
//  Created by Mark Schmidt on 8/29/25.
//

import AppIntents
import BetterBlueKit
import SwiftData
import SwiftUI
import WidgetKit

struct BetterBlueWidget: Widget {
    let kind: String = "BetterBlueWidget"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: kind,
            intent: VehicleWidgetIntent.self,
            provider: VehicleTimelineProvider(),
        ) { entry in
            // Background is set inside VehicleWidgetEntryView (honoring
            // the configured override + the adaptive Default). Declaring
            // a second containerBackground here would conflict with it.
            VehicleWidgetEntryView(entry: entry)
        }
        .contentMarginsDisabled() // Here
        .configurationDisplayName("我的凯酷")
        .description("查看油量和车况，各尺寸均可同步首页快捷操作。")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct BetterBlueLockScreenWidget: Widget {
    let kind: String = "BetterBlueLockScreenWidget"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: kind,
            intent: VehicleWidgetIntent.self,
            provider: VehicleTimelineProvider(),
        ) { entry in
            LockScreenVehicleWidgetView(entry: entry)
        }
        .configurationDisplayName("剩余油量")
        .description("用圆环显示剩余油量，矩形组件还会显示车辆名称和续航。")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular])
    }
}

/// Circular ring with the remaining RANGE in the center instead of the
/// percentage. Its own widget kind (rather than an option on
/// BetterBlueLockScreenWidget) so both variants appear in the gallery
/// and existing placements upgrade in place without reconfiguration.
struct BetterBlueLockScreenRangeWidget: Widget {
    let kind: String = "BetterBlueLockScreenRangeWidget"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: kind,
            intent: VehicleWidgetIntent.self,
            provider: VehicleTimelineProvider(),
        ) { entry in
            LockScreenVehicleWidgetView(entry: entry, circularCenter: .range)
        }
        .configurationDisplayName("剩余续航")
        .description("查看油量与剩余续航。")
        .supportedFamilies([.accessoryCircular])
    }
}

// MARK: - Control Center Widgets

@available(iOS 18, *)
struct VehicleLockControlWidget: ControlWidget {
    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(
            kind: "com.betterblue.lock",
            intent: LockVehicleControlIntent.self
        ) { intent in
            ControlWidgetButton(action: intent) {
                if let vehicle = intent.vehicle {
                    Label("上锁 \(vehicle.displayName)", systemImage: "lock.fill")
                } else {
                    Label("选择车辆", systemImage: "lock.fill")
                }
            }
        }
        .promptsForUserConfiguration()
        .displayName("车门上锁")
        .description("从控制中心给车门上锁")
    }
}

@available(iOS 18, *)
struct VehicleUnlockControlWidget: ControlWidget {
    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(
            kind: "com.betterblue.unlock",
            intent: UnlockVehicleControlIntent.self
        ) { intent in
            ControlWidgetButton(action: intent) {
                if let vehicle = intent.vehicle {
                    Label("解锁 \(vehicle.displayName)", systemImage: "lock.open.fill")
                } else {
                    Label("选择车辆", systemImage: "lock.open.fill")
                }
            }
        }
        .promptsForUserConfiguration()
        .displayName("车门解锁")
        .description("从控制中心解锁车门")
    }
}

@available(iOS 18, *)
struct ClimateStartControlWidget: ControlWidget {
    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(
            kind: "com.betterblue.climate.start",
            intent: StartClimateControlIntent.self
        ) { intent in
            ControlWidgetButton(action: intent) {
                if let preset = intent.preset {
                    Label("远程启动 \(preset.vehicleName) · \(preset.presetName)", systemImage: "engine.combustion")
                } else {
                    Label("选择智能场景", systemImage: "engine.combustion")
                }
            }
        }
        .promptsForUserConfiguration()
        .displayName("远程启动")
        .description("按所选智能场景远程启动发动机。")
    }
}

@available(iOS 18, *)
struct ClimateStopControlWidget: ControlWidget {
    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(
            kind: "com.betterblue.climate.stop",
            intent: StopClimateControlIntent.self
        ) { intent in
            ControlWidgetButton(action: intent) {
                if let vehicle = intent.vehicle {
                    Label("停止远程启动 \(vehicle.displayName)", systemImage: "poweroff")
                } else {
                    Label("选择车辆", systemImage: "poweroff")
                }
            }
        }
        .promptsForUserConfiguration()
        .displayName("停止远程启动")
        .description("向车辆发送停止远程启动的请求。")
    }
}

@available(iOS 18, *)
struct SurroundViewControlWidget: ControlWidget {
    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(
            kind: "com.betterblue.surroundview.request",
            intent: RequestSurroundViewControlIntent.self
        ) { intent in
            ControlWidgetButton(action: intent) {
                if let vehicle = intent.vehicle {
                    Label("拍摄环视 \(vehicle.displayName)", systemImage: "camera.viewfinder")
                } else {
                    Label("选择车辆", systemImage: "camera.viewfinder")
                }
            }
        }
        .promptsForUserConfiguration()
        .displayName("拍摄环视照片")
        .description("请求车辆重新拍摄环视照片。")
    }
}
