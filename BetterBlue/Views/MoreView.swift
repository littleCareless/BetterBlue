//
//  MoreView.swift
//  更多：功能聚合入口（中文）
//

import BetterBlueKit
import SwiftUI

struct MoreView: View {
    let vehicle: BBVehicle
    @Environment(\.modelContext) private var context

    private struct Entry: Identifiable {
        let id: String
        let title: String
        let subtitle: String?
        let icon: String
        let tint: Color
        let destination: AnyView
    }

    private var vehicleEntries: [Entry] {
        [
            Entry(
                id: "engine",
                title: "远程启动",
                subtitle: "启动/关闭引擎与空调",
                icon: "power",
                tint: DSColor.accent,
                destination: AnyView(EngineRemoteControlView(vehicle: vehicle))
            ),
            Entry(
                id: "climateset",
                title: "空调设定",
                subtitle: "本次远程启动的温度、除霜与时长",
                icon: "fan",
                tint: DSColor.textSecondary,
                destination: AnyView(ClimateSettingsSheet(vehicle: vehicle))
            ),
            Entry(
                id: "status",
                title: "车况",
                subtitle: "锁、门窗、胎压与续航",
                icon: "gauge.with.dots.needle.67percent",
                tint: DSColor.accent,
                destination: AnyView(VehicleStatusDetailView(vehicle: vehicle))
            ),
            Entry(
                id: "autocare",
                title: "车辆诊断",
                subtitle: "17 项系统自检",
                icon: "stethoscope",
                tint: DSColor.success,
                destination: AnyView(AutoCareView(vehicle: vehicle))
            ),
            Entry(
                id: "safety",
                title: "驾驶洞察",
                subtitle: "安全驾驶评分",
                icon: "chart.bar.doc.horizontal",
                tint: DSColor.textSecondary,
                destination: AnyView(SafetyScoreView(vehicle: vehicle))
            ),
            Entry(
                id: "userset",
                title: "用户设定",
                subtitle: "车辆个性化设置",
                icon: "slider.horizontal.3",
                tint: DSColor.textSecondary,
                destination: AnyView(KiaCpwSettingsView(vehicle: vehicle))
            ),
            Entry(
                id: "reservation",
                title: "预约启动",
                subtitle: "定时启动与温度",
                icon: "clock.badge.checkmark",
                tint: DSColor.textSecondary,
                destination: AnyView(EngineReservationView(vehicle: vehicle))
            ),
            Entry(
                id: "info",
                title: "车辆信息",
                subtitle: "车型、VIN 与账号",
                icon: "car.fill",
                tint: DSColor.textSecondary,
                destination: AnyView(VehicleInfoView(bbVehicle: vehicle))
            ),
            Entry(
                id: "trips",
                title: "行程与油耗",
                subtitle: "行程记录、油量与续航",
                icon: "road.lanes",
                tint: DSColor.textSecondary,
                destination: AnyView(ChinaTripView(vehicle: vehicle))
            ),
            Entry(
                id: "noti",
                title: "提醒设置",
                subtitle: "推送与状态提醒",
                icon: "bell.badge",
                tint: DSColor.textSecondary,
                destination: AnyView(NotificationSettingsView(vehicle: vehicle))
            ),
        ]
    }

    private var accountEntries: [Entry] {
        guard let account = vehicle.account else { return [] }
        var items: [Entry] = [
            Entry(
                id: "account",
                title: "账号与安全",
                subtitle: account.username,
                icon: "person.circle",
                tint: DSColor.textSecondary,
                destination: AnyView(AccountInfoView(account: account))
            ),
            Entry(
                id: "settings",
                title: "设置",
                subtitle: "单位、通知与调试",
                icon: "gearshape",
                tint: DSColor.textSecondary,
                destination: AnyView(SettingsView())
            ),
        ]
        items.append(Entry(
            id: "notices",
            title: "通知中心",
            subtitle: "官方公告与紧急公告",
            icon: "bell",
            tint: DSColor.textSecondary,
            destination: AnyView(NoticeCenterView(vehicle: vehicle))
        ))
        #if DEBUG
        items.append(Entry(
            id: "api-diagnostics",
            title: "API 诊断（只读）",
            subtitle: "Debug：白名单只读探针",
            icon: "stethoscope",
            tint: DSColor.textSecondary,
            destination: AnyView(APIDiagnosticsView(vehicle: vehicle))
        ))
        #endif
        return items
    }

    var body: some View {
        DSPage {
            section("车辆", entries: vehicleEntries)
            if vehicle.isChinaKia {
                if let profile = vehicle.account?.cachedChinaProfile(for: vehicle), profile.individualWindowCount > 0 {
                    NavigationLink("分区车窗控制") { ChinaWindowView(vehicle: vehicle, profile: profile) }
                }
                section("车联服务", entries: [
                    Entry(id: "places", title: "收藏地址", subtitle: "百度地图与高德地图",
                          icon: "star", tint: DSColor.accent,
                          destination: AnyView(FavoritePlacesView(vehicle: vehicle))),
                    Entry(id: "backup", title: "用户设定备份", subtitle: "创建备份或发送到本车",
                          icon: "icloud", tint: DSColor.accent,
                          destination: AnyView(ProfileBackupView(vehicle: vehicle)))
                ] + KiaServiceQuery.allCases.map { service in
                    Entry(id: service.rawValue, title: service.rawValue, subtitle: nil,
                          icon: "car.circle", tint: DSColor.accent,
                          destination: AnyView(ChinaServiceView(vehicle: vehicle, service: service)))
                })
            }
            if vehicle.isChinaKia, let quota = vehicle.account?.chinaAPI?.latestQuota {
                DSCardSection(title: "最近一次接口配额") {
                    DSInfoRow("服务", value: quota.host)
                    DSInfoRow("剩余次数", value: "\(quota.remaining) / \(quota.limit)")
                    DSInfoRow("记录时间", value: quota.observed.formatted())
                    if let reset = quota.reset { DSInfoRow("预计重置", value: reset.formatted()) }
                }
            }
            if vehicle.bleFunc == "1" {
                DSCardSection(title: "蓝牙钥匙") {
                    KiaMiniProgramButton {
                        DSRow(icon: "key.fill", iconTint: DSColor.accent,
                              title: "蓝牙钥匙管理", subtitle: "微信 · KiaConnect 小程序",
                              showsSeparator: false) {
                            Image(systemName: "arrow.up.forward.app")
                                .foregroundStyle(DSColor.textTertiary)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            if !accountEntries.isEmpty {
                section("账号", entries: accountEntries)
            }
        }
        .navigationTitle("更多")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func section(_ title: String, entries: [Entry]) -> some View {
        DSCardSection(title: title) {
            VStack(spacing: 0) {
                ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                    NavigationLink {
                        entry.destination
                    } label: {
                        DSRow(
                            icon: entry.icon,
                            iconTint: entry.tint,
                            title: entry.title,
                            subtitle: entry.subtitle,
                            showsSeparator: index < entries.count - 1
                        ) {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(DSColor.textTertiary)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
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
            Button("查询") { request = UUID() }
                .buttonStyle(.glassProminent)
                .disabled(loading)
            if loading { ProgressView() }
            if let message { Text(message).foregroundStyle(.secondary) }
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
                            ProgressView()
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
