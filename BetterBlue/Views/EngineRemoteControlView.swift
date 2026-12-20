//
//  EngineRemoteControlView.swift
//  远程启动：启动 / 关闭引擎与空调
//
//  从主页宫格迁移过来。沿用 PersistentVehicleSheet 里已验证的三态反馈：
//  进行中 → 已确认 / 待确认 / 失败。
//

import BetterBlueKit
import SwiftData
import SwiftUI

struct EngineRemoteControlView: View {
    let vehicle: BBVehicle

    @Environment(\.modelContext) private var modelContext
    @State private var runningStart: Bool?
    @State private var confirmingStart = false
    @State private var pending = false
    private var busy: Bool { runningStart != nil }
    @State private var statusText: String?
    @State private var feedback: String?
    @State private var isError = false

    var body: some View {
        DSList {
            Section {
                DSInfoRow("引擎（上次上报）", value: vehicle.engineOn.map { $0 ? "运行中" : "已关闭" } ?? "未知",
                          symbol: "engine.combustion", active: vehicle.engineOn == true)
            } header: {
                Text("车辆")
            }

            Section {
                Button {
                    confirmingStart = true
                } label: {
                    HStack {
                        Spacer()
                        Image(systemName: "power")
                        Text(runningStart == true ? "正在启动…" : "启动引擎")
                            .fontWeight(.semibold)
                        Spacer()
                    }
                }
                .disabled(busy)

                Button {
                    Task { await run(start: false) }
                } label: {
                    HStack {
                        Spacer()
                        Image(systemName: "poweroff")
                        Text(runningStart == false ? "正在关闭…" : "关闭引擎")
                        Spacer()
                    }
                }
                .disabled(busy)
            } header: {
                Text("控制")
            } footer: {
                if let statusText {
                    Text(statusText).foregroundStyle(.secondary)
                }
            }

            if let feedback {
                Section {
                    HStack(spacing: 6) {
                        Image(systemName: isError ? "exclamationmark.triangle.fill" : pending ? "clock.fill" : "checkmark.circle.fill")
                            .foregroundStyle(isError ? DSColor.danger : pending ? DSColor.warning : DSColor.success)
                        Text(feedback)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                }
            }

            Section {
                Text("启动后车辆会按空调设定维持一段时间，超时自动熄火。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("远程启动")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("确认启动引擎？", isPresented: $confirmingStart, titleVisibility: .visible) {
            Button("启动引擎") { Task { await run(start: true) } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("请确认车辆停在通风的室外，启动时将使用空调预设。")
        }
    }

    private func run(start: Bool) async {
        guard !busy else { return }
        pending = false
        guard let account = vehicle.account else {
            feedback = "账号未就绪"
            isError = true
            return
        }
        runningStart = start
        feedback = nil
        isError = false
        statusText = start ? "正在启动车辆…" : "正在关闭车辆…"
        defer {
            runningStart = nil
            statusText = nil
        }

        do {
            if start {
                try await account.startClimate(vehicle, options: nil, modelContext: modelContext)
            } else {
                try await account.stopClimate(vehicle, modelContext: modelContext)
            }
            if vehicle.isChinaKia { return }
            try await vehicle.waitForStatusChange(
                modelContext: modelContext,
                condition: { $0.engineOn == start },
                statusMessageUpdater: { msg in
                    Task { @MainActor in statusText = msg }
                }
            )
            feedback = start ? "车辆已启动，状态已确认" : "车辆已关闭，状态已确认"
            isError = false
        } catch is CancellationError {
            return
        } catch let error as APIError where error.errorType == .statusVerificationTimeout {
            // 命令已被接受，车机尚未回报 —— 不是失败
            feedback = start
                ? "启动命令已发送，车辆暂未确认，请稍后手动刷新车况"
                : "关闭命令已发送，车辆暂未确认，请稍后手动刷新车况"
            pending = true
        } catch {
            feedback = "\(start ? "启动" : "关闭")失败：\(error.localizedDescription)"
            isError = true
        }
    }
}
