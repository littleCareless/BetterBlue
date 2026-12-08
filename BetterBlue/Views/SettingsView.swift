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

struct SettingsView: View {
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

    // MARK: - Nightly charge check

    private var showsNightlyChargeCheck: Bool {
        appSettings.liveActivitiesEnabled
            && displayedVehicles.contains { $0.fuelType.hasElectricCapability }
    }

    /// The check time as a date for the picker; picking one makes it the
    /// user's own time instead of the schedule-derived default.
    private var nightlyCheckTimeBinding: Binding<Date> {
        Binding(
            get: {
                LiveActivityManager.nightlyCheckTime(for: displayedVehicles).date(on: Date()) ?? Date()
            },
            set: { date in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                appSettings.nightlyChargeCheckMinutes = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            }
        )
    }

    private var nightlyCheckFooter: String {
        let explanation = "Each night at this time, BetterBlue checks whether your EV has started charging "
            + "and, if it has, starts its Live Activity — no need to open the app."
        if appSettings.nightlyChargeCheckMinutes == nil,
           let fallback = LiveActivityManager.defaultNightlyCheckTime(for: displayedVehicles) {
            return explanation + " Set to 5 minutes after \(fallback.vehicleName)'s "
                + "\(fallback.offPeakStart.localizedString) off-peak start."
        }
        return explanation
    }

    private func syncNightlyCheck() {
        Task { await LiveActivityManager.shared.syncNightlyCheck() }
    }

    var body: some View {
        NavigationView {
            List {
                // Vehicles section for display management
                let allVehicles = displayedVehicles
                if !allVehicles.isEmpty {
                    Section {
                        ForEach(displayedVehicles, id: \.id) { bbVehicle in
                            NavigationLink(destination: VehicleInfoView(
                                bbVehicle: bbVehicle,
                            )) {
                                VStack(alignment: .leading) {
                                    Text(bbVehicle.displayName)
                                        .font(.headline)
                                    Text("VIN：\(bbVehicle.vin)")
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                            }
                        }
                        .onMove(perform: moveVehicles)
                        .onDelete(perform: hideVehicles)
                    } header: {
                        Text("车辆")
                    }
                }

                Section {
                    ForEach(accounts) { account in
                        NavigationLink(destination: AccountInfoView(
                            account: account,
                        )) {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(account.username)
                                        .font(.headline)
                                    Text(account.brandEnum.displayName)
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }

                                Spacer()
                            }
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                pendingLogout = account
                            } label: {
                                Label("退出登录", systemImage: "rectangle.portrait.and.arrow.right")
                            }
                        }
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
                        .foregroundColor(.blue)
                    }
                }

                Section {
                    Picker("刷新间隔", selection: $appSettings.widgetRefreshInterval) {
                        ForEach(WidgetRefreshInterval.allCases, id: \.rawValue) { interval in
                            Text(interval.displayName).tag(interval)
                        }
                    }
                    Toggle("小组件通知", isOn: $appSettings.notificationsEnabled)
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
                    if showsNightlyChargeCheck {
                        Toggle("充电开始时启动", isOn: $appSettings.nightlyChargeCheckEnabled)
                        if appSettings.nightlyChargeCheckEnabled {
                            DatePicker(
                                "检查时间",
                                selection: nightlyCheckTimeBinding,
                                displayedComponents: .hourAndMinute
                            )
                            if appSettings.nightlyChargeCheckMinutes != nil,
                               LiveActivityManager.defaultNightlyCheckTime(for: displayedVehicles) != nil {
                                Button("使用充电计划时间") {
                                    appSettings.nightlyChargeCheckMinutes = nil
                                }
                            }
                        }
                    }
                } header: {
                    Text("小组件设置")
                } footer: {
                    if showsNightlyChargeCheck, appSettings.nightlyChargeCheckEnabled {
                        Text(nightlyCheckFooter)
                    }
                }
                .onChange(of: appSettings.liveActivitiesEnabled) { syncNightlyCheck() }
                .onChange(of: appSettings.nightlyChargeCheckEnabled) { syncNightlyCheck() }
                .onChange(of: appSettings.nightlyChargeCheckMinutes) { syncNightlyCheck() }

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

                    // Only the EV trip screen uses it, so hide it from
                    // gas-only garages.
                    if displayedVehicles.contains(where: { $0.fuelType.hasElectricCapability }) {
                        Picker("能耗单位", selection: $appSettings.preferredEfficiencyUnit) {
                            ForEach(EfficiencyUnit.allCases) { unit in
                                Text(unit.abbreviation).tag(unit)
                            }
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

                        NavigationLink("网络日志") {
                            HTTPLogView()
                        }

                        NavigationLink("同步诊断") {
                            DiagnosticInfoView()
                        }

                        NavigationLink("小组件状态") {
                            WidgetStatusDebugView()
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

                Section {
                    // Walk-away-lock Shortcuts guide hidden until the packaged
                    // shortcut is ready to distribute.
                    // NavigationLink(destination: WalkAwayLockGuideView()) {
                    //     Label("离车自动上锁", systemImage: "car.side.lock")
                    // }
                    NavigationLink(destination: TroubleshootingView()) {
                        Label("故障排查", systemImage: "questionmark.circle")
                    }
                } header: {
                    Text("帮助")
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
            .confirmationDialog("退出登录？", isPresented: Binding(
                get: { pendingLogout != nil },
                set: { if !$0 { pendingLogout = nil } }
            ), titleVisibility: .visible) {
                Button("退出登录", role: .destructive) {
                    if let acc = pendingLogout { logout(acc) }
                    pendingLogout = nil
                }
                Button("取消", role: .cancel) { pendingLogout = nil }
            } message: {
                Text("将删除该账号及其车辆数据，并从钥匙串清除登录凭证。")
            }
            // 设计系统：页面用画布底色，分组行用卡片面色，去掉系统默认的背景与分隔涂层。
            .scrollContentBackground(.hidden)
            .background(DSColor.canvas)
            .listRowBackground(DSColor.surface)
            .listRowSeparatorTint(DSColor.separator)
            .tint(DSColor.accent)
            .navigationTitle("设置")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("完成") {
                        dismiss()
                    }
                }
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

    @State private var pendingLogout: BBAccount?

    private func logout(_ account: BBAccount) {
        BBAccount.removeAccount(account, modelContext: modelContext)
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
                        Text(
                            "When enabled, BetterBlue will display a Live Activity on your " +
                            "Lock Screen and Dynamic Island while your vehicle is charging. " +
                            "The Live Activity shows real-time charging progress without " +
                            "needing to open the app."
                        )
                        .foregroundColor(.secondary)
                    }

                    // How it works
                    VStack(alignment: .leading, spacing: 8) {
                        Text("工作原理")
                            .font(.headline)
                        Text(
                            "为了让实时活动保持更新，应用会注册" +
                            "device with a lightweight backend service that periodically " +
                            "sends silent push notifications to wake the app and refresh " +
                            "the charging status."
                        )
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
                                .padding(.vertical, 12)
                                .background(DSColor.accent)
                                .foregroundColor(DSColor.textOnAccent)
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }

                    Spacer(minLength: 20)
                }
                .padding()
            }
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
