//
//  MoreView.swift
//  更多：功能聚合入口（中文）
//

import BetterBlueKit
import SwiftUI

struct MoreView: View {
    let vehicle: BBVehicle
    @State private var showingClimate = false
    private var simulated: Bool { vehicle.account?.brandEnum == .fake }

    var body: some View {
        DSPage {
            VStack(alignment: .leading, spacing: DSSpacing.lg) {
                vehicleShortcuts
                if vehicle.isChinaKia || vehicle.isSimulatedK5 {
                    K5BatteryCard(vehicle: vehicle)
                }
                if simulated {
                    simulatedServices
                } else {
                    vehicleServices
                    vehicleSettings
                }
                if vehicle.isChinaKia { connectedServices }
                if vehicle.account != nil { appServices }
                if vehicle.isChinaKia, let quota = vehicle.account?.chinaAPI?.latestQuota {
                    DSCardSection(title: "最近一次接口配额") {
                        DSInfoRow("服务", value: quota.host)
                        DSInfoRow("剩余次数", value: "\(quota.remaining) / \(quota.limit)", active: true)
                        DSInfoRow("记录时间", value: quota.observed.formatted())
                        if let reset = quota.reset { DSInfoRow("预计重置", value: reset.formatted()) }
                    }
                }
            }
        }
        .scrollEdgeEffectHidden(true, for: .bottom)
        .toolbarBackground(.hidden, for: .tabBar)
        .navigationTitle("更多服务")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showingClimate) {
            ClimateSettingsSheet(vehicle: vehicle)
        }
    }

    private var vehicleShortcuts: some View {
        DSCard(padding: 0) {
            VStack(spacing: 0) {
                NavigationLink {
                    VehicleInfoView(bbVehicle: vehicle)
                } label: {
                    ProfileVehicleLabel(vehicle: vehicle, heading: "车辆信息")
                        .accessibilityHint("查看车型、VIN 与账号")
                }
                Divider().padding(.horizontal, DSSpacing.md)
                VehicleShortcutGrid {
                    NavigationLink {
                        VehicleStatusDetailView(vehicle: vehicle)
                    } label: {
                        VehicleShortcutLabel("车况", icon: "gauge.with.dots.needle.67percent", detail: "查看车门、胎压和续航")
                    }
                    NavigationLink {
                        EngineRemoteControlView(vehicle: vehicle)
                    } label: {
                        VehicleShortcutLabel("远程启动", icon: "power", detail: "打开引擎和空调控制")
                    }
                    Button { showingClimate = true } label: {
                        VehicleShortcutLabel("空调设定", icon: "fan", detail: "设置本次启动的温度、除霜和时长")
                    }
                    NavigationLink {
                        EngineReservationView(vehicle: vehicle)
                    } label: {
                        VehicleShortcutLabel(simulated ? "预约预览" : "预约启动", icon: "clock.badge.checkmark",
                                             detail: simulated ? "本地预览时间和温度，不发送预约" : "设置启动时间和温度")
                    }
                }
            }
            .buttonStyle(DSPressStyle())
        }
    }

    private var simulatedServices: some View {
        VStack(alignment: .leading, spacing: DSSpacing.sm) {
            DSCard(padding: 0) {
                VehicleShortcutGrid {
                    NavigationLink {
                        FakeVehicleDetailView(vehicle: vehicle)
                    } label: {
                        VehicleShortcutLabel("模拟状态", icon: "slider.horizontal.3", detail: "编辑模拟里程、门窗和空调")
                    }
                    NavigationLink {
                        ClimateScenesView(vehicle: vehicle)
                    } label: {
                        VehicleShortcutLabel("空调场景", icon: "fan", detail: "管理本地空调预设")
                    }
                    NavigationLink {
                        ChinaTripView(vehicle: vehicle)
                    } label: {
                        VehicleShortcutLabel("行程油耗", icon: "road.lanes", detail: "查看模拟油量和里程")
                    }
                    NavigationLink {
                        AutoCareView(vehicle: vehicle)
                    } label: {
                        VehicleShortcutLabel("车辆诊断", icon: "stethoscope", detail: "查看模拟车况与车机报告")
                    }
                }
                .buttonStyle(DSPressStyle())
            }
            Text("当前使用本地模拟车。关联实车后可按车辆配置使用驾驶评分、通知和车辆个性化设置。")
                .font(.footnote).foregroundStyle(DSColor.textSecondary)
                .padding(.horizontal, DSSpacing.sm)
        }
    }

    private var vehicleServices: some View {
        DSCard(padding: 0) {
            VehicleShortcutGrid {
                NavigationLink {
                    ChinaTripView(vehicle: vehicle)
                } label: {
                    VehicleShortcutLabel("行程油耗", icon: "road.lanes", detail: "查看行程记录、油量和续航")
                }
                NavigationLink {
                    SafetyScoreView(vehicle: vehicle)
                } label: {
                    VehicleShortcutLabel("驾驶洞察", icon: "chart.bar.doc.horizontal", detail: "查看安全驾驶评分")
                }
                NavigationLink {
                    AutoCareView(vehicle: vehicle)
                } label: {
                    VehicleShortcutLabel("车辆诊断", icon: "stethoscope", detail: "查看系统自检结果")
                }
                if vehicle.account != nil {
                    NavigationLink {
                        NoticeCenterView(vehicle: vehicle)
                    } label: {
                        VehicleShortcutLabel("通知中心", icon: "bell", detail: "查看官方公告和紧急公告")
                    }
                }
            }
            .buttonStyle(DSPressStyle())
        }
    }

    private var vehicleSettings: some View {
        VehicleMenuGroup(title: "车辆设置") {
            if vehicle.bleFunc == "1" {
                KiaMiniProgramButton {
                    VehicleMenuRow("蓝牙钥匙管理", icon: "key.fill", detail: "微信 · KiaConnect 小程序", external: true)
                }
            }
            if vehicle.isChinaKia, let profile = vehicle.account?.cachedChinaProfile(for: vehicle),
               profile.individualWindowCount > 0 {
                NavigationLink {
                    ChinaWindowView(vehicle: vehicle, profile: profile)
                } label: {
                    VehicleMenuRow("分区车窗控制", icon: "car.side")
                }
            }
            NavigationLink {
                KiaCpwSettingsView(vehicle: vehicle)
            } label: {
                VehicleMenuRow("用户设定", icon: "slider.horizontal.3", detail: "车辆个性化设置")
            }
            if vehicle.isChinaKia {
                NavigationLink {
                    ProfileBackupView(vehicle: vehicle)
                } label: {
                    VehicleMenuRow("用户设定备份", icon: "icloud", detail: "创建备份或发送到本车")
                }
            }
            NavigationLink {
                NotificationSettingsView(vehicle: vehicle)
            } label: {
                VehicleMenuRow("提醒设置", icon: "bell.badge", detail: "推送与状态提醒")
            }
        }
    }

    private var connectedServices: some View {
        VehicleMenuGroup(title: "车联服务") {
            NavigationLink {
                FavoritePlacesView(vehicle: vehicle)
            } label: {
                VehicleMenuRow("收藏地址", icon: "star", detail: "百度地图与高德地图")
            }
            ForEach(KiaServiceQuery.allCases, id: \.rawValue) { service in
                NavigationLink {
                    ChinaServiceView(vehicle: vehicle, service: service)
                } label: {
                    VehicleMenuRow(service.rawValue, icon: serviceIcon(service))
                }
            }
        }
    }

    private func serviceIcon(_ service: KiaServiceQuery) -> String {
        switch service {
        case .monthly: "calendar"
        case .valet: "parkingsign.circle"
        case .notices: "megaphone"
        case .version: "map"
        case .alerts: "bell.badge"
        case .destination: "figure.walk"
        @unknown default: "car.circle"
        }
    }

    private var appServices: some View {
        VehicleMenuGroup(title: "应用与服务") {
            NavigationLink {
                SettingsView(embedded: true)
            } label: {
                VehicleMenuRow("设置", icon: "gearshape", detail: "账号、车辆、小组件与单位")
            }
            #if DEBUG
            if !simulated {
                NavigationLink {
                    APIDiagnosticsView(vehicle: vehicle)
                } label: {
                    VehicleMenuRow("API 诊断（只读）", icon: "stethoscope", detail: "Debug · 手动查询")
                }
            }
            #endif
        }
    }
}

