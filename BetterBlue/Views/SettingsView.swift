//
//  SettingsView.swift
//  BetterBlue
//
//  Created by Mark Schmidt on 7/14/25.
//

import BetterBlueKit
import SwiftData
import SwiftUI
import UIKit
import WidgetKit

extension Bundle {
    var releaseVersionNumber: String? {
        return infoDictionary?["CFBundleShortVersionString"] as? String
    }

    var buildVersionNumber: String? {
        return infoDictionary?["CFBundleVersion"] as? String
    }
}

struct WidgetButtonSettings: View {
    var body: some View {
        DSForm {
            Section {
                ForEach(1...4, id: \.self) { slot in
                    WidgetSlotToggle(slot: slot)
                }
            } footer: {
                Text("各尺寸默认跟随控车首页前四个操作。关闭「跟随首页操作」后，下方设置生效。长按桌面小组件，选择「编辑小组件」可单独调整各位置的动作与颜色。隐藏后其余按钮自动排列。")
            }
        }.navigationTitle("桌面小组件按钮")
    }
}

private struct WidgetSlotToggle: View {
    let slot: Int
    @AppStorage private var visible: Bool

    init(slot: Int) {
        self.slot = slot
        _visible = AppStorage(wrappedValue: true, "widget.slot.\(slot).visible", store: UserDefaults(suiteName: AppIdentifiers.appGroup))
    }

    var body: some View {
        Toggle("显示按钮 \(slot)", isOn: $visible)
            .onChange(of: visible) { WidgetCenter.shared.reloadAllTimelines() }
    }
}

struct SettingsView: View {
    enum Scope {
        case all, accounts, vehicles, preferences

        var title: String {
            switch self {
            case .all: "设置"
            case .accounts: "账号管理"
            case .vehicles: "车辆管理"
            case .preferences: "应用设置"
            }
        }
    }

    var scope: Scope = .all

    @Environment(\.modelContext) private var modelContext
    @Query private var accounts: [BBAccount]
    @Query(
        filter: #Predicate<BBVehicle> { $0.isHidden == false },
        sort: \BBVehicle.sortOrder,
    ) private var displayedVehicles: [BBVehicle]
    @Environment(\.dismiss) private var dismiss
    @State private var appSettings = AppSettings.shared

    // Debug functionality - only in debug builds
    @State private var showingClearDataAlert = false
    @State private var clearDataResult: String?
    @State private var showingLiveActivitiesInfo = false
    @State private var showingExportSheet = false

    @ViewBuilder
    private var vehicleSection: some View {
        if !displayedVehicles.isEmpty {
            Section {
                ForEach(displayedVehicles, id: \.id) { bbVehicle in
                    NavigationLink(destination: VehicleInfoView(
                        bbVehicle: bbVehicle,
                    )) {
                        DSInfoRow(bbVehicle.displayName, value: bbVehicle.vin, symbol: "car.side")
                    }
                }
                .onMove(perform: moveVehicles)
                .onDelete(perform: hideVehicles)
            } header: {
                Text("车辆")
            }
        }
        if displayedVehicles.isEmpty, scope == .vehicles {
            ContentUnavailableView("暂无车辆", systemImage: "car.side")
        }
    }

    private struct AccountManagementRow: View {
        let account: BBAccount
        let onLogout: (BBAccount) -> Void
        @State private var confirmingLogout = false

        var body: some View {
            NavigationLink {
                AccountInfoView(account: account)
            } label: {
                DSInfoRow(account.username, value: account.brandEnum.displayName, symbol: "person")
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                // The swipe only asks for confirmation. A destructive swipe
                // would animate the row away before the dialog is anchored.
                Button {
                    confirmingLogout = true
                } label: {
                    Label("退出登录", systemImage: "rectangle.portrait.and.arrow.right")
                }
                .tint(.red)
            }
            .confirmationDialog("退出登录？", isPresented: $confirmingLogout, titleVisibility: .visible) {
                Button("退出登录", role: .destructive) { onLogout(account) }
                Button("取消", role: .cancel) {}
            } message: {
                Text("将删除该账号及其车辆数据，并从钥匙串清除登录凭证。")
            }
        }
    }

    private var accountSection: some View {
        Section {
            ForEach(accounts) { account in
                AccountManagementRow(account: account, onLogout: logout)
            }
        } header: {
            HStack {
                Text("账号")
                Spacer()
                NavigationLink {
                    AddAccountView()
                } label: {
                    Text("添加账号")
                        .expandedTapTarget()
                }
                .font(.caption)
                .foregroundStyle(DSColor.accent)
            }
        }
    }

