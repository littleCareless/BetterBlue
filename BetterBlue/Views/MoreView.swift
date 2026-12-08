//
//  MoreView.swift
//  更多：功能聚合入口（中文）
//

import BetterBlueKit
import SwiftUI

struct MoreView: View {
    let vehicle: BBVehicle

    private struct Entry: Identifiable {
        let id: String
        let title: String
        let subtitle: String?
        let icon: String
        let tint: Color
        let destination: AnyView
    }

    private var vehicleEntries: [Entry] {
        [
            Entry(
                id: "status",
                title: "车况",
                subtitle: "锁、门窗、胎压与续航",
                icon: "gauge.with.dots.needle.67percent",
                tint: DSColor.accent,
                destination: AnyView(VehicleStatusDetailView(vehicle: vehicle))
            ),
            Entry(
                id: "autocare",
                title: "车辆诊断",
                subtitle: "17 项系统自检",
                icon: "stethoscope",
                tint: DSColor.success,
                destination: AnyView(AutoCareView(vehicle: vehicle))
            ),
            Entry(
                id: "safety",
                title: "驾驶洞察",
                subtitle: "安全驾驶评分",
                icon: "chart.bar.doc.horizontal",
                tint: DSColor.textSecondary,
                destination: AnyView(SafetyScoreView(vehicle: vehicle))
            ),
            Entry(
                id: "userset",
                title: "用户设定",
                subtitle: "车辆个性化设置",
                icon: "slider.horizontal.3",
                tint: DSColor.textSecondary,
                destination: AnyView(KiaCpwWebView(vehicle: vehicle))
            ),
            Entry(
                id: "reservation",
                title: "预约启动",
                subtitle: "定时启动与温度",
                icon: "clock.badge.checkmark",
                tint: DSColor.textSecondary,
                destination: AnyView(EngineReservationView(vehicle: vehicle))
            ),
            Entry(
                id: "info",
                title: "车辆信息",
                subtitle: "车型、VIN 与账号",
                icon: "car.fill",
                tint: DSColor.textSecondary,
                destination: AnyView(VehicleInfoView(bbVehicle: vehicle))
            ),
            Entry(
                id: "trips",
                title: "行程历史",
                subtitle: "每次出行的里程与能耗",
                icon: "road.lanes",
                tint: DSColor.textSecondary,
                destination: AnyView(ChinaTripView(vehicle: vehicle))
            ),
            Entry(
                id: "noti",
                title: "提醒设置",
                subtitle: "推送与状态提醒",
                icon: "bell.badge",
                tint: DSColor.textSecondary,
                destination: AnyView(NotificationSettingsView(vehicle: vehicle))
            ),
        ]
    }

    private var keyEntries: [Entry] {
        [
            Entry(
                id: "digitalkey",
                title: "数字蓝牙钥匙",
                subtitle: "手机解锁与启动",
                icon: "key.fill",
                tint: DSColor.accent,
                destination: AnyView(DigitalKeyView(vehicle: vehicle))
            ),
        ]
    }

    private var accountEntries: [Entry] {
        guard let account = vehicle.account else { return [] }
        return [
            Entry(
                id: "account",
                title: "账号信息",
                subtitle: account.username,
                icon: "person.circle",
                tint: DSColor.textSecondary,
                destination: AnyView(AccountInfoView(account: account))
            ),
            Entry(
                id: "settings",
                title: "设置",
                subtitle: "单位、通知与调试",
                icon: "gearshape",
                tint: DSColor.textSecondary,
                destination: AnyView(SettingsView())
            ),
        ]
    }

    var body: some View {
        DSPage {
            section("车辆", entries: vehicleEntries)
            section("数字钥匙", entries: keyEntries)
            if !accountEntries.isEmpty {
                section("账号", entries: accountEntries)
            }
        }
        .navigationTitle("更多")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func section(_ title: String, entries: [Entry]) -> some View {
        DSCardSection(title: title) {
            VStack(spacing: 0) {
                ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                    NavigationLink {
                        entry.destination
                    } label: {
                        DSRow(
                            icon: entry.icon,
                            iconTint: entry.tint,
                            title: entry.title,
                            subtitle: entry.subtitle,
                            showsSeparator: index < entries.count - 1
                        ) {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(DSColor.textTertiary)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}
