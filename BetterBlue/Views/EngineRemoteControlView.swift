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
    private var simulated: Bool { vehicle.account?.brandEnum == .fake }
    @State private var statusText: String?
    @State private var feedback: String?
    @State private var isError = false

    var body: some View {
        DSList {
            Section {
                Label(vehicle.displayName, systemImage: "car.side")
                    .dsText(DSTypography.headline)
                DSInfoRow("引擎", value: vehicle.engineOn.map { $0 ? "运行中" : "已关闭" } ?? "未知",
                          symbol: "engine.combustion", active: vehicle.engineOn == true)
                if let air = vehicle.reportedAirOn {
                    DSInfoRow("空调", value: air ? "已开启" : "已关闭", symbol: "fan", active: air)
                }
                if let target = vehicle.reportedSetPoint {
                    DSInfoRow("空调设定温度", value: target, symbol: "thermometer.medium")
                }
            } header: {
                Text(simulated ? "本地模拟" : "上次上报")
            }

            Section {
                DSPrimaryButton("启动引擎", systemImage: "power", isBusy: runningStart == true,
                                isEnabled: !busy) {
                    confirmingStart = true
                }
                .accessibilityHint("确认后使用空调预设远程启动")
                HStack {
                    Spacer()
                    DSSecondaryButton("关闭引擎", systemImage: "stop.fill", isBusy: runningStart == false,
                                      isEnabled: !busy) {
                        Task { await run(start: false) }
                    }
                    .accessibilityHint("立即提交停止远程启动指令")
                    Spacer()
                }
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
                Text(simulated ? "操作只更新模拟车辆的引擎和空调状态。启动后需手动停止。" : "启动后车辆会按空调设定维持一段时间，超时自动熄火。")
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
            Text(simulated ? "只模拟启动，不向实车发送指令。" : "将按空调预设启动 \(vehicle.displayName)。请确认车辆停在室外通风处，车内无人及宠物。")
        }
    }

    private func run(start: Bool) async {
        guard !busy else { return }
        pending = false
        guard let selected = BBVehicle.BindingIdentity(vehicle, in: modelContext),
              let account = vehicle.account else {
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
            guard selected.matches(vehicle, in: modelContext) else { return }
            if account.brandEnum == .fake {
                feedback = start ? "模拟引擎已启动" : "模拟引擎已关闭"
                return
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