    @ViewBuilder
    private var preferenceSections: some View {
        Section {
            Picker("刷新间隔", selection: $appSettings.widgetRefreshInterval) {
                ForEach(WidgetRefreshInterval.allCases, id: \.rawValue) { interval in
                    Text(interval.displayName).tag(interval)
                }
            }
            NavigationLink("桌面小组件按钮") { WidgetButtonSettings() }
            Toggle("小组件通知", systemImage: "bell", isOn: $appSettings.notificationsEnabled)
            Toggle(isOn: $appSettings.liveActivitiesEnabled) {
                HStack(spacing: 6) {
                    Text("实时活动")
                    Button {
                        showingLiveActivitiesInfo = true
                    } label: {
                        Text("测试版")
                            .font(.caption2)
                            .fontWeight(.bold)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(DSColor.accent)
                            .foregroundColor(DSColor.textOnAccent)
                            .clipShape(Capsule())
                            .expandedTapTarget()
                    }
                    .buttonStyle(.plain)
                }
            }
        } header: {
            Text("小组件设置")
        }

        Section {
            Picker("距离单位", selection: $appSettings.preferredDistanceUnit) {
                ForEach(Distance.Units.allCases) { unit in
                    Text(unit.displayName).tag(unit)
                }
            }

            Picker("温度单位", selection: $appSettings.preferredTemperatureUnit) {
                ForEach(Temperature.Units.allCases) { unit in
                    Text(unit.displayName).tag(unit)
                }
            }

        } header: {
            Text("单位")
        }

        Section {
            Toggle("调试模式", isOn: $appSettings.debugModeEnabled)

            if appSettings.debugModeEnabled {
                #if DEBUG
                    NavigationLink("地图居中调试") {
                        MapCenteringDebugView()
                    }
                #endif

                DSNavigationLink("网络日志", systemImage: "doc.text") {
                    HTTPLogView()
                }

                DSNavigationLink("同步诊断", systemImage: "stethoscope") {
                    DiagnosticInfoView()
                }

            }

            Button("清除所有数据") {
                showingClearDataAlert = true
            }
            .foregroundColor(.red)

            if let result = clearDataResult {
                Text(result)
                    .font(.caption)
                    .foregroundColor(result.contains("Error") ? .red : .green)
            }

            Button("导出调试数据") {
                showingExportSheet = true
            }

            // Outside debug mode on purpose: it's how a tester whose
            // app froze and was killed — no crash log for TestFlight
            // to attach — can still send the hang's call stack.
            let systemReports = SystemDiagnostics.shared.reportURLs
            if !systemReports.isEmpty {
                ShareLink(items: systemReports) {
                    Text("分享崩溃报告（\(systemReports.count)）")
                }
            }
        } header: {
            Text("调试设置")
        }

        if scope == .all {
            Section("帮助") {
                NavigationLink(destination: TroubleshootingView()) {
                    Label("故障排查", systemImage: "questionmark.circle")
                }
            }
        }

        // About section with version and GitHub links
        Section {
            if let version = Bundle.main.releaseVersionNumber, let build = Bundle.main.buildVersionNumber {
                HStack {
                    Label("版本号", systemImage: "calendar")
                    Spacer()
                    Text(version)
                }
                HStack {
                    Label("构建号", systemImage: "swift")
                    Spacer()
                    Text(build)
                }
            }

            Link(destination: URL(string: "https://github.com/schmidtwmark/BetterBlue")!) {
                Label("应用源码", systemImage: "location.app")
            }

            Link(destination: URL(string: "https://github.com/schmidtwmark/BetterBlueKit")!) {
                Label("客户端源码", systemImage: "apple.terminal")
            }
        } header: {
            Text("关于")
        }

        Section {
            Link(destination: URL(string: "https://apps.apple.com/qa/developer/mark-schmidt/id1502505700")!) {
                Label("我的其他应用", systemImage: "storefront")
            }
        } header: {
            Text("推荐")
        } footer: {
            let link = "[Mark Schmidt](https://markschmidt.io)"
            if let mailLink = try? AttributedString(markdown: "Created by \(link)") {
                Text(mailLink)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
    }

    private var settingsList: some View {
        DSList {
            if scope == .all || scope == .vehicles { vehicleSection }
            if scope == .all || scope == .accounts { accountSection }
            if scope == .all || scope == .preferences { preferenceSections }
        }
        .tint(DSColor.accent)
        .navigationTitle(scope.title)
        .navigationBarTitleDisplayMode(scope == .all ? .automatic : .inline)
        .toolbar {
            if scope == .all {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("完成") { dismiss() }
                }
            }
            if scope == .vehicles, !displayedVehicles.isEmpty {
                ToolbarItem(placement: .navigationBarTrailing) { EditButton() }
            }
        }
    }

    var body: some View {
        Group {
            if scope == .all {
                NavigationView { settingsList }
            } else {
                settingsList
            }
        }
        .alert("清除所有数据", isPresented: $showingClearDataAlert) {
            Button("取消", role: .cancel) {}
            Button("全部清除", role: .destructive) {
                clearAllData()
            }
        } message: {
            Text(
                "这将永久删除所有账号、车辆、调试" +
                    "configurations, and other app data. This action cannot be undone.",
            )
        }
        .sheet(isPresented: $showingLiveActivitiesInfo) {
            LiveActivitiesInfoSheet()
        }
        .sheet(isPresented: $showingExportSheet) {
            DebugExportSheet(accounts: accounts, appSettings: appSettings, modelContext: modelContext)
        }
    }

    private func logout(_ account: BBAccount) {
        for vehicle in account.safeVehicles {
            CommandCompletionWatcher.cancel(vin: vehicle.vin)
        }
        ProfileAvatarCache.shared.clearAll()
        UserCenterIdentity.clearCache(accountId: account.id)
        Task { @MainActor in
            await BBAccount.logoutAndRemoveAccount(account, modelContext: modelContext)
        }
    }

    private func deleteAccounts(offsets: IndexSet) {
        for index in offsets {
            BBAccount.removeAccount(accounts[index], modelContext: modelContext)
        }
    }

    private func getSortedVehiclesForSettings() -> [BBVehicle] {
        displayedVehicles
    }

    private func moveVehicles(from source: IndexSet, to destination: Int) {
        var vehicles = Array(displayedVehicles)
        vehicles.move(fromOffsets: source, toOffset: destination)

        // Update sort orders based on new positions
        for (index, vehicle) in vehicles.enumerated() {
            vehicle.sortOrder = index
        }

        do {
            try modelContext.save()
        } catch {
            BBLogger.error(.app, "SettingsView: Failed to update vehicle order: \(error)")
        }
    }

    private func hideVehicles(offsets: IndexSet) {
        for index in offsets {
            let bbVehicle = displayedVehicles[index]
            bbVehicle.isHidden = true
            do {
                try modelContext.save()
            } catch {
                BBLogger.error(.app, "SettingsView: Failed to hide vehicle: \(error)")
            }
        }
    }

    private func clearAllData() {
        do {
            // Delete all BBAccounts (which should cascade delete their vehicles due to .cascade relationship)
            try modelContext.delete(model: BBAccount.self)

            // Delete any orphaned BBVehicles that might still exist
            try modelContext.delete(model: BBVehicle.self)

            // Delete any orphaned climate presets
            try modelContext.delete(model: ClimatePreset.self)

            // Delete any HTTP logs
            try modelContext.delete(model: BBHTTPLog.self)

            try modelContext.save()

            clearDataResult = "✅ All data cleared successfully"
            BBLogger.info(.app, "SettingsView: Successfully cleared all SwiftData storage")

            // Clear the result message after 3 seconds
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
                clearDataResult = nil
            }
        } catch {
            clearDataResult = "❌ Error: \(error.localizedDescription)"
            BBLogger.error(.app, "SettingsView: Failed to clear data: \(error)")

            // Clear the error message after 5 seconds
            DispatchQueue.main.asyncAfter(deadline: .now() + 5.0) {
                clearDataResult = nil
            }
        }
    }

}

