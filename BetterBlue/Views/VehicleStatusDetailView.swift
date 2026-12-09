//
//  VehicleStatusDetailView.swift
//  车况详情（中文）
//

import BetterBlueKit
import SwiftUI

struct VehicleStatusDetailView: View {
    let vehicle: BBVehicle

    private var tempText: String {
        guard let c = vehicle.climateStatus else { return "—" }
        guard c.airControlOn else { return "关闭" }
        return String(format: "%.1f°C", c.temperature.value)
    }

    private func doorText(_ open: Bool?) -> String { (open ?? false) ? "开启" : "关闭" }

    private var lockText: String {
        switch vehicle.lockStatus {
        case .locked: return "已上锁"
        case .unlocked: return "未上锁"
        default: return "未知"
        }
    }

    var body: some View {
        DSPage {
            card("车内", icon: "thermometer.medium", tint: DSColor.accent) {
                row("内部温度", tempText)
                row("空调", (vehicle.climateStatus?.airControlOn ?? false) ? "运行中" : "关闭")
                row("除霜", (vehicle.climateStatus?.defrostOn ?? false) ? "开启" : "关闭")
                row("方向盘加热", (vehicle.climateStatus?.steeringWheelHeatingOn ?? false) ? "开启" : "关闭", last: true)
            }

            card("车门", icon: "door.left.hand.closed", tint: DSColor.textSecondary) {
                row("车门锁", lockText)
                row("左前门", doorText(vehicle.doorOpen?.frontLeft))
                row("右前门", doorText(vehicle.doorOpen?.frontRight))
                row("左后门", doorText(vehicle.doorOpen?.backLeft))
                row("右后门", doorText(vehicle.doorOpen?.backRight))
                row("后备箱", doorText(vehicle.trunkOpen))
                row("引擎盖", doorText(vehicle.hoodOpen), last: true)
            }

            card("行驶与燃料", icon: "road.lanes", tint: DSColor.textSecondary) {
                if let gas = vehicle.gasRange {
                    row("可行驶距离", "\(Int(gas.range.length)) km")
                    row("燃料", "\(Int(gas.percentage))%")
                } else if let ev = vehicle.evStatus {
                    row("可行驶距离", "\(Int(ev.evRange.range.length)) km")
                    row("电量", "\(Int(ev.evRange.percentage))%")
                } else {
                    row("可行驶距离", "—")
                    row("燃料", "—")
                }
                row("总行驶距离", "\(Int(vehicle.odometer.length)) km", last: true)
            }

            card("其他", icon: "ellipsis.circle", tint: DSColor.textSecondary) {
                if let b = vehicle.battery12V {
                    row("12V 电瓶", "\(b)%")
                }
                if let tp = vehicle.tirePressureWarning {
                    row("胎压监测", tp.hasWarning ? tp.warningDescription : "正常")
                }
                if let loc = vehicle.location, loc.latitude != 0 || loc.longitude != 0 {
                    row("位置", String(format: "%.5f, %.5f", loc.latitude, loc.longitude))
                }
                if let t = vehicle.lastUpdated {
                    row("最后更新", formatLastUpdated(t), last: true)
                }
            }
        }
        .navigationTitle("车况")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: - Cards

    private func card(
        _ title: String,
        icon: String,
        tint: Color,
        @ViewBuilder content: () -> some View
    ) -> some View {
        DSCardSection(title: title) {
            VStack(spacing: 0) {
                content()
            }
        }
        .overlay(alignment: .topTrailing) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(tint.opacity(0.7))
                .padding(.top, DSSpacing.md)
                .padding(.trailing, DSSpacing.md)
        }
    }

    private func row(_ title: String, _ value: String, last: Bool = false) -> some View {
        DSRow(title: title, showsSeparator: !last) {
            Text(value)
                .dsText(DSTypography.numeric, color: DSColor.textSecondary)
        }
    }
}
