//
//  NotificationSettingsView.swift
//  提醒设置（云端同步 /api/v1/spa/devices/{deviceId}/setting/noti）
//

import BetterBlueKit
import SwiftUI

struct NotificationSettingsView: View {
    let vehicle: BBVehicle

    @State private var cachedAt: Date?
    @State private var values: [String: Bool] = [:]
    @State private var loading = true
    @State private var busy = false
    @State private var message: String?

    private let items: [(key: String, title: String, section: String)] = [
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
        DSList {
            if let cachedAt {
                Text("上次读取于" + ChinaDisplayTime.record(cachedAt) + "，下拉刷新后可修改。").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(sections, id: \.self) { sec in
                Section(sec) {
                    ForEach(items.filter { $0.section == sec }, id: \.key) { item in
                        Toggle(item.title, systemImage: "bell", isOn: Binding(
                            get: { values[item.key] ?? false },
                            set: { values[item.key] = $0; Task { await save() } }
                        ))
                        .disabled(cachedAt != nil || loading || busy || values[item.key] == nil)
                    }
                }
            }
            Section {
                Button("登记本机推送", systemImage: "bell") {
                    guard let token = LiveActivityManager.shared.deviceToken, let account = vehicle.account else {
                        message = "尚未取得 APNs 凭证，请检查签名的推送能力及网络连接。"
                        return
                    }
                    busy = true
                    Task {
                        defer { busy = false }
                        do {
                            try await account.registerChinaAPNs(token: token)
                            message = "服务器已登记，尚未验证推送送达"
                        } catch { message = "推送登记失败，请稍后重试。" }
                    }
                }.disabled(loading || busy)
            }
            if let message {
                Section { Text(message).font(.caption).foregroundStyle(.secondary) }
            }
            KiaPageReadings(vehicle, .notifications)
        }
        .navigationTitle("提醒设置")
        .navigationBarTitleDisplayMode(.inline)
        .overlay { if loading { ProgressView() } }
        .refreshable { await load() }
        .manualCloudRead("提醒设置", restore: {
            guard let saved = vehicle.offlinePages.load("alerts", as: [String: Bool].self) else { return false }
            values = saved.value
            cachedAt = saved.date
            loading = false
            return true
        }) { await load() }
    }

    private func load() async {
        loading = true
        guard let account = vehicle.account else { loading = false; message = "账号未就绪"; return }
        if let r = await account.fetchChinaPushSettings() {
            var v: [String: Bool] = [:]
            for item in items {
                if let b = r[item.key] as? Bool { v[item.key] = b }
                else if let n = r[item.key] as? NSNumber { v[item.key] = n.boolValue }
            }
            if !v.isEmpty {
                values = v
                cachedAt = nil
                vehicle.offlinePages.save(v, as: "alerts")
            }
            message = v.isEmpty ? "未获取到提醒设置，请下拉重试。" : nil
        } else {
            message = "读取失败，请下拉重试。"
        }
        loading = false
    }

    private func save() async {
        guard let account = vehicle.account else { return }
        busy = true
        let body: [String: Any] = values
        do {
            try await account.saveChinaPushSettings(body)
            vehicle.offlinePages.save(values, as: "alerts")
            message = "已保存"
        } catch {
            values = vehicle.offlinePages.load("alerts", as: [String: Bool].self)?.value ?? [:]
            message = "保存失败：\(error.localizedDescription)"
        }
        busy = false
    }
}