// `DebugExportData` and its supporting Codable types live in
// `BetterBlue/Utility/DebugExport.swift` so the error-detail share
// button produces the same payload as Settings → Export Debug Data.

// MARK: - Debug Export Sheet

private enum ExportMode: String, CaseIterable {
    case redacted = "Redacted"
    case raw = "Unredacted"
}

private struct DebugExportSheet: View {
    let accounts: [BBAccount]
    let appSettings: AppSettings
    let modelContext: ModelContext

    @Environment(\.dismiss) private var dismiss
    @State private var exportData: DebugExportData?
    @State private var showingShareSheet = false
    @State private var exportMode: ExportMode = .redacted

    private var displayedContent: String {
        guard let data = exportData else { return "" }
        return exportMode == .redacted ? data.redacted : data.raw
    }

    var body: some View {
        NavigationView {
            Group {
                if exportData == nil {
                    VStack(spacing: 16) {
                        ProgressView()
                            .scaleEffect(1.5)
                        Text("正在生成导出…")
                            .foregroundColor(.secondary)
                    }
                } else {
                    ScrollView {
                        Text(displayedContent)
                            .font(.system(.caption, design: .monospaced))
                            .padding()
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    .dsSafeScrollEdges()
                    .background(DSPageBackdrop())
                }
            }
            .navigationTitle("调试导出")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("完成") {
                        dismiss()
                    }
                }
                if exportData != nil {
                    ToolbarItem(placement: .principal) {
                        Picker("导出模式", selection: $exportMode) {
                            ForEach(ExportMode.allCases, id: \.self) { mode in
                                Text(mode.rawValue).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                        .fixedSize()
                    }
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button {
                            showingShareSheet = true
                        } label: {
                            Image(systemName: "square.and.arrow.up")
                        }
                    }
                }
            }
            .sheet(isPresented: $showingShareSheet) {
                ShareSheet(activityItems: [displayedContent])
            }
            .task {
                exportData = await DebugExportData.generate(
                    accounts: accounts,
                    appSettings: appSettings,
                    modelContext: modelContext
                )
            }
        }
    }
}

