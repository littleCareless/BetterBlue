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
        }
        .navigationTitle("桌面小组件按钮")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct WidgetSlotToggle: View {
    let slot: Int
    @AppStorage private var visible: Bool

    init(slot: Int) {
        self.slot = slot
        _visible = AppStorage(wrappedValue: true, "widget.slot.\(slot).visible", store: AppPreferences.widgetStore)
    }

    var body: some View {
        Toggle("显示按钮 \(slot)", isOn: $visible)
            .onChange(of: visible) {
                guard !BBAccount.offlineReview else { return }
                WidgetCenter.shared.reloadAllTimelines()
            }
    }
}

struct SettingsView: View {
    enum Scope {
        case all, accounts, vehicles, preferences

        var title: String {
            switch self {
            case .all: "设置"
            case .accounts: "账号管理"
            case .vehicles: "车辆列表"
            case .preferences: "应用偏好设置"
            }
        }
    }

    var scope: Scope = .all
    // A push from MoreView already has a navigation container and a back button.
    var embedded = false
    private var isStandalone: Bool { scope == .all && !embedded }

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
    @State private var vehicleChangeFailed = false

    @ViewBuilder
    private var vehicleSection: some View {
        if !displayedVehicles.isEmpty {
            Section {
                ForEach(displayedVehicles, id: \.id) { bbVehicle in
                    NavigationLink(destination: VehicleInfoView(
                        bbVehicle: bbVehicle,
                    )) {
                        let simulated = bbVehicle.account?.id == bbVehicle.accountId
                            && bbVehicle.account?.isSimulatedAccount == true
                        DSInfoRow(simulated ? "模拟车 · \(bbVehicle.displayName)" : bbVehicle.displayName,
                                  value: bbVehicle.vin, symbol: "car.side", active: simulated)
                    }
                }
                .onMove(perform: moveVehicles)
                .onDelete(perform: hideVehicles)
            } header: {
                Text("车辆（\(displayedVehicles.count)）")
            } footer: {
                Text("轻点车辆查看资料。编辑可调整顺序或隐藏车辆。\(restoreHint)")
            }
        }
        if displayedVehicles.isEmpty, scope == .vehicles {
            ContentUnavailableView {
                Label("暂无可显示的车辆", systemImage: "car.side")
            } description: {
                Text(restoreHint)
            } actions: {
                NavigationLink("账号管理") { SettingsView(scope: .accounts) }
                    .buttonStyle(.glass)
            }
        }
    }

    private var restoreHint: String {
        guard accounts.contains(where: \.isSimulatedAccount) else {
            return "已隐藏的车辆可在该账号的「登录凭据与会话」中恢复。"
        }
        if accounts.allSatisfy(\.isSimulatedAccount) {
            return "隐藏的模拟车可在「模拟账号管理」中恢复。"
        }
        return "隐藏的模拟车可在「模拟账号管理」中恢复，真实车辆可在所属账号的「登录凭据与会话」中恢复。"
    }

    private struct AccountManagementRow: View {
        let account: BBAccount
        let onLogout: (BBAccount) -> Void
        @State private var confirmingLogout = false

        var body: some View {
            NavigationLink {
                AccountInfoView(account: account)
            } label: {
                if account.isSimulatedAccount {
                    DSInfoRow("模拟账号", value: account.simulationNumber, symbol: "person.crop.circle", active: true)
                } else {
                    DSInfoRow(account.username, value: account.brandEnum.displayName, symbol: "person")
                }
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                // The swipe only asks for confirmation. A destructive swipe
                // would animate the row away before the dialog is anchored.
                Button {
                    confirmingLogout = true
                } label: {
                    Label(account.removalActionTitle, systemImage: account.isSimulatedAccount
                          ? "trash" : "rectangle.portrait.and.arrow.right")
                }
                .tint(.red)
            }
            .confirmationDialog(account.isSimulatedAccount ? "移除模拟账号？" : "退出登录？",
                                isPresented: $confirmingLogout, titleVisibility: .visible) {
                Button(account.removalActionTitle, role: .destructive) { onLogout(account) }
                Button("取消", role: .cancel) {}
            } message: {
                Text(account.isSimulatedAccount
                     ? account.simulationRemovalMessage
                     : "将删除该账号及其车辆数据，并从钥匙串清除登录凭证。")
            }
        }
    }

    private var accountSection: some View {
        Section {
            ForEach(accounts) { account in
                AccountManagementRow(account: account, onLogout: logout)
            }
            NavigationLink {
                AddAccountView()
            } label: {
                Label("添加账号", systemImage: "person.badge.plus")
                    .foregroundStyle(DSColor.accent)
                    .frame(minHeight: 44)
            }
        } header: {
            Text("账号")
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
            Toggle("实时活动", systemImage: "waveform", isOn: $appSettings.liveActivitiesEnabled)
            Button {
                showingLiveActivitiesInfo = true
            } label: {
                Label("了解实时活动测试版", systemImage: "info.circle")
                    .frame(minHeight: 44)
            }
        } header: {
            Text("小组件设置")
        } footer: {
            if BBAccount.offlineReview {
                Text("隔离模拟中的设置只用于本次预览，不会同步到桌面、手表或 iCloud。")
            }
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
                DSNavigationLink("网络日志", systemImage: "doc.text") {
                    HTTPLogView()
                }

                DSNavigationLink("同步诊断", systemImage: "stethoscope") {
                    DiagnosticInfoView()
                }

            }

            Button("导出调试数据") {
                showingExportSheet = true
            }

            // Outside debug mode on purpose: it's how a tester whose
            // app froze and was killed — no crash log for TestFlight
            // to attach — can still send the hang's call stack.
            let systemReports = BBAccount.offlineReview ? [] : SystemDiagnostics.shared.reportURLs
            if !systemReports.isEmpty {
                ShareLink(items: systemReports) {
                    Text("分享崩溃报告（\(systemReports.count)）")
                }
            }
        } header: {
            Text("调试设置")
        } footer: {
            DebugExportScopeNotice(accounts: accounts)
        }

