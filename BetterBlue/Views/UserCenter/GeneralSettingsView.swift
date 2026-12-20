//
//  GeneralSettingsView.swift
//  BetterBlue
//
//  通用设置页（完整对应 activity_settings.xml）：
//  - 账号与安全
//  - 初始画面动画（Kia Lottie 开关 + 预览）
//  - 主题颜色跟随系统（共用 profileAppearance，同步 Unity 与 BetterBlueApp）
//  - Siri 快捷指令
//  - 个人信息授权设置 / 用户协议 / 隐私协议 / 隐私政策摘要 / 个人信息收集清单 / 第三方信息共享清单
//  - 应用权限管理 / 开源许可证
//  - 当前版本 / ICP 备案号
//  - 退出登录（POST /api/v1/spa/devices/logout + 完整本地清理）
//

import BetterBlueKit
import CoreLocation
import LocalAuthentication
import Photos
import SwiftData
import SwiftUI
import UIKit
import UserNotifications

struct GeneralSettingsView: View {
    let account: BBAccount

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @AppStorage("vehicleChinaClockLighting") private var chinaClockLighting = false
    @AppStorage(VehicleRenderBridge.Place.preferenceKey) private var place = VehicleRenderBridge.Place.studio
    @AppStorage("profileAppearance") private var appearance = "system"
    @AppStorage(KiaSplashDefaults.enabledKey) private var splashEnabled = true

    @State private var confirmingLogout = false
    @State private var isLoggingOut = false
    @State private var previewingSplash = false

    private var appVersionText: String {
        let short = Bundle.main.releaseVersionNumber ?? "1.0"
        if let build = Bundle.main.buildVersionNumber, !build.isEmpty {
            return "\(short) (\(build))"
        }
        return short
    }