// MARK: - Live Activities Info Sheet

private struct LiveActivitiesInfoSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    // Header
                    VStack(alignment: .leading, spacing: 8) {
                        Label("实时活动", systemImage: "bolt.fill")
                            .font(.title2)
                            .fontWeight(.bold)
                        Text("测试功能")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    }

                    Divider()

                    // What it does
                    VStack(alignment: .leading, spacing: 8) {
                        Text("功能说明")
                            .font(.headline)
                        Text("开启后，可在锁屏和灵动岛查看车辆活动。")
                        .foregroundColor(.secondary)
                    }

                    // How it works
                    VStack(alignment: .leading, spacing: 8) {
                        Text("工作原理")
                            .font(.headline)
                        Text("应用通过静默推送唤醒并刷新车辆状态。")
                        .foregroundColor(.secondary)
                    }

                    VStack(alignment: .leading, spacing: 12) {
                        Text("为何是测试版？").font(.headline)
                        Text(
                            "实时活动目前为测试功能。" +
                            "Supporting push notifications in this way requires paying for " +
                            "cloud server time. If this feature ends up being too expensive " +
                            "to maintain, I will likely disable it."
                        )
                        .foregroundColor(.secondary)
                    }

                    // Privacy section
                    VStack(alignment: .leading, spacing: 12) {
                        Label("隐私", systemImage: "lock.shield.fill")
                            .font(.headline)
                            .foregroundColor(.green)

                        VStack(alignment: .leading, spacing: 8) {
                            PrivacyBullet(
                                icon: "checkmark.circle.fill",
                                text: "No vehicle information is sent to the backend"
                            )
                            PrivacyBullet(
                                icon: "checkmark.circle.fill",
                                text: "No account credentials leave your device"
                            )
                            PrivacyBullet(
                                icon: "checkmark.circle.fill",
                                text: "Only your device's push token is stored"
                            )
                            PrivacyBullet(
                                icon: "checkmark.circle.fill",
                                text: "令牌会在 8 小时后自动删除"
                            )
                        }
                    }
                    .padding()
                    .background(DSColor.success.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: DSRadius.inset, style: .continuous))

                    // Open source
                    VStack(alignment: .leading, spacing: 8) {
                        Text("开源")
                            .font(.headline)
                        Text(
                            "后端服务完全开源，你可以查看" +
                            "数据如何收集、如何使用。"
                        )
                        .foregroundColor(.secondary)

                        Button {
                            if let url = URL(string: "https://github.com/schmidtwmark/BetterBlue/tree/main/LiveActivityBackend") {
                                UIApplication.shared.open(url)
                            }
                        } label: {
                            Text("查看后端源码")
                                .font(.subheadline)
                                .fontWeight(.medium)
                                .frame(maxWidth: .infinity)
                        }
                        .controlSize(.large)
                        .buttonStyle(.glassProminent)
                    }

                    Spacer(minLength: 20)
                }
                .padding()
            }
            .dsSafeScrollEdges()
            .background(DSPageBackdrop())
            .navigationTitle("关于实时活动")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        dismiss()
                    }
                }
            }
        }
    }
}

private struct PrivacyBullet: View {
    let icon: String
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon)
                .foregroundColor(.green)
                .font(.subheadline)
            Text(text)
                .font(.subheadline)
                .foregroundColor(.secondary)
        }
    }
}

#Preview {
    struct PreviewWrapper: View {
        var body: some View {
            SettingsView()
                .modelContainer(for: [BBAccount.self, BBVehicle.self, ClimatePreset.self])
        }
    }
    return PreviewWrapper()
}