struct ChinaServiceView: View {
    let vehicle: BBVehicle
    let service: KiaServiceQuery
    @Environment(\.modelContext) private var context
    @State private var page = 1
    @State private var month = Date()
    @State private var alternateMonth = false
    @State private var newCount = ""
    @State private var sections: [KiaServiceQuery.Section] = []
    @State private var message: String?
    @State private var request: UUID?
    @State private var loading = false

    var body: some View {
        DSPage {
            if service == .notices {
                Stepper("第 \(page) 页", value: $page, in: 1...Int.max)
                    .disabled(loading)
                    .onChange(of: page) { sections = []; message = nil }
            }
            if service == .monthly {
                Picker("月报来源", selection: $alternateMonth) {
                    Text("原厂月报").tag(false)
                    Text("兼容查询").tag(true)
                }
                .pickerStyle(.segmented)
                .disabled(loading)
                .onChange(of: alternateMonth) { sections = []; message = nil }
                DatePicker("报告月份（忽略日期）", selection: $month, in: ...Date(), displayedComponents: .date)
                    .environment(\.locale, ChinaDisplayTime.locale)
                    .environment(\.timeZone, ChinaDisplayTime.zone)
                    .disabled(loading)
                    .onChange(of: month) { sections = []; message = nil }
            }
            Button(loading ? "查询中…" : "查询") { request = UUID() }
                .buttonStyle(.glassProminent)
                .disabled(loading)
            if loading { ProgressView().accessibilityLabel("正在查询") }
            if let message { Text(message).foregroundStyle(DSColor.textSecondary) }
            ForEach(sections.indices, id: \.self) { index in
                let section = sections[index]
                DSCardSection(title: section.title) {
                    ForEach(section.rows.indices, id: \.self) { row in
                        DSInfoRow(section.rows[row].0, value: section.rows[row].1)
                    }
                    if let url = section.destination { Link("打开步行导航", destination: url) }
                }
            }
            if service == .alerts, let current = sections.first?.idleCount {
                DSCardSection(title: "怠速提醒") {
                    TextField("新的最大提醒次数", text: $newCount).keyboardType(.numberPad)
                    if let value = Int(newCount), value > 0, value != current {
                        ChinaConfirmButton(vehicle: vehicle, action: .idle(current, value),
                                           detail: "将最大提醒次数从 \(current) 次改为 \(value) 次。") {
                            newCount = ""
                            sections = []
                        }
                    }
                }
            }
            if !sections.isEmpty { KiaPageReadings(vehicle, .service(service)) }
        }
        .navigationTitle(service.rawValue)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: request) {
            guard let id = request else { return }
            loading = true
            defer { if request == id { loading = false; request = nil } }
            sections = []
            message = nil
            guard let account = vehicle.account else { message = "账号未就绪"; return }
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = ChinaDisplayTime.zone
            formatter.dateFormat = "yyyyMM"
            do {
                let result = try await account.queryChinaService(service, car: vehicle,
                    month: formatter.string(from: month), page: page, alternateMonth: alternateMonth, context: context)
                try Task.checkCancellation()
                sections = result
                if result.isEmpty { message = "未返回可识别的项目" }
            } catch is CancellationError {
                return
            } catch {
                message = error.localizedDescription
            }
        }
    }
}

