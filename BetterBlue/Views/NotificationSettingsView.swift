//
//  NotificationSettingsView.swift
//  提醒设置（云端同步 /api/v1/spa/devices/{deviceId}/setting/noti）
//

import BetterBlueKit
import SwiftUI

struct NotificationSettingsView: View {
    let vehicle: BBVehicle

    @State private var values: [String: Bool] = [:]
    @State private var loading = true
    @State private var busy = false
    @State private var message: String?

    private let items: [(key: String, title: String, section: String)] = [
        ("evchargeStartNotiYn", "开始充电", "充电"),
        ("evchargeEndNotiYn", "充电结束", "充电"),
        ("evhvacStartNotiYn", "空调启动", "空调"),
        ("evhvacEndNotiYn", "空调结束", "空调"),
        ("burglarNotiYn", "防盗报警", "安全"),
        ("idleNotiYn", "怠速提醒", "安全"),
        ("valetNotiYn", "代客模式提醒", "安全"),
        ("passengerNotiYn", "乘客提醒", "安全"),
        ("batteryNotiYn", "蓄电池提醒", "其他"),
        ("rcNotiYn", "远程控制结果", "其他"),
        ("vsNotiYn", "车辆状态", "其他"),
        ("fdgNotiYn", "目的地发送", "其他"),
        ("otaNotiYn", "OTA 升级", "其他"),
        ("shockNotiYn", "震动提醒", "安全"),
        ("rdspNotiYn", "远程诊断", "其他"),
    ]

    private var sections: [String] {
        var out: [String] = []
        for i in items where !out.contains(i.section) { out.append(i.section) }
        return out
    }

    var body: some View {
        List {
            ForEach(sections, id: \.self) { sec in
                Section(sec) {
                    ForEach(items.filter { $0.section == sec }, id: \.key) { item in
                        Toggle(item.title, isOn: Binding(
                            get: { values[item.key] ?? false },
                            set: { values[item.key] = $0; Task { await save() } }
                        ))
                        .disabled(loading || busy)
                    }
                }
            }
            if let message {
                Section { Text(message).font(.caption).foregroundStyle(.secondary) }
            }
        }
        .navigationTitle("提醒设置")
        .navigationBarTitleDisplayMode(.inline)
        .overlay { if loading { ProgressView() } }
        .task { await load() }
    }

    private func load() async {
        guard let account = vehicle.account else { loading = false; return }
        if let r = await account.fetchChinaPushSettings() {
            var v: [String: Bool] = [:]
            for item in items {
                if let b = r[item.key] as? Bool { v[item.key] = b }
                else if let n = r[item.key] as? NSNumber { v[item.key] = n.boolValue }
            }
            values = v
        }
        loading = false
    }

    private func save() async {
        guard let account = vehicle.account else { return }
        busy = true
        var body: [String: Any] = [:]
        for item in items { body[item.key] = values[item.key] ?? false }
        do {
            try await account.saveChinaPushSettings(body)
            message = "已保存"
        } catch {
            message = "保存失败：\(error.localizedDescription)"
        }
        busy = false
    }
}
