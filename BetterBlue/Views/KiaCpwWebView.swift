import BetterBlueKit
import SwiftUI
import WebKit

struct KiaCpwSettingsView: View {
    let vehicle: BBVehicle
    @Environment(\.modelContext) private var context
    @State private var excluded: Set<String> = []
    @State private var snapshot: KiaCPWSettings?
    @State private var fetchedAt: Date?
    @State private var history: KiaCPWSettings.LocalHistory?
    @State private var draft: [String: String] = [:]
    @State private var loading = false
    @State private var saving = false
    @State private var showOfficialWeb = false
    @State private var mustRefresh = false
    @State private var status: String?
    @State private var statusIsError = false

    private let sections: [(title: String, keys: [String])] = [
        ("车门/行李箱 (智能钥匙)", [
            "setting.usm.doorTrunk.autoLock", "setting.usm.doorTrunk.autoUnlock",
            "setting.usm.doorTrunk.smartTrunkTailgate"
        ]),
        ("便利功能-迎宾后视镜 (智能钥匙)", [
            "setting.usm.welcomeMirrorLight.enableonDoorUnlock", "setting.usm.welcomeMirrorLight.enableonDriverApproach"
        ]),
        ("车门/行李箱 · 高级", [
            "setting.usm.doorTrunk.walkAwayLock", "setting.usm.doorTrunk.hornFeedback"
        ]),
        ("座椅/方向盘 · 高级", ["setting.usm.seatSteeringWheel"]),
        ("驾驶员辅助 · 高级", [
            "setting.usm.driverAssistance.SCCResponsiveness",
            "setting.usm.driverAssistance.drivingAssist.laneFollowingAssist",
            "setting.usm.driverAssistance.forwardSafety", "setting.usm.driverAssistance.blindSpotSafety"
        ])
    ]

    private var canUseSettings: Bool {
        vehicle.isLive && vehicle.account?.id == vehicle.accountId && vehicle.account?.canUseChinaServices == true
    }

    var body: some View {
        if canUseSettings {
            editor.id(vehicle.id)
        } else {
            ContentUnavailableView("用户设定不可用", systemImage: "slider.horizontal.3",
                                   description: Text("请在已绑定的起亚中国车辆中查看。"))
        }
    }

    private var editor: some View {
        DSList {
            if loading && snapshot == nil {
                Section { ProgressView("正在读取车辆设定…") }
            }
            if let status {
                Section {
                    Label(status, systemImage: statusIsError ? "exclamationmark.circle" : "checkmark.circle")
                        .font(.footnote)
                }
            }
            if snapshot == nil, let history {
                Section {
                    DisclosureGroup("本机历史设定（只读）") {
                        ForEach(history.rows.indices, id: \.self) { index in
                            let row = history.rows[index]
                            DSInfoRow(row.title, value: row.value)
                        }
                    }
                    Text("记录于\(ChinaDisplayTime.record(history.date))，原记录未标明账号和车辆。")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("刷新当前车辆设定") { Task { await load() } }.disabled(loading)
                }
            }
            if let snapshot {
                Section {
                    if let fetchedAt { DSInfoRow("上次获取", value: ChinaDisplayTime.record(fetchedAt)) }
                    DSInfoRow("同步状态", value: syncLabel(snapshot.syncState))
                    if let version = snapshot.metadataVersion { DSInfoRow("菜单版本", value: version) }
                }
                let visible = snapshot.rows.filter { !excluded.contains($0.key) && !$0.isNotApplicable }
                let byKey = Dictionary(uniqueKeysWithValues: visible.map { ($0.key, $0) })
                ForEach(sections.indices, id: \.self) { index in
                    let group = sections[index]
                    let rows = group.keys.compactMap { byKey[$0] }
                    if !rows.isEmpty {
                        Section(group.title) { ForEach(rows) { editorRow($0) } }
                    }
                }
                let known = Set(sections.flatMap(\.keys))
                let other = visible.filter { !known.contains($0.key) }
                if !other.isEmpty {
                    Section("其他设定") { ForEach(other) { editorRow($0) } }
                }
            }
            Section {
                Button {
                    showOfficialWeb = true
                } label: {
                    Label("打开官方网页版设定", systemImage: "safari")
                }
            } footer: {
                if snapshot?.usesNativeProfile == true {
                    Text("车辆设定 1.0.0")
                } else if let snapshot {
                    Text("车辆设定 \(snapshot.profileVersion ?? "未知") · 菜单 \(snapshot.metadataVersion ?? "未取得")")
                }
            }
            if let snapshot {
                let unavailable = snapshot.rows.filter {
                    excluded.contains($0.key) || $0.isNotApplicable
                }
                if !unavailable.isEmpty {
                    Section {
                        DisclosureGroup("本车不适用（\(unavailable.count) 项）") {
                            ForEach(unavailable) { row in
                                DSInfoRow(row.title == row.key ? "未命名设定" : row.title, value: "不适用")
                            }
                        }
                    }
                }
            }
        }
        .disabled(saving)
        .safeAreaInset(edge: .bottom) {
            if snapshot != nil {
                VStack(spacing: 6) {
                    Button {
                        Task { await save() }
                    } label: {
                        HStack(spacing: 8) {
                            if saving { ProgressView() }
                            Text(saving ? "正在提交…" : "向车辆传送")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
                    .disabled(draft.isEmpty || saving || loading || mustRefresh)
                    Text(mustRefresh ? "请下拉刷新后重新选择" : "先保存到云端，车机同步后生效")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                .padding(.horizontal, DSSpacing.md)
                .padding(.vertical, DSSpacing.xs)
                .background(DSColor.surface)
            }
        }
        .navigationTitle("用户设定")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load(forceProfile: true) }
        .manualCloudRead("用户设定", restore: restore) { await load() }
        .sheet(isPresented: $showOfficialWeb) {
            NavigationStack {
                OfficialCpwPage(vehicle: vehicle)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("完成") { showOfficialWeb = false }
                        }
                    }
            }
            .presentationDetents([.large])
        }
    }