private struct ProfileBackupView: View {
    let vehicle: BBVehicle
    @Environment(\.modelContext) private var context
    @State private var title = ""
    @State private var memo = ""
    @State private var backupDate: Date?
    @State private var backups: [KiaProfileBackup] = []
    @State private var selected: KiaProfileBackup?
    @State private var message: String?
    @State private var busy = false

    private enum Action { case read, create, send(KiaProfileBackup) }

    var body: some View {
        DSPage {
            DSCardSection(title: "新建备份") {
                TextField("备份名称", text: $title)
                TextField("备注（可选）", text: $memo)
                Button("创建备份") { Task { await perform(.create) } }
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if let backupDate {
                Text("上次获取 · " + ChinaDisplayTime.record(backupDate) + "，重新读取后可发送。").font(.caption).foregroundStyle(.secondary)
            }
            Button("读取本车备份") { Task { await perform(.read) } }
            if busy { ProgressView() }
            if let message { Text(message) }
            ForEach(backups) { backup in
                DSCardSection(title: backup.backupTitle) {
                    if let date = backup.regDate { Text(KiaPageDetails.date(date) ?? date) }
                    if let memo = backup.memo, !memo.isEmpty { Text(memo) }
                    Button("发送到本车") { selected = backup }.disabled(backupDate != nil)
                }
            }
        }
        .disabled(busy)
        .navigationTitle("用户设定备份")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: vehicle.regId) {
            guard let saved = vehicle.offlinePages.load("backups", as: [KiaProfileBackup].self) else { return }
            backups = saved.value
            backupDate = saved.date
        }
        .alert("发送备份到本车？", isPresented: Binding(get: { selected != nil },
            set: { if !$0 { selected = nil } }), presenting: selected) { item in
            Button("发送") { Task { await perform(.send(item)) } }
            Button("取消", role: .cancel) {}
        } message: { item in
            Text("应用「\(item.backupTitle)」可能覆盖当前车机设定。")
        }
    }

