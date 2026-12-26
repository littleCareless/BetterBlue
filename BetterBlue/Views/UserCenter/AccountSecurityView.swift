//
//  AccountSecurityView.swift
//  BetterBlue
//
//  账号安全、登录凭据及远程控制 PIN。

import BetterBlueKit
import LocalAuthentication
import SwiftData
import SwiftUI

struct AccountSecurityView: View {
    let account: BBAccount

    @AppStorage(RemoteControlAuth.key) private var biometricEnabled = true

    @State private var verifyingIdentity = false
    @State private var biometricError: String?

    private var biometricLabel: (title: String, icon: String) {
        let context = LAContext()
        var error: NSError?
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
        switch context.biometryType {
        case .faceID: return ("面容 ID 验证", "faceid")
        case .touchID: return ("触控 ID 验证", "touchid")
        case .opticID: return ("虹膜 ID 验证", "eye")
        default: return ("设备密码验证", "lock")
        }
    }

    var body: some View {
        DSList {
            Section("账号凭据") {
                DSNavigationLink("手机号修改", systemImage: "phone") {
                    UARSManagedPageView(
                        title: "手机号修改",
                        summary: "手机号修改由官方 UARS H5（UARS_CCSP_INIT_URL）承载。",
                        detail: "该页面路径在官方客户端中为加密常量，待抓包确认完整入口 URL 后可直接内嵌加载。"
                    )
                }

                DSNavigationLink("登录凭据与会话", systemImage: "key") {
                    LoginCredentialsView(account: account)
                }

                NavigationLink {
                    PinManagementView(account: account)
                } label: {
                    DSInfoRow("远程控制 PIN", value: account.pin.isEmpty ? "未设置" : "已保存", symbol: "lock")
                }
            }

            Section {
                Toggle(isOn: Binding(
                    get: { biometricEnabled },
                    set: { newValue in
                        Task { await changeBiometrics(to: newValue) }
                    }
                )) {
                    let label = biometricLabel
                    Label(label.title, systemImage: label.icon)
                }
                .disabled(verifyingIdentity)
            } header: {
                Text("安全验证")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("默认开启。本机每次远程控车、修改发动机预约或向车辆发送设定前，都需要验证身份；面容或触控 ID 不可用时可使用设备密码。查看和刷新车况不受影响。")
                    if let biometricError {
                        Text(biometricError)
                            .foregroundStyle(.red)
                    }
                }
            }

            KiaPageReadings(account: account.id, page: .security)
            Section("第三方账号") {
                DSNavigationLink("微信账号", systemImage: "message") {
                    WechatBindStatusView(account: account)
                }
            }

            Section {
                NavigationLink {
                    AccountDeleteView()
                } label: {
                    Label("注销账号", systemImage: "person.crop.circle.badge.minus")
                        .foregroundStyle(.red)
                }
            }
        }
        .navigationTitle("账号与安全")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func changeBiometrics(to enabled: Bool) async {
        guard !verifyingIdentity, enabled != biometricEnabled else { return }
        verifyingIdentity = true
        biometricError = nil
        defer { verifyingIdentity = false }
        do {
            try await RemoteControlAuth.authenticate(reason: enabled ? "确认身份以开启控车验证" : "确认身份以关闭控车验证")
            RemoteControlAuth.publishPreference(enabled)
            biometricEnabled = enabled
        } catch is CancellationError {
            // Keep the previous setting when the prompt is dismissed.
        } catch {
            biometricError = error.localizedDescription
        }
    }
}

// MARK: - Subviews

