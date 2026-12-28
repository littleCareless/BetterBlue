import BetterBlueKit
import Charts
import SwiftUI
import UniformTypeIdentifiers

/// Shows only the phone's existing snapshot. Neither opening the sheet nor
/// selecting a file asks for an API session, a vehicle refresh or a command.
struct K5BatteryCard: View {
    let vehicle: BBVehicle
    @State private var presented = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        TimelineView(.everyMinute) { context in
            let snapshot = AuxiliaryBatterySnapshot(vehicle, now: context.date)
            Button { presented = true } label: {
                DSCard(padding: DSSpacing.md) {
                    let layout = typeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: DSSpacing.xs))
                        : AnyLayout(HStackLayout(spacing: DSSpacing.sm))
                    layout {
                        HStack(alignment: .top, spacing: DSSpacing.xs) {
                            if typeSize < .accessibility3 {
                                Image(systemName: snapshot.protected ? "exclamationmark.triangle" : "batteryblock")
                                    .font(.title3)
                                    .foregroundStyle(snapshot.protected ? DSColor.warning : DSColor.textPrimary)
                                    .fixedSize()
                                    .accessibilityHidden(true)
                            }
                            VStack(alignment: .leading, spacing: 5) {
                                Text("12 V 蓄电池").font(.subheadline.weight(.medium))
                                Text(snapshot.protected ? "近期触发放电保护" : snapshot.source)
                                    .font(.caption)
                                    .foregroundStyle(snapshot.protected ? DSColor.warning : DSColor.textSecondary)
                            }
                            .fixedSize(horizontal: false, vertical: true)
                        }
                        if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                        HStack(spacing: 8) {
                            Text(snapshot.shortValue)
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(DSColor.textSecondary)
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                                .foregroundStyle(DSColor.textTertiary)
                        }
                    }
                    .foregroundStyle(DSColor.textPrimary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(DSPressStyle())
            .accessibilityHint("查看上报时间、蓄电池读数和本地车机报告")
        }
        .sheet(isPresented: $presented) {
            K5InspectionView(vehicle: vehicle)
        }
    }
}

private struct AuxiliaryBatterySnapshot {
    let protected: Bool
    let source: String
    let shortValue: String
    let headline: String
    let rawSOC: UInt8?
    let battery: KiaAuxiliaryBattery?
    let simulated: Bool

    @MainActor init(_ vehicle: BBVehicle, now: Date) {
        let fake = vehicle.account?.isSimulatedAccount == true
        let china = vehicle.isChinaKia && !fake
        simulated = fake
        protected = china && KiaChinaAPIClient.isBatteryProtected(accountId: vehicle.accountId, now: now)
        battery = china ? vehicle.cabinStatus?.kiaBattery : nil
        rawSOC = china ? vehicle.cabinStatus?.kiaRawSOC : nil
        if china {
            let time = vehicle.syncDate.map { ChinaDisplayTime.compact($0, now: now) }
            source = time.map { "上报 " + $0 } ?? "上报时间未知"
            headline = "SOC 原值"
            shortValue = rawSOC.map { "SOC 原值 \($0)" } ?? "未上报 SOC"
        } else {
            source = fake ? "本地模拟 · 车机报告" : "上次记录"
            headline = fake ? "模拟电量" : "上次电量"
            if let level = vehicle.battery12V, (0...100).contains(level) {
                shortValue = "\(level)%"
            } else {
                shortValue = "暂无记录"
            }
        }
    }
}

struct K5InspectionView: View {
    let vehicle: BBVehicle
    @Environment(\.dismiss) private var dismiss
    @State private var importing = false
    @State private var pendingFile: URL?
    @State private var report: K5Inspection?
    @State private var reportRevision = 0
    @State private var importError: String?
    @State private var expandedCodes = false
    @State private var includeMissing = false
    @State private var query = ""
    @State private var selectedGroup: K5Inspection.Group?

