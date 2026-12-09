//
//  EngineReservationView.swift
//  便利服务 · 预约启动（中文）
//

import BetterBlueKit
import SwiftUI

struct EngineReservationView: View {
    let vehicle: BBVehicle
    @State private var date = Date().addingTimeInterval(3600)
    @State private var temperature: Double = 22
    @State private var duration = 10
    @State private var defrost = false
    @State private var existing: String?
    @State private var busy = false
    @State private var message: String?
    @State private var messageIsError = false

    var body: some View {
        Form {
            Section {
                if let existing {
                    LabeledContent("当前预约", value: existing)
                } else {
                    Text("暂无预约").foregroundStyle(.secondary)
                }
            } header: {
                Text("预约状态")
            }

            Section("预约时间") {
                DatePicker("启动时间", selection: $date, displayedComponents: [.date, .hourAndMinute])
            }

            Section("空调") {
                HStack {
                    Text("温度")
                    Slider(value: $temperature, in: 16...30, step: 0.5)
                    Text(String(format: "%.1f°C", temperature)).monospacedDigit()
                }
                Stepper("维持时间：\(duration) 分钟", value: $duration, in: 5...30, step: 5)
                Toggle("除霜", isOn: $defrost)
            }

            Section {
                Button {
                    Task { await save() }
                } label: {
                    HStack { Spacer(); Text(busy ? "保存中…" : "设置预约"); Spacer() }
                }
                .disabled(busy)

                if existing != nil {
                    Button(role: .destructive) {
                        Task { await cancel() }
                    } label: {
                        HStack { Spacer(); Text("取消预约"); Spacer() }
                    }
                    .disabled(busy)
                }

                if let message {
                    HStack(spacing: 6) {
                        Image(systemName: messageIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            .foregroundStyle(messageIsError ? .orange : .green)
                        Text(message).font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                }
            }
        }
        .navigationTitle("预约启动")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func load() async {
        guard let account = vehicle.account else { return }
        if let r = await account.fetchChinaEngineReservation(vin: vehicle.vin) {
            existing = describe(r)
        } else {
            existing = nil
        }
    }

    private func describe(_ r: [String: Any]) -> String {
        if let t = r["prctIgniTime"] as? [String: Any],
           let d = t["startDate"] as? String, let tm = t["reserveTime"] as? String {
            return "\(d) \(tm)"
        }
        return "已设置"
    }

    private func save() async {
        guard let account = vehicle.account else { return }
        busy = true; message = nil; messageIsError = false
        do {
            try await account.setChinaEngineReservation(vin: vehicle.vin, date: date,
                temperature: temperature, durationMinutes: duration, defrost: defrost)
            message = "预约已设置"
            messageIsError = false
            await load()
        } catch {
            message = "设置失败：\(error.localizedDescription)"
            messageIsError = true
        }
        busy = false
    }

    private func cancel() async {
        guard let account = vehicle.account else { return }
        busy = true; message = nil; messageIsError = false
        do {
            try await account.cancelChinaEngineReservation(vin: vehicle.vin)
            message = "预约已取消"
            messageIsError = false
            existing = nil
        } catch {
            message = "取消失败：\(error.localizedDescription)"
            messageIsError = true
        }
        busy = false
    }
}