private struct UARSManagedPageView: View {
    let title: String
    let summary: String
    let detail: String

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: "globe")
        } description: {
            Text("\(summary)\n\n\(detail)")
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

extension View {
    func chinaPINPrompt(_ presented: Binding<Bool>, vehicle: BBVehicle) -> some View {
        modifier(ChinaPINPrompt(presented: presented, vehicle: vehicle))
    }
}

private struct ChinaPINPrompt: ViewModifier {
    @Binding var presented: Bool
    let vehicle: BBVehicle
    @State private var settings = false

    func body(content: Content) -> some View {
        content
            .alert("请设置远程控制 PIN", isPresented: $presented) {
                Button("去设置") { settings = true }
                Button("稍后再说", role: .cancel) {}
            } message: {
                Text("这台手机尚未保存 PIN。请填写你在 Kia Connect 中设置的远程控制 PIN，保存后再刷新实时车况或使用远程控制。")
            }
            .sheet(isPresented: $settings) {
                NavigationStack {
                    if let account = vehicle.account {
                        PinManagementView(account: account, onSaved: { settings = false })
                            .toolbar {
                                ToolbarItem(placement: .cancellationAction) {
                                    Button("取消") { settings = false }
                                }
                            }
                    }
                }
            }
    }
}

private struct PinManagementView: View {
    let account: BBAccount
    var onSaved: (() -> Void)? = nil
    @Environment(\.modelContext) private var modelContext
    @State private var input = ""
    @State private var message: String?
    @State private var checking = false
    @State private var saveFailed = false

    var body: some View {
        DSForm {
            Section {
                DSInfoRow("本机状态", value: account.pin.isEmpty ? "未设置" : "已保存", symbol: "lock")
                SecureField(account.pin.isEmpty ? "请输入 4 至 6 位数字" : "输入新的 PIN 以替换", text: $input)
                    .keyboardType(.numberPad)
                    .onChange(of: input) { _, value in if !value.isEmpty { message = nil } }
                Button("保存到本机", systemImage: "lock.shield") {
                    do {
                        try account.saveChinaPIN(input, context: modelContext)
                        input = ""
                        message = "已保存到本机，尚未向 Kia Connect 校验。"
                        onSaved?()
                    } catch { saveFailed = true }
                }
                .disabled(!BBAccount.validChinaPIN(input))
            } header: {
                Text("远程控制 PIN")
            } footer: {
                Text("填写你在 Kia Connect 设置的 PIN，用于实时车况和远程控制。保存只更新本机记录。忘记 PIN 请在原厂 App 重置。")
            }

            if !account.pin.isEmpty {
                Section {
                    Button(checking ? "正在校验…" : "校验已保存的 PIN", systemImage: "checkmark.shield") {
                        Task { await verify() }
                    }
                    .disabled(!input.isEmpty || !BBAccount.validChinaPIN(account.pin))
                } footer: {
                    Text(message ?? "仅在点击校验时向 Kia Connect 提交已保存的 PIN。")
                }
            }
        }
        .disabled(checking)
        .alert("PIN 保存失败，请重试", isPresented: $saveFailed) { Button("好", role: .cancel) {} }
        .navigationTitle("远程控制 PIN")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func verify() async {
        guard !checking, input.isEmpty, BBAccount.validChinaPIN(account.pin) else { return }
        checking = true
        defer { checking = false }
        do {
            try await account.verifySavedChinaPIN(modelContext: modelContext)
            message = "已通过服务端校验。"
        } catch {
            message = "未能确认 PIN，请检查登录状态和已保存的 PIN。"
        }
    }
}

private struct WechatBindStatusView: View {
    let account: BBAccount

    @Environment(\.modelContext) private var modelContext
    private struct BindingSummary: Codable { let bound: Bool; let name: String? }
    @State private var fetchedAt: Date?
    @State private var status: KiaWechatBindStatus?
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        DSList {
            Section {
                if isLoading {
                    HStack {
                        Text("正在查询微信绑定状态")
                        Spacer()
                        ProgressView()
                    }
                } else if let status {
                    DSInfoRow("绑定状态", value: status.isBound ? "已绑定" : "未绑定",
                              symbol: "link", active: status.isBound)
                    if let nickName = status.nickName {
                        DSInfoRow("微信昵称", value: nickName, symbol: "person")
                    }
                } else if let errorMessage {
                    Text(errorMessage)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("微信账号（只读）")
            } footer: {
                Text("接口：POST /join/common/getWechatBindStatus.do。按安全要求，本页仅作只读查询，不提供也不执行微信解绑操作。")
            }

            Section {
                if let fetchedAt { DSInfoRow("上次获取", value: ChinaDisplayTime.record(fetchedAt)) }
                if status != nil, let errorMessage { Text(errorMessage).foregroundStyle(.secondary) }
                Button("刷新状态", systemImage: "arrow.clockwise") {
                    Task { await loadStatus() }
                }
                .disabled(isLoading)
            }
        }
        .navigationTitle("微信账号")
        .task(id: account.id) {
            guard let value = KiaPageCache(account: account.id).load("wechat", as: BindingSummary.self) else { return }
            status = KiaWechatBindStatus(isBound: value.value.bound, nickName: value.value.name)
            fetchedAt = value.date
        }
        .navigationBarTitleDisplayMode(.inline)

    }

    private func loadStatus() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let result = try await account.fetchChinaWechatBindStatus(modelContext: modelContext)
            status = result
            fetchedAt = .now
            KiaPageCache(account: account.id).save(BindingSummary(bound: result.isBound, name: result.nickName), as: "wechat")
        } catch {
            errorMessage = "暂未能读取微信绑定状态：\(error.localizedDescription)"
        }
    }
}

private struct AccountDeleteView: View {
    var body: some View {
        DSList {
            Section {
                Label("注销账号为不可逆操作", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                Text("注销后将清除车联网账户、车辆绑定关系及相关历史服务数据。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Section {
                Text("官方注销入口（UserAccountDeleteActivity）接口位于 H5/Native 层，尚未完成抓包确证。为防止误操作，当前客户端仅提供说明，如需注销请前往官方 Kia Connect 客户端或联系客服。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } header: {
                Text("当前状态")
            }
        }
        .navigationTitle("注销账号")
        .navigationBarTitleDisplayMode(.inline)
    }
}