    var body: some View {
        NavigationStack {
            PersistentModelGuard(model: vehicle) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: DSSpacing.md) {
                        TimelineView(.everyMinute) { time in
                            batterySection(AuxiliaryBatterySnapshot(vehicle, now: time.date))
                        }
                        importSection
                        if let report { reportSection(report) }
                    }
                    .padding(.horizontal, DSSpacing.pageMargin)
                    .padding(.vertical, DSSpacing.md)
                }
                .background(DSColor.canvas)
                .navigationTitle("蓄电池与车机")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") { dismiss() }
                    }
                }
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json, .plainText]) { result in
            switch result {
            case .success(let url):
                importError = nil
                pendingFile = url
            case .failure(let error):
                if (error as? CocoaError)?.code != .userCancelled {
                    importError = "无法打开文件，请检查读取权限。"
                }
            }
        }
        .task(id: pendingFile) {
            guard let url = pendingFile else { return }
            defer { if !Task.isCancelled { pendingFile = nil } }
            do {
                let parsed = try await Task.detached(priority: .userInitiated) {
                    try Self.loadReport(url)
                }.value
                try Task.checkCancellation()
                clearReport()
                report = parsed
                reportRevision += 1
                includeMissing = parsed.isSelfCheck || !parsed.readings.contains(where: \.hasValue)
                let climate = parsed.climateStages.isEmpty ? "" : "，\(parsed.climateStages.count) 次空调采样"
                UIAccessibility.post(notification: .announcement, argument: "已读取 \(parsed.readings.count) 项车机记录" + climate)
            } catch {
                guard !Task.isCancelled else { return }
                importError = (error as? K5Inspection.Issue)?.errorDescription ?? "读取失败，请确认文件已下载且可以打开。"
            }
        }
    }

    nonisolated private static func loadReport(_ url: URL) throws -> K5Inspection {
        guard url.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let attributes = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard attributes.isRegularFile == true else { throw CocoaError(.fileReadUnsupportedScheme) }
        if let size = attributes.fileSize, size > K5Inspection.maximumBytes { throw K5Inspection.Issue.fileSize }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let data = try file.read(upToCount: K5Inspection.maximumBytes + 1) ?? Data()
        return try K5Inspection(data: data)
    }

    private func batterySection(_ snapshot: AuxiliaryBatterySnapshot) -> some View {
        DSCard(padding: DSSpacing.md) {
            VStack(alignment: .leading, spacing: DSSpacing.sm) {
                Label("12 V 蓄电池", systemImage: "batteryblock")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Text(snapshot.headline).font(.subheadline).foregroundStyle(DSColor.textSecondary)
                Text(vehicle.isChinaKia && !snapshot.simulated ? (snapshot.rawSOC.map(String.init) ?? "—") : snapshot.shortValue)
                    .font(.largeTitle.weight(.medium).monospacedDigit())
                    .contentTransition(.numericText())
                if vehicle.isChinaKia && !snapshot.simulated {
                    if let date = vehicle.syncDate {
                        Text("车辆上报 " + ChinaDisplayTime.record(date, seconds: true))
                            .font(.caption).foregroundStyle(DSColor.textSecondary)
                    } else {
                        Text("车辆上报时间未知").font(.caption).foregroundStyle(DSColor.textSecondary)
                    }
                    if let date = vehicle.lastSuccessfulStatusFetch {
                        Text("手机获取 " + ChinaDisplayTime.record(date, seconds: true))
                            .font(.caption).foregroundStyle(DSColor.textSecondary)
                    }
                    if snapshot.protected {
                        Label("该账号近期收到放电保护提示（4007）。请暂停远程操作，避免连续重试。", systemImage: "exclamationmark.triangle")
                            .font(.subheadline).foregroundStyle(DSColor.warning)
                    }
                    Text(snapshot.rawSOC == nil
                         ? "上次记录没有可用的 SOC。打开此页不会向车辆发起查询。"
                         : "凯酷上报的 SOC 没有已确认的百分比换算。12 V 是蓄电池规格，实际电压和健康度未知。")
                        .font(.footnote).foregroundStyle(DSColor.textSecondary)
                    if let battery = snapshot.battery { rawCodes(battery) }
                } else if snapshot.simulated {
                    Text("本地模拟值，仅用于体验界面。不会读取实车或发送控制指令。")
                        .font(.footnote).foregroundStyle(DSColor.textSecondary)
                } else {
                    Text(snapshot.source).font(.footnote).foregroundStyle(DSColor.textSecondary)
                }
            }
            .foregroundStyle(DSColor.textPrimary)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private func rawCodes(_ battery: KiaAuxiliaryBattery) -> some View {
        let values: [(String, Int?)] = [("蓄电池状态", battery.batState),
                                        ("自动断电模式", battery.powerAutoCutMode),
                                        ("SJB 配电盒模式", battery.sjbDeliveryMode),
                                        ("电量告警参考值", battery.batWarning),
                                        ("电量提醒参考值", battery.batAlert)]
        if values.contains(where: { $0.1 != nil }) {
            Divider()
            DisclosureGroup(isExpanded: $expandedCodes) {
                ForEach(values.indices, id: \.self) { index in
                    if let code = values[index].1 {
                        LabeledContent(values[index].0, value: String(code))
                            .font(.subheadline.monospacedDigit()).padding(.vertical, 6)
                    }
                }
                Text("这些是原厂状态码，不能据此判断电量或是否已触发放电保护。")
                    .font(.footnote).foregroundStyle(DSColor.textSecondary)
            } label: {
                Text("其他上报原值").font(.subheadline.weight(.medium)).frame(minHeight: 44)
            }
        }
    }

    private var importSection: some View {
        DSCard(padding: DSSpacing.md) {
            VStack(alignment: .leading, spacing: DSSpacing.sm) {
                Label("本地车机报告", systemImage: "doc.text.magnifyingglass")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                NavigationLink {
                    InspectionParameterGuide(initialSearch: query)
                } label: {
                    DSInfoRow("参数说明", isLink: true, value: "无需导入文件", symbol: "book.closed")
                }
                .buttonStyle(DSPressStyle())
                .accessibilityHint("按名称、区域或编号查阅车机参数和蓄电池字段")
                Divider()
                Text("适用于凯酷 T3113C（230717）。在凯酷桌面打开「整车设置 → 常用 → 车辆状态」或「设置 → 按键助手 → 车辆诊断中心」。小屏可在「更多」里找到「导出」。")
                    .font(.footnote)
                    .foregroundStyle(DSColor.textSecondary)
                Label("JSON · 凯酷桌面 0.4.0 自检，或 HKCar Inspector 0.4.0 至 0.7.0 已停止采集的报告，最大 16 MB。", systemImage: "doc.text")
                    .font(.footnote)
                Label("TXT · 凯酷桌面只读诊断，最大 1 MB。仅读取快照。", systemImage: "doc.plaintext")
                    .font(.footnote)
                Text("只在此页查看历史样本。文件不会上传，关闭后清除，不与当前车辆绑定。")
                    .font(.footnote)
                    .foregroundStyle(DSColor.textSecondary)
                if let importError {
                    Label(importError, systemImage: "exclamationmark.circle")
                        .foregroundStyle(DSColor.danger)
                        .font(.subheadline)
                    if report != nil {
                        Text("下方仍显示上一份报告。").font(.footnote)
                    }
                }
                DSPrimaryButton(report == nil ? "选择车机报告" : "更换报告", systemImage: "folder",
                                isBusy: pendingFile != nil) {
                    importing = true
                }
                if report != nil {
                    Button("清除此页记录", role: .destructive) { clearReport() }
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .disabled(pendingFile != nil)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func clearReport() {
        report = nil
        query = ""
        selectedGroup = nil
        includeMissing = false
        importError = nil
    }

    @ViewBuilder private func reportSection(_ report: K5Inspection) -> some View {
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let groups = K5Inspection.Group.allCases.filter { group in
            (group == .climate && !report.climateStages.isEmpty) || report.readings.contains { $0.group == group }
        }
        let stages = (selectedGroup == nil || selectedGroup == .climate) ? report.climateStages.filter { stage in
            stage.observations.contains { $0.matches(search: search, includeMissing: includeMissing) }
        } : []
        let matches = report.readings.filter { row in
            (includeMissing || row.quality != .missing) && (selectedGroup == nil || row.group == selectedGroup)
                && (search.isEmpty || row.title.localizedCaseInsensitiveContains(search) || row.id.localizedCaseInsensitiveContains(search))
        }
        DSCard(padding: DSSpacing.md) {
            VStack(alignment: .leading, spacing: DSSpacing.sm) {
                Text(report.title).font(.headline).accessibilityAddTraits(.isHeader)
                if let exported = report.exportedAt {
                    Text("导出于 " + exported.formatted(date: .abbreviated, time: .standard))
                        .font(.caption).foregroundStyle(DSColor.textSecondary)
                }
                if let notice = report.recoveryNotice {
                    Label(notice, systemImage: "clock.arrow.circlepath")
                        .font(.footnote).foregroundStyle(DSColor.warning)
                }
                if report.isSelfCheck {
                    Text("仅展示车机自检结果。「已检查」表示模块完成检查，不能据此判断车辆健康或远控权限。")
                        .font(.footnote).foregroundStyle(DSColor.textSecondary)
                } else if !report.readings.isEmpty {
                    InspectionSummary(readings: report.readings)
                }
                if let first = report.climateStages.first {
                    let kind = first.isHistoricalOnly ? "仅展示历史记录" : "可按分区查看变化"
                    Text("空调分区采样 \(report.climateStages.count) 次 · \(kind)")
                        .font(.footnote).foregroundStyle(DSColor.textSecondary)
                }
                if let quality = report.captureQuality {
                    InspectionCaptureQuality(quality: quality).id(reportRevision)
                    Divider()
                }
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(DSColor.textSecondary)
                    TextField("搜索名称或属性编号", text: $query)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if !query.isEmpty {
                        Button { query = "" } label: {
                            Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                        }.accessibilityLabel("清空搜索")
                    }
                }
                .padding(.horizontal, DSSpacing.sm)
                .frame(minHeight: 44)
                .background(DSColor.surfaceElevated, in: .rect(cornerRadius: DSRadius.inset))
                if groups.count > 1 {
                    Picker("报告分类", selection: $selectedGroup) {
                        Text("全部分类").tag(K5Inspection.Group?.none)
                        ForEach(groups, id: \.self) { group in Text(group.rawValue).tag(Optional(group)) }
                    }
                    .pickerStyle(.menu)
                    .frame(minHeight: 44)
                }
                if report.readings.contains(where: { $0.quality == .missing }) ||
                    report.climateStages.contains(where: { $0.observations.contains(where: \.missingValue) }) {
                    Toggle("包含未取得的项目", isOn: $includeMissing)
                        .font(.subheadline).frame(minHeight: 44)
                }
            }
        }
        if !stages.isEmpty {
            InspectionClimateHistory(stages: stages, search: search, includeMissing: includeMissing)
                .id(reportRevision)
        } else if matches.isEmpty {
            ContentUnavailableView {
                Label("没有匹配的记录", systemImage: "magnifyingglass")
            } actions: {
                Button("查看全部记录") {
                    selectedGroup = nil
                    query = ""
                    includeMissing = true
                }.frame(minHeight: 44)
            }
        }
        ForEach(groups, id: \.self) { group in
            let rows = matches.filter { $0.group == group }
            if !rows.isEmpty {
                DSCardSection(title: group.rawValue) {
                    ForEach(rows) { row in
                        VStack(alignment: .leading, spacing: 5) {
                            LabeledContent(row.title, value: row.value)
                                .font(.subheadline.weight(.medium))
                            if row.quality == .invalid {
                                Label(row.note, systemImage: "exclamationmark.triangle")
                                    .font(.caption).foregroundStyle(DSColor.warning)
                            } else if !row.note.isEmpty {
                                Text(row.note).font(.caption).foregroundStyle(DSColor.textSecondary)
                            }
                            Text(row.id).font(.caption2.monospaced()).foregroundStyle(DSColor.textTertiary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, DSSpacing.sm)
                        .accessibilityElement(children: .combine)
                        if !row.temperatureSamples.isEmpty {
                            InspectionTemperatureChart(title: row.title, samples: row.temperatureSamples)
                                .id(row.temperatureSamples)
                        }
                        if row.id != rows.last?.id { Divider() }
                    }
                }
            }
        }
    }
}

private struct InspectionSummary: View {
    let readings: [K5Inspection.Reading]

    var body: some View {
        let valid = readings.filter { $0.quality == .interpreted }.count
        let raw = readings.filter { $0.quality == .raw }.count
        let invalid = readings.filter { $0.quality == .invalid }.count
        let missing = readings.count - valid - raw - invalid
        Text("全部记录 · 已解读 \(valid) 项 · 仅原值 \(raw) 项 · 异常码 \(invalid) 项 · 未取得 \(missing) 项")
            .font(.footnote.monospacedDigit())
            .foregroundStyle(DSColor.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct InspectionCaptureQuality: View {
    let quality: K5Inspection.CaptureQuality

    var body: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: DSSpacing.xs) {
                count("目标属性", quality.targets)
                count("有返回的属性", quality.returnedIDs)
                count("有区域被拒的属性", quality.deniedIDs)
                count("收到回调（含错误）", quality.callbackArrivals)
                count("已采纳的回调", quality.callbacksApplied)
                count("已舍弃的旧回调", quality.callbacksRejectedOlder)
                count("断开连接次数", quality.disconnects)
                count("未纳入统计的回调", quality.droppedEvents)
                count("无效、重复或回退的时间戳", quality.timestampAnomalies)
                Text("按整次采集统计。属性按编号去重，不同区域可能分别返回或被拒。时间戳异常只说明采样情况，不能据此判断车辆故障。")
                    .font(.caption).foregroundStyle(DSColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } label: {
            Label("采集质量", systemImage: "waveform.path.ecg")
                .font(.subheadline.weight(.medium)).frame(minHeight: 44)
        }
    }

    @ViewBuilder private func count(_ name: String, _ value: Int?) -> some View {
        if let value {
            LabeledContent(name, value: value.formatted())
                .font(.subheadline.monospacedDigit())
                .accessibilityElement(children: .combine)
        }
    }
}

/// Deliberately accepts neither a vehicle nor a report. Searching this guide
/// cannot initiate collection or attach a file to an account.
private struct InspectionParameterGuide: View {
    @State private var query: String
    @State private var group: K5Inspection.Group?
    @State private var showsDefinitions = false

    init(initialSearch: String) {
        _query = State(initialValue: initialSearch)
    }

    var body: some View {
        let catalog = K5Inspection.headUnitParameters
        let groups = K5Inspection.Group.allCases.filter { category in catalog.contains { $0.group == category } }
        let local = catalog.filter(matches)
        let cloud = K5Inspection.batteryParameters.filter(matches)
        let definitions = K5Inspection.batterySignalDefinitions.filter(matches)
        let searching = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        List {
            Section {
                Picker("分类", selection: $group) {
                    Text("全部分类").tag(K5Inspection.Group?.none)
                    ForEach(groups, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
                }
                .pickerStyle(.menu)
                .frame(minHeight: 44)
            } header: {
                Text("凯酷 T3113C · 230717")
            } footer: {
                Text("可查 \(catalog.count) 项车机参数、云端电池字段和原厂信号。轻点查看含义和示例。这里不会读取车辆。")
            }
            .listRowBackground(DSColor.surface)
            if local.isEmpty && cloud.isEmpty && definitions.isEmpty {
                ContentUnavailableView {
                    Label("没有匹配的参数", systemImage: "magnifyingglass")
                } description: {
                    Text("可试试「主驾」「SOC」或属性编号。")
                } actions: {
                    Button("显示全部参数") {
                        group = nil
                        query = ""
                    }
                    .frame(minHeight: 44)
                }
                .listRowBackground(Color.clear)
            }
            if !cloud.isEmpty { section("起亚云端 · 12 V 蓄电池", entries: cloud) }
            if !definitions.isEmpty {
                Section {
                    if searching {
                        entries(definitions)
                    } else {
                        DisclosureGroup(isExpanded: $showsDefinitions) {
                            entries(definitions)
                        } label: {
                            Label("电池信号释义（\(definitions.count)）", systemImage: "book.closed")
                                .frame(minHeight: 44)
                        }
                    }
                } header: {
                    Text("原厂信号 · 仅供查阅")
                } footer: {
                    Text("这些信号在原厂表中没有对应的车机属性。报告无法读取它们，也不能用它们换算云端 SOC。")
                }
                .listRowBackground(DSColor.surface)
            }
            ForEach(groups, id: \.self) { category in
                let rows = local.filter { $0.group == category }
                if !rows.isEmpty { section("车机 · " + category.rawValue, entries: rows) }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(DSColor.canvas)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("参数说明")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: "名称、编号或区域")
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
    }

    private func matches(_ parameter: K5Inspection.Parameter) -> Bool {
        (group == nil || parameter.group == group) && parameter.matches(query)
    }

    private func section(_ title: String, entries: [K5Inspection.Parameter]) -> some View {
        Section(title) { self.entries(entries) }
            .listRowBackground(DSColor.surface)
    }

    private func entries(_ fields: [K5Inspection.Parameter]) -> some View {
        ForEach(fields) { entry in
            DisclosureGroup {
                VStack(alignment: .leading, spacing: DSSpacing.xs) {
                    if let evidence = entry.evidence {
                        Text(evidence.rawValue)
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(evidence == .documented ? DSColor.textSecondary : DSColor.warning)
                    }
                    Text(entry.explanation).font(.subheadline)
                    Text(entry.format).foregroundStyle(DSColor.textSecondary)
                    Text(entry.decimalID.map { "十进制 " + $0 } ?? entry.id)
                        .font(.footnote.monospaced()).textSelection(.enabled)
                    if !entry.areas.isEmpty {
                        Text(entry.areas.joined(separator: " · ")).foregroundStyle(DSColor.textSecondary)
                    }
                    if !entry.examples.isEmpty {
                        Text("报告编码示例").font(.footnote.weight(.medium)).accessibilityAddTraits(.isHeader)
                        ForEach(entry.examples, id: \.self) { Text($0).monospacedDigit() }
                    }
                }
                .font(.footnote)
                .foregroundStyle(DSColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, DSSpacing.xs)
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.title).font(.subheadline.weight(.medium)).foregroundStyle(DSColor.textPrimary)
                    Text(entry.id.split(separator: ".").last.map(String.init) ?? entry.id)
                        .font(.caption.monospaced()).foregroundStyle(DSColor.textSecondary)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
                .accessibilityElement(children: .combine)
            }
        }
    }
}

private extension K5Inspection.ClimateObservation {
    var missingValue: Bool { comparison == .unavailable && interpretationNote == nil }

    func matches(search: String, includeMissing: Bool) -> Bool {
        (includeMissing || !missingValue) &&
            (search.isEmpty || title.localizedCaseInsensitiveContains(search) || id.localizedCaseInsensitiveContains(search))
    }
}

private struct InspectionClimateHistory: View {
    typealias Stage = K5Inspection.ClimateStage
    let stages: [Stage]
    let search: String
    let includeMissing: Bool
    @State private var selectedID: Int?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if let last = stages.last {
            let stage = stages.first { $0.id == selectedID } ?? last
            let rows = stage.observations.filter { $0.matches(search: search, includeMissing: includeMissing) }
            DSCard(padding: DSSpacing.md) {
                VStack(alignment: .leading, spacing: DSSpacing.xs) {
                    Label("空调调整记录", systemImage: "fan")
                        .font(.headline).accessibilityAddTraits(.isHeader)
                    stageControl(stage)
                    Text(summary(stage, rows))
                        .font(.footnote).foregroundStyle(DSColor.textSecondary)
                    ForEach(rows) { row in
                        Divider()
                        observation(row)
                    }
                    Text(stage.isHistoricalOnly ? "阶段名称来自车机，不能据此判断调节是否生效。" :
                         "只比较同一次连接、同一分区的有效样本。阶段名称来自车机记录，不代表远控结果。")
                        .font(.caption).foregroundStyle(DSColor.textSecondary)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .sensoryFeedback(.selection, trigger: selectedID)
        }
    }

    private func stageControl(_ stage: Stage) -> some View {
        let index = stages.firstIndex { $0.id == stage.id } ?? 0
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: DSSpacing.xs))
            : AnyLayout(HStackLayout(spacing: DSSpacing.xs))
        return layout {
            if stages.count == 1 {
                Text(label(stage)).font(.subheadline.weight(.medium))
            } else {
                Menu {
                    ForEach(stages) { item in
                        Button {
                            selectedID = item.id
                        } label: {
                            if stage.id == item.id {
                                Label(label(item), systemImage: "checkmark")
                            } else {
                                Text(label(item))
                            }
                        }
                    }
                } label: {
                    HStack(spacing: DSSpacing.xxs) {
                        Text(label(stage)).font(.subheadline.weight(.medium))
                        Image(systemName: "chevron.down").font(.caption)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel("空调采样阶段")
                .accessibilityValue(label(stage))
                HStack(spacing: DSSpacing.xs) {
                    DSCircleGlyphButton(systemImage: "chevron.backward") {
                        if index > 0 { selectedID = stages[index - 1].id }
                    }
                    .disabled(index == 0).accessibilityLabel("上一次空调采样")
                    DSCircleGlyphButton(systemImage: "chevron.forward") {
                        if index + 1 < stages.count { selectedID = stages[index + 1].id }
                    }
                    .disabled(index + 1 == stages.count).accessibilityLabel("下一次空调采样")
                }
            }
        }
    }

    private func label(_ stage: Stage) -> String {
        let title = "第 \(stage.id) 次 · \(stage.phase.rawValue)"
        guard let elapsed = stage.elapsedMilliseconds else { return title }
        let seconds = (Double(elapsed) / 1000).formatted(.number.precision(.fractionLength(0...3)))
        return title + " · \(seconds) 秒"
    }

    private func summary(_ stage: Stage, _ rows: [K5Inspection.ClimateObservation]) -> String {
        if stage.isHistoricalOnly { return "此版报告无法核实采样时效，仅显示历史记录。" }
        if stage.phase == .baseline {
            let references = rows.filter { $0.comparison == .reference }.count
            return references == 0 ? "当前分区没有可用基线。" : "当前结果有 \(references) 项可用基线。"
        }
        guard let baseline = stage.baselineID else { return "本次连接没有基线，仅显示采样结果。" }
        let changed = rows.filter { if case .changed = $0.comparison { return true }; return false }.count
        let compared = changed + rows.filter { $0.comparison == .unchanged }.count
        guard compared > 0 else { return "当前结果与第 \(baseline) 次基线暂无可比较的分区。" }
        return "基线第 \(baseline) 次 · 当前可比 \(compared) 项 · 变化 \(changed) 项"
    }

    private func observation(_ row: K5Inspection.ClimateObservation) -> some View {
        let contrast: Color
        let detail: String?
        switch row.comparison {
        case .changed(let previous):
            contrast = DSColor.accent
            detail = "基线为 " + previous
        case .unchanged:
            contrast = DSColor.textPrimary
            detail = row.adjustedValueBeforeReturn.map { "调整时为 \($0)，本次与基线相同" } ?? "与基线相同"
        case .noReference:
            contrast = DSColor.textPrimary
            detail = "该分区没有有效基线"
        case .unavailable:
            contrast = DSColor.textSecondary
            detail = stages.first?.isHistoricalOnly == true ? nil : "本次不参与对比"
        case .reference, .historical:
            contrast = DSColor.textPrimary
            detail = nil
        }
        return VStack(alignment: .leading, spacing: DSSpacing.xxs) {
            LabeledContent(row.title) {
                Text(row.value).fontWeight(.medium).foregroundStyle(contrast)
            }
            .font(.subheadline)
            if let detail { Text(detail).font(.caption).foregroundStyle(DSColor.textSecondary) }
            if let note = row.interpretationNote {
                Text(note).font(.caption).foregroundStyle(DSColor.textSecondary)
            }
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
    }
}

/// A point belongs to one exported channel. Lines between points would
/// suggest a continuous measurement across gaps and rejected samples.
private struct InspectionTemperatureChart: View {
    let title: String
    let samples: [K5Inspection.TemperatureSample]
    @State private var focusedID: Int?

    private func time(_ sample: K5Inspection.TemperatureSample) -> Double {
        Double(sample.elapsedMilliseconds) / 1000
    }

    private func description(_ sample: K5Inspection.TemperatureSample) -> String {
        let seconds = time(sample).formatted(.number.precision(.fractionLength(0...3)))
        let value = sample.celsius.formatted(.number.precision(.fractionLength(0...2)))
        return "第 \(seconds) 秒 · \(value) °C"
    }

    var body: some View {
        if let last = samples.last {
            if samples.count == 1 {
                Text("仅保留一个样本 · " + description(last))
                    .font(.footnote.monospacedDigit()).foregroundStyle(DSColor.textSecondary)
                    .padding(.bottom, DSSpacing.sm)
            } else {
                DisclosureGroup {
                    plot
                } label: {
                    Label("查看保留的 \(samples.count) 个样本", systemImage: "chart.xyaxis.line")
                        .font(.subheadline.weight(.medium))
                        .frame(minHeight: 44)
                        .accessibilityLabel("\(title)，查看保留的 \(samples.count) 个样本")
                }
                .tint(DSColor.accent)
            }
        }
    }

    private var plot: some View {
        let index = samples.firstIndex { $0.id == focusedID } ?? samples.count - 1
        let focus = samples[index]
        let low = samples.map(\.celsius).min() ?? focus.celsius
        let high = samples.map(\.celsius).max() ?? focus.celsius
        let padding = max(1, (high - low) * 0.12)
        let selection = Binding<Double?>(get: { time(focus) }, set: { seconds in
            guard let seconds, seconds.isFinite else { return }
            focusedID = samples.min { abs(time($0) - seconds) < abs(time($1) - seconds) }?.id
        })
        return VStack(alignment: .leading, spacing: DSSpacing.xs) {
            HStack(spacing: DSSpacing.xs) {
                Text(description(focus))
                    .font(.subheadline.weight(.medium).monospacedDigit())
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                DSCircleGlyphButton(systemImage: "chevron.backward") { move(from: index, by: -1) }
                    .disabled(index == 0)
                    .accessibilityLabel("上一个温度样本")
                DSCircleGlyphButton(systemImage: "chevron.forward") { move(from: index, by: 1) }
                    .disabled(index == samples.count - 1)
                    .accessibilityLabel("下一个温度样本")
            }
            Chart {
                ForEach(samples) { sample in
                    PointMark(x: .value("采集后秒数", time(sample)), y: .value("温度", sample.celsius))
                        .symbolSize(sample.id == focus.id ? 64 : 20)
                        .foregroundStyle(DSColor.accent.opacity(sample.id == focus.id ? 1 : 0.5))
                }
                RuleMark(x: .value("选中时间", time(focus)))
                    .foregroundStyle(DSColor.textTertiary)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
            .chartYScale(domain: (low - padding)...(high + padding))
            .chartXSelection(value: selection)
            .chartYAxisLabel("°C")
            .chartXAxisLabel("采集后（秒）")
            .frame(height: 164)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title + "历史样本")
            .accessibilityValue(description(focus))
            .accessibilityAdjustableAction { direction in
                move(from: index, by: direction == .increment ? 1 : -1)
            }
            Text("轻点查看采样值。横轴从本次采集开始计时，未取得有效读数的时段不补值。")
                .font(.caption).foregroundStyle(DSColor.textSecondary)
        }
        .padding(.vertical, DSSpacing.sm)
    }

    private func move(from index: Int, by offset: Int) {
        let next = index + offset
        if samples.indices.contains(next) { focusedID = samples[next].id }
    }
}