    private func perform(_ action: Action) async {
        guard !busy, let account = vehicle.account else { return }
        busy = true
        defer { busy = false }
        message = nil
        let id = vehicle.regId
        do {
            let (api, token) = try await account.profileSession(vin: vehicle.vin, modelContext: context)
            guard vehicle.isLive, id == vehicle.regId else { return }
            switch action {
            case .read:
                backups = try await api.profileBackups(vehicleId: id, accessToken: token)
                backupDate = nil
                vehicle.offlinePages.save(backups, as: "backups")
                if backups.isEmpty { message = "本车暂无备份" }
            case .create:
                try await api.submitBackup(vehicleId: id, accessToken: token, title: title, memo: memo, send: nil)
                title = ""
                memo = ""
                message = "服务端已受理创建请求，请读取列表核对。"
            case .send(let item):
                try await api.submitBackup(vehicleId: id, accessToken: token, title: item.backupTitle,
                                           memo: item.memo ?? "", send: item)
                message = "服务端已受理，尚未确认车机应用。"
            }
        } catch {
            message = error.localizedDescription
        }
    }
}

/// Cloud-only pages must not fetch on navigation, view reconstruction or resume.
private struct ManualCloudRead: ViewModifier {
    let title: String
    let restore: @MainActor () -> Bool
    let read: @MainActor () async -> Void
    @State private var checked = false
    @State private var loaded = false
    @State private var busy = false
    @State private var request: Task<Void, Never>?
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        Group {
            if !checked {
                Color.clear
            } else if loaded {
                content
            } else {
                ScrollView {
                    ContentUnavailableView {
                        Label(title, systemImage: "icloud")
                    } description: {
                        Text("点击刷新或下拉获取最新数据。")
                    } actions: {
                        if busy {
                            ProgressView("正在刷新…")
                        } else {
                            Button("刷新") { request = Task { await run() } }
                                .buttonStyle(.glassProminent)
                        }
                    }
                    .padding(.top, 64)
                }
                .refreshable { await run() }
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
            }
        }
        .onAppear {
            guard !checked else { return }
            loaded = restore()
            checked = true
        }
        .onDisappear { request?.cancel() }
        .onChange(of: phase) { _, value in
            if value == .background { request?.cancel() }
        }
    }

    @MainActor private func run() async {
        guard !busy, !loaded, phase == .active else { return }
        busy = true
        defer { busy = false }
        await read()
        if !Task.isCancelled { loaded = true }
    }
}