        if scope == .all {
            Section("帮助") {
                NavigationLink(destination: TroubleshootingView()) {
                    Label("故障排查", systemImage: "questionmark.circle")
                }
            }
        }

        // Version and build information
        Section {
            if let version = Bundle.main.releaseVersionNumber, let build = Bundle.main.buildVersionNumber {
                DSInfoRow("版本号", value: version, symbol: "calendar")
                DSInfoRow("构建号", value: build, symbol: "swift")
            }
        } header: {
            Text("关于")
        }
    }

    private var settingsList: some View {
        DSList {
            if scope == .all || scope == .vehicles { vehicleSection }
            if scope == .all || scope == .accounts { accountSection }
            if scope == .all || scope == .preferences { preferenceSections }
        }
        .tint(DSColor.accent)
        .scrollEdgeEffectHidden(true, for: .bottom)
        .toolbarBackground(.hidden, for: .tabBar)
        .navigationTitle(scope.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if isStandalone {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            if (scope == .vehicles || scope == .all), !displayedVehicles.isEmpty {
                ToolbarItem(placement: .navigationBarTrailing) { EditButton() }
            }
        }
    }

    var body: some View {
        Group {
            if isStandalone {
                NavigationStack { settingsList }
            } else {
                settingsList
            }
        }
        .alert("未能更新车辆列表", isPresented: $vehicleChangeFailed) {
            Button("好", role: .cancel) {}
        } message: {
            Text("已保留原来的显示状态和排序，请重试。")
        }
        .alert("清除所有数据", isPresented: $showingClearDataAlert) {
            Button("取消", role: .cancel) {}
            Button("全部清除", role: .destructive) {
                clearAllData()
            }
        } message: {
            Text("这将永久删除所有账号、车辆、调试配置及其他应用数据。此操作无法撤销。")
        }
        .sheet(isPresented: $showingLiveActivitiesInfo) {
            LiveActivitiesInfoSheet()
        }
        .sheet(isPresented: $showingExportSheet) {
            DebugExportSheet(accounts: accounts, appSettings: appSettings, modelContext: modelContext)
        }
    }

    private func logout(_ account: BBAccount) {
        account.clearProfileSession()
        Task { @MainActor in
            await BBAccount.logoutAndRemoveAccount(account, modelContext: modelContext)
        }
    }

    private func deleteAccounts(offsets: IndexSet) {
        for index in offsets {
            accounts[index].clearProfileSession()
            BBAccount.removeAccount(accounts[index], modelContext: modelContext)
        }
    }

    private func getSortedVehiclesForSettings() -> [BBVehicle] {
        displayedVehicles
    }

    private func moveVehicles(from source: IndexSet, to destination: Int) {
        var vehicles = Array(displayedVehicles)
        guard source.allSatisfy(vehicles.indices.contains), (0...vehicles.count).contains(destination),
              vehicles.allSatisfy({ $0.isLive && !$0.isHidden }) else { return }
        vehicles.move(fromOffsets: source, toOffset: destination)

        let previous = vehicles.map(\.sortOrder)
        for (index, vehicle) in vehicles.enumerated() {
            vehicle.sortOrder = index
        }

        do {
            try modelContext.save()
        } catch {
            for (vehicle, old) in zip(vehicles, previous) { vehicle.sortOrder = old }
            vehicleChangeFailed = true
            BBLogger.error(.app, "SettingsView: Failed to update vehicle order: \(error)")
        }
    }

    private func hideVehicles(offsets: IndexSet) {
        let rows = displayedVehicles
        guard offsets.allSatisfy(rows.indices.contains) else { return }
        let targets = offsets.map { rows[$0] }
        guard targets.allSatisfy({ $0.isLive && !$0.isHidden }) else { return }
        for car in targets { car.isHidden = true }
        do {
            try modelContext.save()
        } catch {
            for car in targets { car.isHidden = false }
            vehicleChangeFailed = true
            BBLogger.error(.app, "SettingsView: Failed to hide vehicle: \(error)")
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

private struct DebugExportScopeNotice: View {
    let accounts: [BBAccount]

    var body: some View {
        if accounts.contains(where: \.isSimulatedAccount), accounts.contains(where: { !$0.isSimulatedAccount }) {
            Text("调试导出包含所有真实账号和模拟账号、关联车辆（含隐藏车辆）及相关网络日志。即使当前选中模拟车，也请在分享前检查内容。")
                .font(.footnote)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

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
        NavigationStack {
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
                        DebugExportScopeNotice(accounts: accounts)
                            .padding(.horizontal)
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
                                Text(mode == .redacted ? "已脱敏" : "原始数据").tag(mode)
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
                        .accessibilityLabel(exportMode == .redacted ? "分享脱敏数据" : "分享原始数据")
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
        NavigationStack {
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
                        Text("实时活动依赖云服务器推送。如果运行成本过高，这项测试功能可能会停用。")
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
                                text: "不向实时活动后端发送车辆信息"
                            )
                            PrivacyBullet(
                                icon: "checkmark.circle.fill",
                                text: "不向实时活动后端发送账号凭据"
                            )
                            PrivacyBullet(
                                icon: "checkmark.circle.fill",
                                text: "实时活动后端仅保存本机推送令牌"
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
