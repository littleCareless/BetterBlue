//
//  VehicleControlPanel.swift
//  BetterBlue
//
//  车辆控制面板：把当前 API 实际支持的全部远程操作集中为一张面板。
//
//  仅收录**已实现且已对接**的能力（不展示未验证的预留项）：
//    启动引擎 / 关闭引擎 / 车门上锁 / 车门解锁 /
//    闪灯鸣笛 / 闪灯 / 车窗打开 / 车窗关闭 / 解锁后备箱
//
//  每个按钮都遵循四态反馈：空闲 → 请求中 → 成功 / 失败 / 待确认。
//  未收到服务端确认前，绝不显示"已成功"。
//

import BetterBlueKit
import SwiftData
import SwiftUI

struct VehicleControlPanel: View {
    let vehicle: BBVehicle

    @Environment(\.modelContext) private var modelContext

    /// 正在执行中的命令 id（同一时刻只允许一条，避免车辆端冲突）
    @State private var running: String?
    /// 每个命令的结果文案
    @State private var results: [String: CommandResult] = [:]

    enum CommandResult {
        case success(String)
        case pending(String)
        case failure(String)

        var text: String {
            switch self {
            case .success(let t), .pending(let t), .failure(let t): return t
            }
        }
        var isError: Bool {
            if case .failure = self { return true }
            return false
        }
        var isPending: Bool {
            if case .pending = self { return true }
            return false
        }
    }

    private struct Cmd: Identifiable {
        let id: String
        let title: String
        let icon: String
        let tint: Color
    }

    private let commands: [Cmd] = [
        .init(id: "engineStart", title: "启动引擎", icon: "power", tint: DSColor.accent),
        .init(id: "engineStop", title: "关闭引擎", icon: "poweroff", tint: DSColor.textPrimary),
        .init(id: "lock", title: "车门上锁", icon: "lock.fill", tint: DSColor.textPrimary),
        .init(id: "unlock", title: "车门解锁", icon: "lock.open.fill", tint: DSColor.accent),
        .init(id: "hornLight", title: "闪灯鸣笛", icon: "light.beacon.max.fill", tint: DSColor.warning),
        .init(id: "flash", title: "闪灯", icon: "headlight.high.beam.fill", tint: DSColor.textPrimary),
        .init(id: "winOpen", title: "车窗打开", icon: "arrow.down.square", tint: DSColor.textPrimary),
        .init(id: "winClose", title: "车窗关闭", icon: "arrow.up.square", tint: DSColor.textPrimary),
        .init(id: "trunk", title: "解锁后备箱", icon: "car.side.rear.open", tint: DSColor.textPrimary),
    ]

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: DSSpacing.sm), count: 3)
    }

    var body: some View {
        DSCard(variant: .standard, padding: DSSpacing.md) {
            VStack(alignment: .leading, spacing: DSSpacing.sm) {
                HStack {
                    Text("车辆控制")
                        .dsText(DSTypography.title)
                    Spacer()
                    if running != nil {
                        ProgressView().controlSize(.small)
                    }
                }

                LazyVGrid(columns: columns, spacing: DSSpacing.sm) {
                    ForEach(commands) { cmd in
                        controlButton(cmd)
                    }
                }
                .dsGlassGroup()

                // 最近一次操作的结果
                if let last = results.values.first(where: { _ in true }) {
                    resultBanner(last)
                }
            }
        }
    }

    private func controlButton(_ cmd: Cmd) -> some View {
        let isRunning = running == cmd.id
        let disabled = running != nil
        return Button {
            Task { await run(cmd) }
        } label: {
            VStack(spacing: 7) {
                ZStack {
                    if isRunning {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: cmd.icon)
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(cmd.tint)
                    }
                }
                .frame(width: 44, height: 44)
                .dsGlass(interactive: true, in: .circle)

                Text(cmd.title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(DSColor.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
        }
        .buttonStyle(DSPressStyle())
        .disabled(disabled)
        .opacity(disabled && !isRunning ? 0.45 : 1)
        .accessibilityLabel(cmd.title)
    }

    private func resultBanner(_ r: CommandResult) -> some View {
        HStack(spacing: 6) {
            Image(systemName: r.isError
                ? "exclamationmark.triangle.fill"
                : (r.isPending ? "clock.badge.checkmark" : "checkmark.circle.fill"))
                .font(.system(size: 12))
                .foregroundStyle(r.isError ? DSColor.warning
                                 : (r.isPending ? DSColor.warning : DSColor.success))
            Text(r.text)
                .font(.system(size: 11))
                .foregroundStyle(DSColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .transition(.opacity)
    }

    // MARK: - 执行

    private func run(_ cmd: Cmd) async {
        guard let account = vehicle.account else {
            results[cmd.id] = .failure("账号未就绪")
            return
        }
        running = cmd.id
        defer { running = nil }

        do {
            try await dispatch(cmd.id, account: account)
            if vehicle.isChinaKia {
                results[cmd.id] = .pending(account.chinaTransmissionMessage)
                return
            }

            // 服务端已接受命令；部分命令要等车辆回报状态才算确认。
            switch cmd.id {
            case "engineStart":
                try await confirm { $0.engineOn == true }
                results[cmd.id] = .success("引擎已启动，状态已确认")
            case "engineStop":
                try await confirm { $0.engineOn == false }
                results[cmd.id] = .success("引擎已关闭，状态已确认")
            case "lock":
                try await confirm { $0.lockStatus == .locked }
                results[cmd.id] = .success("车门已上锁")
            case "unlock":
                try await confirm { $0.lockStatus == .unlocked }
                results[cmd.id] = .success("车门已解锁")
            default:
                // 鸣笛/闪灯/车窗/后备箱没有可在状态里读回的确认位，
                // 只能确认"命令已下发"，不得声称已生效。
                results[cmd.id] = .pending("命令已下发，等待车辆执行")
            }
        } catch let e as APIError where e.errorType == .statusVerificationTimeout {
            results[cmd.id] = .pending("命令已发送，车辆暂未确认，请稍后手动刷新车况")
        } catch {
            results[cmd.id] = .failure("\(cmd.title)失败：\(error.localizedDescription)")
        }
    }

    private func dispatch(_ id: String, account: BBAccount) async throws {
        switch id {
        case "engineStart": try await account.startClimate(vehicle, options: nil, modelContext: modelContext)
        case "engineStop":  try await account.stopClimate(vehicle, modelContext: modelContext)
        case "lock":        try await account.lockVehicle(vehicle, modelContext: modelContext)
        case "unlock":      try await account.unlockVehicle(vehicle, modelContext: modelContext)
        case "hornLight":   try await account.hornAndFlash(vehicle, modelContext: modelContext)
        case "flash":       try await account.flashLights(vehicle, modelContext: modelContext)
        case "winOpen":     try await account.openWindows(vehicle, modelContext: modelContext)
        case "winClose":    try await account.closeWindows(vehicle, modelContext: modelContext)
        case "trunk":       try await account.unlockTrunk(vehicle, modelContext: modelContext)
        default: break
        }
    }

    /// 轮询车辆真实状态直到条件成立或超时；超时抛 `.statusVerificationTimeout`
    private func confirm(_ condition: @escaping @Sendable (VehicleStatus) -> Bool) async throws {
        try await vehicle.waitForStatusChange(
            modelContext: modelContext,
            condition: condition,
            maxAttempts: 3,
            initialDelaySeconds: 8,
            retryDelaySeconds: 10
        )
    }
}