extension View {
    func manualCloudRead(_ title: String, restore: @escaping @MainActor () -> Bool = { false }, read: @escaping @MainActor () async -> Void) -> some View {
        modifier(ManualCloudRead(title: title, restore: restore, read: read))
    }
}

struct ChinaConfirmButton: View {
    let vehicle: BBVehicle
    let action: KiaExtraAction
    let detail: String
    var completed: () -> Void = {}
    @Environment(\.modelContext) private var context
    @State private var confirm = false
    @State private var busy = false
    @State private var message: String?

    var body: some View {
        Button(action.title) { confirm = true }
            .disabled(busy)
            .confirmationDialog(action.title, isPresented: $confirm, titleVisibility: .visible) {
                Button("确认发送") {
                    guard !busy else { return }
                    busy = true
                    let submitted = action
                    Task {
                        defer { busy = false }
                        guard let account = vehicle.account else { message = "账号未就绪"; return }
                        do {
                            message = try await account.applyChinaAction(submitted, car: vehicle, context: context)
                        } catch { message = error.localizedDescription }
                    }
                }
                Button("取消", role: .cancel) {}
            } message: { Text(vehicle.displayName + " · " + detail) }
            .alert("请求结果", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("知道了") { completed() }
            } message: { Text(message ?? "") }
        if busy { ProgressView() }
    }
}

private struct ChinaWindowView: View {
    let vehicle: BBVehicle
    let profile: VehicleProfile
    @State private var selected = Set<Int>()
    @State private var mode = 0
    private let labels = ["主驾", "副驾", "后排左侧", "后排右侧"]
    var body: some View {
        DSPage {
            DSCardSection(title: "选择车窗") {
                ForEach(0..<profile.individualWindowCount, id: \.self) { index in
                    Toggle(labels[index], isOn: Binding(get: { selected.contains(index) }, set: { on in
                        if on { selected.insert(index) } else { selected.remove(index) }
                    }))
                }
            }
            Picker("车窗操作", selection: $mode) {
                Text("关闭").tag(0)
                Text("打开").tag(1)
                if profile.remoteVentilationMode == 1 { Text("通风").tag(2) }
            }.pickerStyle(.segmented)
            if !selected.isEmpty {
                ChinaConfirmButton(vehicle: vehicle, action: .windows(selected.sorted(), mode),
                    detail: selected.sorted().map { labels[$0] }.joined(separator: "、") + "。请确认窗边无人并检查实际结果。")
            }
        }.navigationTitle("分区车窗控制")
    }
}

struct ChinaDestinationView: View {
    let vehicle: BBVehicle
    let name: String
    @State private var lat = ""
    @State private var lon = ""
    var body: some View {
        DSPage {
            DSCardSection(title: name) {
                Text("此兼容方式使用 HERE 坐标。请核对目的地，不要直接填入百度或高德偏移坐标。")
                TextField("纬度", text: $lat).keyboardType(.numbersAndPunctuation)
                TextField("经度", text: $lon).keyboardType(.numbersAndPunctuation)
            }
            if let x = Double(lat), let y = Double(lon), (-90...90).contains(x), (-180...180).contains(y),
               x != 0 || y != 0 {
                ChinaConfirmButton(vehicle: vehicle, action: .destination(name, x, y),
                    detail: "发送「\(name)」至本车，纬度 \(lat)，经度 \(lon)。请在车机核对落点。")
            }
        }.navigationTitle("发送目的地")
    }
}