    @ViewBuilder
    private func editorRow(_ row: KiaCPWSettings.Row) -> some View {
        let value = draft[row.key] ?? row.rawValue
        let choices = editableChoices(row)
        let off = choices.first { ["关闭", "关", "off", "disabled"].contains($0.title?.lowercased() ?? "") }
        let active = choices.filter { $0.code != off?.code }
        VStack(alignment: .leading, spacing: 8) {
            if row.isNotApplicable {
                HStack {
                    rowTitle(row)
                    Spacer()
                    Text("不适用").foregroundStyle(.secondary)
                }
            } else if let off, let first = active.first, choices.contains(where: { $0.code == value }) {
                Toggle(isOn: Binding(get: { value != off.code }, set: { on in
                    let prior = active.first { $0.code == row.rawValue }?.code
                    select(on ? (prior ?? first.code) : off.code, for: row)
                })) {
                    rowTitle(row)
                }
                if value != off.code && active.count > 1 {
                    optionsPicker(active, value: value, row: row)
                }
            } else if !choices.isEmpty {
                rowTitle(row)
                optionsPicker(choices, value: value, row: row)
                if !choices.contains(where: { $0.code == value }) {
                    Text("车辆返回的设定暂时无法识别")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            } else {
                HStack {
                    rowTitle(row)
                    Spacer()
                    Text(row.label ?? "含义待确认").foregroundStyle(.secondary)
                }
                Text(row.matchesDefinition ? "当前菜单没有可选值" : "当前菜单没有此项定义")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
        .disabled(mustRefresh || loading || (snapshot?.usesNativeProfile == true && row.key == KiaCPWSettings.mirrorApproach && !mirrorEnabled))
    }

    private var mirrorEnabled: Bool {
        let key = KiaCPWSettings.mirrorUnlock
        return (draft[key] ?? snapshot?.rows.first { $0.key == key }?.rawValue) == "1"
    }

    private func editableChoices(_ row: KiaCPWSettings.Row) -> [KiaCPWSettings.Row.Option] {
        guard !row.isNotApplicable else { return [] }
        return row.options.filter { option in
            option.title != nil && row.options.filter { $0.code == option.code }.count == 1
        }
    }

    private func syncLabel(_ state: KiaCPWSettings.SyncState) -> String {
        switch state {
        case .synced: "已同步"
        case .pendingApply: "待车辆同步"
        case .neverApplied: "无同步记录"
        }
    }

    private func rowTitle(_ row: KiaCPWSettings.Row) -> some View {
        HStack(spacing: 6) {
            let title = row.title == row.key ? "未命名设定" : row.title
            Label(title, systemImage: DSInfoRow.icon(for: title))
            if row.pending {
                Text("待应用")
                    .font(.caption2)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(.orange.opacity(0.15), in: Capsule())
                    .foregroundStyle(.orange)
            }
        }
    }

    private func optionsPicker(_ choices: [KiaCPWSettings.Row.Option], value: String,
                               row: KiaCPWSettings.Row) -> some View {
        Picker("档位", selection: Binding(get: { value }, set: { select($0, for: row) })) {
            if !choices.contains(where: { $0.code == value }) {
                Text("原值").tag(value)
            }
            ForEach(choices, id: \.code) { option in
                Text(option.title ?? option.code).tag(option.code)
            }
        }
        .pickerStyle(.segmented)
        .accessibilityLabel(row.title + "档位")
    }

    private func select(_ value: String, for row: KiaCPWSettings.Row) {
        draft[row.key] = value == row.rawValue ? nil : value
        if let snapshot, snapshot.usesNativeProfile, row.key == KiaCPWSettings.mirrorUnlock, value == "0",
           !excluded.contains(KiaCPWSettings.mirrorApproach),
           let approach = snapshot.rows.first(where: { $0.key == KiaCPWSettings.mirrorApproach }),
           !approach.options.isEmpty {
            draft[approach.key] = approach.rawValue == "0" ? nil : "0"
        }
    }

    private func restore() -> Bool {
        guard canUseSettings else { return false }
        if let cached = vehicle.offlinePages.load("cpw", as: KiaCPWSettings.self),
           !cached.value.rows.isEmpty {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-AuditPassiveReads") { NSLog("[K5Cache] restored scoped settings") }
            #endif
            snapshot = cached.value
            fetchedAt = cached.date
            excluded = vehicle.account?.cachedChinaProfile(for: vehicle)?.excludedCPWKeys ?? []
            loading = false
            return true
        }
        // An unscoped export cannot identify the car it came from.
        if vehicle.isK5, let data = vehicle.offlinePages.load("cpw-report", as: Data.self)?.value,
           let old = KiaCPWSettings.LocalHistory(data: data) {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-AuditPassiveReads") { NSLog("[K5Cache] historical rows %d", old.rows.count) }
            #endif
            history = old
            loading = false
            return true
        }
        return false
    }

    private func persist(_ value: KiaCPWSettings) {
        let date = Date()
        fetchedAt = date
        if !vehicle.offlinePages.save(value, as: "cpw", date: date) {
            status = "已获取设定，但未能保存到本机"
            statusIsError = true
        }
    }

    private func load(forceProfile: Bool = false) async {
        guard canUseSettings, !saving, !loading else { return }
        loading = true
        defer { loading = false }
        guard let account = vehicle.account else {
            status = "账号未就绪"; statusIsError = true
            return
        }
        do {
            let result = try await account.readCPWSettings(vehicleId: vehicle.regId)
            guard !result.rows.isEmpty else { throw KiaCPWSettings.Failure.missingProfile }
            if result.metadataUnavailable, !result.usesNativeProfile, snapshot?.metadataUnavailable == false {
                throw KiaCPWSettings.Failure.invalidResponse
            }
            let profile = try? await account.fetchChinaVehicleProfile(vin: vehicle.vin, modelContext: context, force: forceProfile)
            try Task.checkCancellation()
            if let profile = profile ?? account.cachedChinaProfile(for: vehicle) { excluded = profile.excludedCPWKeys }
            snapshot = result
            VehicleMirrorPreferences.shared.observe(result, vehicleID: vehicle.regId)
            draft = [:]
            mustRefresh = false
            statusIsError = result.metadataUnavailable && !result.usesNativeProfile
            status = statusIsError ? "菜单暂不可用，已显示原始代码" : nil
            persist(result)
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("k5-cpw-native-check") {
                saveCheckReport(result)
            }
            #endif
        } catch is CancellationError {
            return
        } catch {
            status = error.localizedDescription
            statusIsError = true
        }
    }

    private func save() async {
        guard canUseSettings, !saving, !draft.isEmpty, !mustRefresh, let snapshot, let account = vehicle.account else { return }
        saving = true
        defer { saving = false }
        do {
            let saved = try await account.updateCPWSettings(vehicleId: vehicle.regId, baseline: snapshot, changes: draft)
            self.snapshot = saved
            VehicleMirrorPreferences.shared.observe(saved, vehicleID: vehicle.regId)
            draft = [:]
            status = "设置已提交，将在车辆下次启动时同步"
            statusIsError = false
            persist(saved)
        } catch is CancellationError {
            status = "已取消，设定未发送"
            statusIsError = false
        } catch let error as RemoteControlAuth.Failure {
            status = error.localizedDescription
            statusIsError = true
        } catch {
            mustRefresh = true
            status = error.localizedDescription
            statusIsError = true
        }
    }

    #if DEBUG
    private func saveCheckReport(_ settings: KiaCPWSettings) {
        let rows: [[String: Any]] = settings.rows.map { row in
            var value: [String: Any] = [
                "key": row.key, "title": row.title, "matched": row.matchesDefinition,
                "pending": row.pending, "optionCount": row.options.count,
                "editable": !editableChoices(row).isEmpty, "isNotApplicable": row.isNotApplicable
            ]
            if Int(row.rawValue) != nil { value["code"] = row.rawValue }
            value["label"] = row.label
            return value
        }
        let report: [String: Any] = [
            "capturedAt": ISO8601DateFormatter().string(from: Date()),
            "profileVersion": settings.profileVersion ?? "",
            "metadataVersion": settings.metadataVersion ?? "",
            "metadataUnavailable": settings.metadataUnavailable,
            "syncState": settings.syncState.rawValue,
            "rows": rows
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) else { return }
        vehicle.offlinePages.save(data, as: "cpw-report")
        try? data.write(to: URL.documentsDirectory.appendingPathComponent("k5-cpw-native-check.json"), options: .atomic)
    }
    #endif
}

// MARK: - 官方网页版（该车可能因版本不兼容而空白）

private struct OfficialCpwPage: View {
    let vehicle: BBVehicle
    @State private var url: URL?
    @State private var loading = true

    var body: some View {
        Group {
            if let url {
                CpwRepresentable(url: url, onLoading: { loading = $0 })
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView("正在准备…")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle("官方设定页")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard let account = vehicle.account,
                  let token = await account.webTokenForCPW(vehicleId: vehicle.regId) else { return }
            var c = URLComponents(string: "https://prd.cn-ccapi.kia.com/web/v1/cpw/login")!
            c.queryItems = [
                URLQueryItem(name: "vehicleId", value: vehicle.regId),
                URLQueryItem(name: "token", value: token),
                URLQueryItem(name: "lang", value: "zh"),
            ]
            url = c.url
        }
    }
}

private struct CpwRepresentable: UIViewRepresentable {
    let url: URL
    let onLoading: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onLoading: onLoading) }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()
        let wv = WKWebView(frame: .zero, configuration: cfg)
        wv.navigationDelegate = context.coordinator
        wv.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        wv.translatesAutoresizingMaskIntoConstraints = true
        wv.load(URLRequest(url: url))
        return wv
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        uiView.frame = uiView.superview?.bounds ?? uiView.frame
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        private let navigationLog = WebNavigationLog()
        func webView(_ web: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            navigationLog.begin(action)
            return .allow
        }
        func webView(_ web: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
            if response.isForMainFrame {
                navigationLog.finish(status: (response.response as? HTTPURLResponse)?.statusCode)
            }
            return .allow
        }

        func webView(_ web: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            navigationLog.finish(failure: "网页加载失败")
            onLoading(false)
        }

        let onLoading: (Bool) -> Void
        init(onLoading: @escaping (Bool) -> Void) { self.onLoading = onLoading }
        func webView(_ w: WKWebView, didStartProvisionalNavigation n: WKNavigation!) { onLoading(true) }
        func webView(_ w: WKWebView, didFinish n: WKNavigation!) { onLoading(false) }
        func webView(_ w: WKWebView, didFail n: WKNavigation!, withError e: Error) { onLoading(false) }
    }
}