    var body: some View {
        NavigationStack {
            DSList {
                // ═══ 账号与安全 ═══
                Section {
                    NavigationLink {
                        AccountInfoView(account: account)
                    } label: {
                        Label("账号与安全", systemImage: "lock.shield")
                    }
                }

                // ═══ 显示与快捷控制 ═══
                Section("通用") {
                    Toggle(isOn: $splashEnabled) {
                        Label("初始画面动画", systemImage: "sparkles")
                    }

                    if splashEnabled {
                        Button {
                            previewingSplash = true
                        } label: {
                            HStack {
                                Label("预览起亚开场动画", systemImage: "play.circle")
                                Spacer()
                                Text("2.0 秒")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    NavigationLink {
                        VehiclePlaceGallery(selection: $place)
                    } label: {
                        LabeledContent {
                            Text(place.title)
                        } label: {
                            Label("车模场景", systemImage: "cube")
                        }
                    }

                    Picker(selection: $appearance) {
                        Text("跟随系统").tag("system")
                        Text("日间").tag("light")
                        Text("夜间").tag("dark")
                    } label: {
                        Label("日夜主题", systemImage: "circle.lefthalf.filled")
                    }

                    if appearance == "system" {
                        Toggle("按北京时间模拟场景光照", isOn: $chinaClockLighting)
                        Text("关闭时，车模场景与手机日夜外观同步。开启后，中国境内车辆的场景亮度随北京时间变化。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }

                    NavigationLink {
                        SiriShortcutsGuideView()
                    } label: {
                        Label("Siri 快捷指令", systemImage: "mic.badge.plus")
                    }

                    NavigationLink {
                        SettingsView(scope: .preferences)
                    } label: {
                        Label("应用偏好设置", systemImage: "slider.horizontal.3")
                    }
                }

                // ═══ 隐私与协议 ═══
                Section("隐私与协议") {
                    DSNavigationLink("个人信息授权设置", systemImage: "person.crop.circle.badge.checkmark") {
                        PersonalInfoAuthView()
                    }
                    DSNavigationLink("用户协议", systemImage: "doc.text") {
                        LegalDocumentView(
                            title: "用户协议",
                            summary: "起亚车联网（Kia Connect）用户服务协议",
                            detail: "本客户端用于连接您的车联网账号并执行车辆状态查询与远程控制。使用前请确保您已阅读并同意官方车联网服务条款。"
                        )
                    }
                    DSNavigationLink("隐私协议", systemImage: "hand.raised") {
                        LegalDocumentView(
                            title: "隐私协议",
                            summary: "起亚车联网隐私政策",
                            detail: "您的账号令牌仅存储在设备系统钥匙串（Keychain）中，车辆状态缓存仅保存在本机数据库与您的个人 iCloud（如启用）中。"
                        )
                    }
                    DSNavigationLink("隐私政策摘要", systemImage: "doc.plaintext") {
                        LegalDocumentView(
                            title: "隐私政策摘要",
                            summary: "核心隐私保护要点",
                            detail: "1. 仅在必要时请求定位、通知、相册与生物识别权限。\n2. 登录凭据使用 Keychain 加密保存，退出登录时立即清除。\n3. 不会向第三方广告平台上传车辆 VIN 或位置信息。"
                        )
                    }
                    DSNavigationLink("个人信息收集清单", systemImage: "list.bullet") {
                        LegalDocumentView(
                            title: "个人信息收集清单",
                            summary: "功能与对应信息清单",
                            detail: "• 账号登录：用户名/手机号、会话令牌（存 Keychain）\n• 车辆控制：VIN、车辆标识、远程控制 PIN\n• 头像设置：您主动选择的相册图片\n• 定位与地图：仅在查看车辆位置或天气时使用设备位置"
                        )
                    }
                    DSNavigationLink("第三方信息共享清单", systemImage: "person.2") {
                        LegalDocumentView(
                            title: "第三方信息共享清单",
                            summary: "网络通信与系统服务说明",
                            detail: "• 车联网服务端（prd.cn-ccapi.kia.com / uars-k.hmgmobility.com.cn）：用于登录鉴权与车辆指令通信。\n• Apple APNs / MapKit / WeatherKit：用于系统推送通知、地图定位与天气展示。"
                        )
                    }
                    DSNavigationLink("应用权限管理", systemImage: "lock.shield") {
                        AppPermissionManagementView()
                    }
                    DSNavigationLink("开源许可证", systemImage: "doc.text") {
                        LegalDocumentView(
                            title: "开源许可证",
                            summary: "BetterBlue 开源项目与第三方组件",
                            detail: "BetterBlue 及 BetterBlueKit 遵循对应开源许可协议。第三方依赖清单与许可证文本随工程仓库一并维护。"
                        )
                    }
                }

                // ═══ 版本与备案 ═══
                Section("关于") {
                    DSInfoRow("当前版本", value: appVersionText, symbol: "info.circle")
                    DSInfoRow("ICP 备案号", value: "待确认", symbol: "doc.text")
                }

                // ═══ 退出登录 ═══
                Section {
                    Button(role: .destructive) {
                        confirmingLogout = true
                    } label: {
                        HStack {
                            Spacer()
                            if isLoggingOut {
                                ProgressView()
                            } else {
                                Text("退出登录")
                                    .fontWeight(.semibold)
                            }
                            Spacer()
                        }
                    }
                    .disabled(isLoggingOut)
                }
            }
            .navigationTitle("通用设置")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .confirmationDialog("退出当前账号？", isPresented: $confirmingLogout, titleVisibility: .visible) {
                Button("退出登录", role: .destructive) {
                    Task { await performLogout() }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("将向服务端发起设备登出，并清除本机凭据、缓存头像及关联车辆。")
            }
            .fullScreenCover(isPresented: $previewingSplash) {
                KiaSplashView {
                    previewingSplash = false
                }
            }
        }
        .preferredColorScheme(appearance == "dark" ? .dark : appearance == "light" ? .light : nil)
    }

    private func performLogout() async {
        isLoggingOut = true
        for vehicle in account.safeVehicles {
            CommandCompletionWatcher.cancel(vin: vehicle.vin)
        }
        ProfileAvatarCache.shared.clearAll()
        UserCenterIdentity.clearCache(accountId: account.id)
        await BBAccount.logoutAndRemoveAccount(account, modelContext: modelContext)
        isLoggingOut = false
        dismiss()
    }
}

// MARK: - Subviews

private struct SiriShortcutsGuideView: View {
    @Environment(\.openURL) private var openURL

    private let commands: [(title: String, phrase: String, icon: String)] = [
        ("解锁 / 锁定车门", "“嘿 Siri，锁车”", "lock.fill"),
        ("远程启动空调", "“嘿 Siri，打开车内空调”", "fan.fill"),
        ("刷新车辆状态", "“嘿 Siri，查看车辆状态”", "arrow.clockwise"),
        ("鸣笛闪灯寻车", "“嘿 Siri，寻找我的车”", "light.beacon.max")
    ]

    var body: some View {
        DSList {
            Section {
                ForEach(commands, id: \.title) { item in
                    HStack(spacing: 12) {
                        Image(systemName: item.icon)
                            .foregroundStyle(DSColor.accent)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title)
                                .font(.subheadline.weight(.medium))
                            Text(item.phrase)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                Text("支持的语音与快捷指令")
            } footer: {
                Text("所有车辆操作已注册为系统 App Intent，可在 Apple「快捷指令」App 中自由编排自动化。")
            }

            Section {
                Button {
                    if let url = URL(string: "shortcuts://") {
                        openURL(url)
                    }
                } label: {
                    Label("打开「快捷指令」App", systemImage: "arrow.up.forward.app")
                }
            }
        }
        .navigationTitle("Siri 快捷指令")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct PersonalInfoAuthView: View {
    @AppStorage("kiaAuthDiagnosticsEnabled") private var allowDiagnostics = false
    @AppStorage("kiaAuthLocationWeatherEnabled") private var allowLocationWeather = true

    var body: some View {
        DSList {
            Section {
                Toggle("车辆位置用于天气展示", systemImage: "cloud.sun", isOn: $allowLocationWeather)
                Toggle("本地诊断日志记录", systemImage: "doc.text", isOn: $allowDiagnostics)
            } header: {
                Text("授权开关")
            } footer: {
                Text("关闭后仅影响本机相关辅助功能，不影响核心车控。")
            }
        }
        .navigationTitle("个人信息授权设置")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct AppPermissionManagementView: View {
    @Environment(\.openURL) private var openURL
    @State private var notificationStatus = "读取中…"
    @State private var locationStatus = "读取中…"
    @State private var photoStatus = "读取中…"
    @State private var biometricStatus = "读取中…"

    var body: some View {
        DSList {
            Section("当前系统权限") {
                permissionRow("通知", status: notificationStatus, icon: "bell.badge")
                permissionRow("定位服务", status: locationStatus, icon: "location")
                permissionRow("照片图库", status: photoStatus, icon: "photo")
                permissionRow("生物识别", status: biometricStatus, icon: "faceid")
            }

            Section {
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        openURL(url)
                    }
                } label: {
                    Label("前往系统设置修改权限", systemImage: "gear")
                }
            } footer: {
                Text("iOS 系统权限需在「设置 → 驰弦」中统一调整。")
            }
        }
        .navigationTitle("应用权限管理")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await refreshStatuses()
        }
    }

    private func permissionRow(_ title: String, status: String, icon: String) -> some View {
        DSInfoRow(title, value: status, symbol: icon)
    }

    private func refreshStatuses() async {
        let notifSettings = await UNUserNotificationCenter.current().notificationSettings()
        switch notifSettings.authorizationStatus {
        case .authorized, .provisional, .ephemeral: notificationStatus = "已允许"
        case .denied: notificationStatus = "已拒绝"
        case .notDetermined: notificationStatus = "未询问"
        @unknown default: notificationStatus = "未知"
        }

        let loc = CLLocationManager().authorizationStatus
        switch loc {
        case .authorizedAlways: locationStatus = "始终允许"
        case .authorizedWhenInUse: locationStatus = "使用期间允许"
        case .denied, .restricted: locationStatus = "已拒绝"
        case .notDetermined: locationStatus = "未询问"
        @unknown default: locationStatus = "未知"
        }

        let photos = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        switch photos {
        case .authorized: photoStatus = "完全访问"
        case .limited: photoStatus = "选定照片"
        case .denied, .restricted: photoStatus = "已拒绝"
        case .notDetermined: photoStatus = "未询问"
        @unknown default: photoStatus = "未知"
        }

        let la = LAContext()
        var error: NSError?
        if la.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) {
            biometricStatus = la.biometryType == .faceID ? "面容 ID 可用" : "触控 ID 可用"
        } else {
            biometricStatus = "不可用"
        }
    }
}

private struct LegalDocumentView: View {
    let title: String
    let summary: String
    let detail: String

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(summary)
                    .font(.headline)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineSpacing(5)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
        }
        .dsSafeScrollEdges()
        .background(DSPageBackdrop())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct VehiclePlaceGallery: View {
    @Binding var selection: VehicleRenderBridge.Place
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 14) {
                ForEach(VehicleRenderBridge.Place.allCases, id: \.self) { item in
                    Button {
                        selection = item
                        dismiss()
                    } label: {
                        ZStack(alignment: .bottomLeading) {
                            Color.clear.aspectRatio(2.65, contentMode: .fit)
                                .background {
                                    if item == .studio {
                                        StudioPlacePreview()
                                    } else {
                                        Image("gen_sunny_day").resizable().scaledToFill()
                                    }
                                }
                            LinearGradient(colors: [.clear, .black.opacity(0.72)],
                                           startPoint: .center, endPoint: .bottom)
                            HStack {
                                Text(item.title).font(.headline)
                                Spacer()
                                if item == selection {
                                    Image(systemName: "checkmark.circle.fill").font(.title2)
                                }
                            }
                            .foregroundStyle(.white)
                            .padding(16)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(item == selection ? .isSelected : [])
                }
                Text("远山原野会随天气变化。无缝摄影棚不显示室外降水。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .padding()
        }
        .navigationTitle("车模场景")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct StudioPlacePreview: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        LinearGradient(colors: dark
            ? [Color(white: 0.08), Color(red: 0.24, green: 0.32, blue: 0.42), Color(white: 0.08)]
            : [Color(white: 0.53), Color(white: 0.93), Color(white: 0.54)],
            startPoint: .top, endPoint: .bottom)
            .overlay {
                Image(systemName: "camera.aperture")
                    .font(.largeTitle)
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.25), radius: 8)
            }
    }
}
