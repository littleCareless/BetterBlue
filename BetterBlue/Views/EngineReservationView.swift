//
//  EngineReservationView.swift
//  预约启动：定时启动引擎与空调设定
//

import BetterBlueKit
import SwiftData
import SwiftUI

struct EngineReservationView: View {
    let vehicle: BBVehicle

    private enum LoadState: Equatable {
        case unverified
        case loading
        case synced
        case failed(String)
    }

    private enum BusyAction: Equatable {
        case loading
        case loadingProfile
        case saving
        case canceling
        case checking
    }

    private struct ActionFeedback: Equatable {
        let text: String
        let isError: Bool
    }

    @Environment(\.modelContext) private var modelContext
    @Environment(\.displayScale) private var displayScale

    @State private var date = Date.now.addingTimeInterval(3600)
    @State private var duration = 5
    @State private var climate: KiaEngineReservation.Climate = .off
    @State private var temperature: KiaEngineReservation.TemperatureLevel = .celsius(22)
    @State private var defrost = false
    @State private var heating = false

    private struct LastReservation: Codable { let reservation: KiaEngineReservation? }
    @State private var receipt: KiaReservationReceipt?
    @State private var receiptHint: String?
    @State private var cachedAt: Date?
    @State private var existing: KiaEngineReservation?
    @State private var profile: VehicleProfile?
    @State private var loadState: LoadState = .unverified
    @State private var busyAction: BusyAction?
    @State private var confirmReplace = false
    @State private var confirmCancel = false
    @State private var feedback: ActionFeedback?

    private var isBusy: Bool { busyAction != nil }
    private var isSynced: Bool { loadState == .synced && cachedAt == nil }
    private var profileUnavailable: Bool { profile?.option.fields.isEmpty != false }
    private var supportsTemperature: Bool { profile?.option.int("hvacTempType") != nil }
    private var supportsHeating: Bool { profile?.option.int("heating1") == 1 }
    private var heatingLabel: String { "加热功能" }

    private var draft: KiaEngineReservation.Draft {
        .init(
            date: date,
            durationMinutes: duration,
            climate: climate,
            temperatureLevel: supportsTemperature ? temperature : nil,
            defrost: supportsTemperature ? defrost : nil,
            heating: supportsHeating ? heating : nil
        )
    }

    var body: some View {
        DSPage {
            statusCard
            receiptCard

            if let feedback {
                feedbackBanner(feedback)
            }

            scheduleCard
                .disabled(busyAction == .saving || busyAction == .canceling)

            climateCard
                .disabled(busyAction == .saving || busyAction == .canceling)

            actionSection

            KiaPageReadings(vehicle, .reservation)
            DSCardSection(title: "温馨提醒") {
                VStack(alignment: .leading, spacing: DSSpacing.sm) {
                    Text("• 车辆会在所选时间段内启动。")
                    Text("• 若该时间段已约满，请重新选择启动时间。")
                    Text("• 只能预约未来 24 小时内的启动时间，且 24 小时内只能设置一次。")
                }
                .dsText(DSTypography.caption, color: DSColor.textSecondary)
            }
        }
        .environment(\.timeZone, KiaEngineReservation.timeZone)
        .environment(\.calendar, KiaEngineReservation.calendar)
        .navigationTitle("预约启动")
        .navigationBarTitleDisplayMode(.inline)
        .interactiveDismissDisabled(busyAction == .saving || busyAction == .canceling)
        .onAppear {
            guard loadState == .unverified else { return }
            profile = vehicle.account?.cachedChinaProfile(for: vehicle)
            restoreReservation()
            receipt = vehicle.offlinePages.load(ReservationNotice.key, as: KiaReservationReceipt.self)?.value
            if receipt == nil, let existing, let date = existing.prctIgniTime.date {
                receipt = KiaReservationReceipt(scheduled: date, minutes: existing.igniOnDuration, submission: nil)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: ReservationAutoCheck.changed)) { _ in
            if let updated = vehicle.offlinePages.load(ReservationNotice.key, as: KiaReservationReceipt.self)?.value {
                receipt = updated
                receiptHint = nil
            }
        }
        .refreshable { await load(forceProfile: true) }
        .confirmationDialog("将替换当前预约", isPresented: $confirmReplace, titleVisibility: .visible) {
            Button("替换预约") { Task { await save() } }
            Button("返回编辑", role: .cancel) {}
        } message: {
            Text("保存后会覆盖车辆现有的预约启动设置。")
        }
        .confirmationDialog("确认取消当前预约？", isPresented: $confirmCancel, titleVisibility: .visible) {
            Button("取消预约", role: .destructive) { Task { await cancel() } }
            Button("保留预约", role: .cancel) {}
        } message: {
            Text("取消后车辆将不会在原定时间自动启动。")
        }
    }

    private var receiptCard: some View {
        DSCardSection(title: "预约执行回执") {
            if let receipt {
                DSInfoRow("计划时间（北京）", value: ChinaDisplayTime.record(receipt.scheduled))
                if let minutes = receipt.minutes { DSInfoRow("运行时长", value: "\(minutes) 分钟") }
                if receipt.cancelled {
                    Text("预约已取消，本机提醒已移除")
                } else {
                    TimelineView(.periodic(from: .now, by: 30)) { clock in
                        if receipt.missing && clock.date < receipt.scheduled {
                            Text("未到预约时间，服务器已查不到预约。请核实是否被修改或取消。")
                        } else if clock.date < receipt.scheduled {
                            Text("尚未到预约时间。保存成功仅表示预约已登记。")
                            if let reminder = receipt.reminder { Text(reminder) }
                        } else {
                            Text(receipt.evidence?.message ?? "已到预约时段，尚未确认车辆启动")
                        }
                    }
                    if receipt.automaticFailure == true {
                        Text("自动核查未能取得记录，可点击下方按钮重试。")
                    } else if receipt.nextCheck(now: .now) != nil {
                        Text("到点自动核查并通知。后台执行时间由 iOS 决定，返回应用后可在一小时内补查。")
                    }
                    if receipt.submission == nil {
                        Text("缺少原始提交编号，无法将历史记录准确关联到此次预约。")
                    }
                    if let checked = receipt.checked { DSInfoRow("上次核查", value: ChinaDisplayTime.record(checked)) }
                }
            } else {
                Text("暂无本机预约凭据。可查询通知历史，但不能据此确认某次预约已执行。")
            }
            if let receiptHint { Text(receiptHint) }
            if receipt?.cancelled != true {
                Button(busyAction == .checking ? "正在核查…" : "核查执行回执") { Task { await checkReceipt() } }
                    .disabled(isBusy)
            }
        }
    }

    private func storeReceipt(_ value: KiaReservationReceipt) {
        receipt = value
        if !vehicle.offlinePages.save(value, as: ReservationNotice.key) {
            receiptHint = "回执未能保存到本机，请稍后重新核查"
        } else {
            ReservationAutoCheck.shared.reschedule()
        }
    }

    private func checkReceipt() async {
        guard !isBusy else { return }
        busyAction = .checking
        defer { busyAction = nil }
        receiptHint = nil
        do {
            let result = try await readyAccount().checkReservationReceipt(receipt, car: vehicle, context: modelContext)
            if var current = receipt {
                guard current.scheduled <= .now else {
                    receiptHint = "尚未到点，本次查询不作为启动结果。"
                    return
                }
                current.automaticFailure = false
                current.observe(result)
                storeReceipt(current)
            } else { receiptHint = result.message }
        } catch {
            receiptHint = "本次查询失败，未更新执行结果。请稍后重试。"
        }
    }

    private func syncReceipt(submission: String? = nil, replaced: Bool = false) async {
        receiptHint = nil
        guard let existing, let date = existing.prctIgniTime.date else {
            if var current = receipt, !current.cancelled {
                current.missing = true
                if current.scheduled > .now {
                    current.missingBeforeStart = true
                    ReservationNotice.remove(current)
                    current.reminder = nil
                }
                storeReceipt(current)
            }
            return
        }
        if !replaced, var current = receipt, current.scheduled == date,
           current.minutes == existing.igniOnDuration, !current.cancelled {
            current.missing = false
            current.missingBeforeStart = false
            if date > .now {
                current.reminder = await ReservationNotice.schedule(current)
            }
            storeReceipt(current)
            return
        }
        if let receipt { ReservationNotice.remove(receipt) }
        var current = KiaReservationReceipt(scheduled: date, minutes: existing.igniOnDuration, submission: submission)
        storeReceipt(current)
        if date > .now {
            current.reminder = await ReservationNotice.schedule(current)
            storeReceipt(current)
        }
    }

    private func restoreReservation() {
        if let saved = vehicle.offlinePages.load("reservation", as: LastReservation.self) {
            cachedAt = saved.date
            existing = saved.value.reservation
        } else {
            guard vehicle.isChinaKia, !vehicle.regId.isEmpty else { return }
            let account = vehicle.accountId
            let endpoint = "https://prd.cn-ccapi.kia.com/api/v1/spa/vehicles/\(vehicle.regId)/reservation/engine"
            let request = FetchDescriptor<BBHTTPLog>(
                predicate: #Predicate { $0.log.accountId == account && $0.log.url == endpoint },
                sortBy: [SortDescriptor(\BBHTTPLog.log.timestamp, order: .reverse)])
            for entry in (try? modelContext.fetch(request)) ?? [] {
                let log = entry.log
                guard log.method == "GET", log.responseStatus == 200, log.error == nil,
                      let body = log.responseBody,
                      let json = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any],
                      json["retCode"] as? String == "S", json["resCode"] as? String == "0000",
                      let payload = json["resMsg"] as? [String: Any], payload["retCode"] as? String == "00" else { continue }
                if payload["prctIgniTime"] != nil {
                    guard let data = try? JSONSerialization.data(withJSONObject: payload),
                          let value = try? JSONDecoder().decode(KiaEngineReservation.self, from: data) else { continue }
                    existing = value
                } else if payload["retMsg"] as? String != "No Data Found" { continue }
                cachedAt = log.timestamp
                vehicle.offlinePages.save(LastReservation(reservation: existing), as: "reservation", date: log.timestamp)
                break
            }
        }
        guard cachedAt != nil else { return }
        loadState = .synced
        populateEditor()
    }

    // MARK: - Status Card

    private var statusCardOutline: Color? {
        switch loadState {
        case .failed:
            return DSColor.warning.opacity(0.6)
        case .synced where existing != nil:
            return DSColor.accent.opacity(0.35)
        default:
            return nil
        }
    }

    private var statusCard: some View {
        DSCard(outline: statusCardOutline) {
            VStack(alignment: .leading, spacing: DSSpacing.md) {
                if let cachedAt {
                    Text("历史记录 · " + ChinaDisplayTime.record(cachedAt) + "，刷新后可确认当前预约并修改。")
                        .font(.caption).foregroundStyle(.secondary)
                    if let existing { activeReservationSummary(existing) }
                    else { Text("上次查询没有预约") }
                    Button("刷新预约") { Task { await load() } }.disabled(isBusy)
                } else {
                    statusHeader
                }

                switch loadState {
                case .unverified:
                    Text("尚未查询当前预约。可先查看设置，保存前请刷新确认。")
                        .font(.subheadline).foregroundStyle(.secondary)
                case .synced where cachedAt != nil: EmptyView()
                case .loading:
                    HStack(spacing: DSSpacing.sm) {
                        ProgressView()
                            .controlSize(.small)
                            .tint(DSColor.accent)
                        Text("正在同步车辆预约状态…")
                            .dsText(DSTypography.caption, color: DSColor.textSecondary)
                        Spacer(minLength: 0)
                    }
                    .padding(DSSpacing.sm)
                    .glassEffect(.regular, in: .rect(cornerRadius: DSRadius.inset))

                case .synced:
                    if let existing {
                        activeReservationSummary(existing)
                    } else {
                        Text("服务器未返回当前预约。如果之前已保存，无法据此判断车辆是否启动或预约为何消失。")
                            .dsText(DSTypography.caption, color: DSColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                case let .failed(reason):
                    VStack(alignment: .leading, spacing: DSSpacing.sm) {
                        Text(reason)
                            .dsText(DSTypography.caption, color: DSColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: DSSpacing.sm) {
                            DSSecondaryButton(
                                "重新获取",
                                systemImage: "arrow.clockwise",
                                isBusy: busyAction == .loading,
                                isEnabled: !isBusy
                            ) {
                                Task { await load() }
                            }
                            Text("可先预览并调整下方参数")
                                .dsText(DSTypography.label, color: DSColor.textTertiary)
                        }
                    }
                    .padding(DSSpacing.sm)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glassEffect(.regular, in: .rect(cornerRadius: DSRadius.inset))
                }
            }
        }
    }

    private var statusHeader: some View {
        HStack(spacing: DSSpacing.sm) {
            ZStack {
                Circle()
                    .fill(statusIconBackground)
                    .frame(width: 40, height: 40)
                Image(systemName: statusIconName)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(statusIconTint)
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: DSSpacing.xs) {
                    Text(statusTitle)
                        .dsText(DSTypography.headline)
                    statusBadge
                }
                Text(vehicle.displayName)
                    .dsText(DSTypography.label, color: DSColor.textTertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: DSSpacing.xs)

            DSCircleGlyphButton(
                systemImage: "arrow.clockwise",
                tint: DSColor.textSecondary,
                isBusy: busyAction == .loading
            ) {
                Task { await load() }
            }
            .accessibilityLabel("刷新预约状态")
        }
    }

    private var statusIconName: String {
        switch loadState {
        case .unverified, .loading:
            return "clock.arrow.circlepath"
        case .synced:
            return existing != nil ? "clock.badge.checkmark" : "clock"
        case .failed:
            return "exclamationmark.triangle"
        }
    }

    private var statusIconTint: Color {
        switch loadState {
        case .unverified, .loading:
            return DSColor.accent
        case .synced:
            return existing != nil ? DSColor.accent : DSColor.textSecondary
        case .failed:
            return DSColor.warning
        }
    }

    private var statusIconBackground: Color {
        switch loadState {
        case .unverified, .loading:
            return DSColor.accentSoft
        case .synced:
            return existing != nil ? DSColor.accentSoft : DSColor.fillSoft
        case .failed:
            return DSColor.warning.opacity(0.14)
        }
    }

    private var statusTitle: String {
        switch loadState {
        case .unverified, .loading:
            return "预约状态"
        case .synced:
            return existing != nil ? "已设置预约启动" : "暂无预约启动"
        case .failed:
            return "暂无法获取预约状态"
        }
    }

    private var statusBadge: some View {
        let (text, fg, bg): (String, Color, Color) = switch loadState {
        case .unverified:
            ("待确认", DSColor.textSecondary, DSColor.fillSoft)
        case .loading:
            ("同步中", DSColor.accent, DSColor.accentSoft)
        case .synced where existing != nil:
            ("已生效", DSColor.success, DSColor.success.opacity(0.14))
        case .synced:
            ("未查到预约", DSColor.textSecondary, DSColor.fillSoft)
        case .failed:
            ("未同步", DSColor.warning, DSColor.warning.opacity(0.14))
        }

        return Text(text)
            .dsText(DSTypography.label, color: fg)
            .padding(.horizontal, DSSpacing.xs)
            .padding(.vertical, 3)
            .background(Capsule(style: .continuous).fill(bg))
    }

    @ViewBuilder
    private func activeReservationSummary(_ reservation: KiaEngineReservation) -> some View {
        VStack(alignment: .leading, spacing: DSSpacing.sm) {
            if let scheduledDate = reservation.prctIgniTime.date {
                TimelineView(.everyMinute) { context in
                    HStack(alignment: .firstTextBaseline, spacing: DSSpacing.sm) {
                        Text(formatTime(scheduledDate))
                            .dsText(DSTypography.metricSmall)
                            .monospacedDigit()

                        VStack(alignment: .leading, spacing: 2) {
                            Text(formatDate(scheduledDate, relativeTo: context.date))
                                .dsText(DSTypography.rowLabel, color: DSColor.textPrimary)
                            let countdown = countdownLabel(to: scheduledDate, from: context.date)
                            Text(countdown.text)
                                .dsText(DSTypography.label, color: countdown.isPast ? DSColor.warning : DSColor.accent)
                        }
                        Spacer(minLength: 0)
                    }
                }
            } else {
                HStack(spacing: DSSpacing.xs) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .foregroundStyle(DSColor.warning)
                    Text("当前预约的时间格式有误，请重新选择时间或取消预约。")
                        .dsText(DSTypography.caption, color: DSColor.textSecondary)
                }
            }

            let tags = reservationTags(reservation)
            if !tags.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: DSSpacing.xs) {
                        ForEach(tags, id: \.self) { tag in
                            Text(tag)
                                .dsText(DSTypography.label, color: DSColor.textSecondary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(DSColor.surface)
                                )
                                .overlay(
                                    Capsule(style: .continuous)
                                        .stroke(DSColor.separator, lineWidth: 1)
                                )
                        }
                    }
                }
            }
        }
        .padding(DSSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: DSRadius.inset))
    }

    // MARK: - Feedback Banner

    private func feedbackBanner(_ item: ActionFeedback) -> some View {
        DSCard(
            variant: .inset,
            outline: item.isError ? DSColor.warning.opacity(0.6) : DSColor.success.opacity(0.5)
        ) {
            HStack(alignment: .top, spacing: DSSpacing.xs) {
                Image(systemName: item.isError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(item.isError ? DSColor.warning : DSColor.success)
                    .padding(.top, 1)

                Text(item.text)
                    .dsText(DSTypography.caption, color: DSColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: DSSpacing.xs)

                Button {
                    withAnimation(.easeOut(duration: 0.18)) {
                        feedback = nil
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(DSColor.textTertiary)
                        .padding(4)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭提示")
            }
        }
    }

    // MARK: - Schedule Card

    private var scheduleCard: some View {
        DSCardSection(title: "启动计划") {
            VStack(alignment: .leading, spacing: 0) {
                DSRow(
                    icon: "calendar.badge.clock",
                    iconTint: DSColor.accent,
                    title: "启动时间",
                    subtitle: "北京时间（UTC+8）",
                    showsSeparator: true
                ) {
                    DatePicker(
                        "启动时间",
                        selection: $date,
                        in: Date.now...,
                        displayedComponents: [.date, .hourAndMinute]
                    )
                    .labelsHidden()
                    .datePickerStyle(.compact)
                    .environment(\.locale, ChinaDisplayTime.locale)
                    .tint(DSColor.accent)
                }

                VStack(alignment: .leading, spacing: DSSpacing.sm) {
                    HStack(spacing: DSSpacing.md) {
                        Image(systemName: "timer")
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(DSColor.textSecondary)
                            .frame(width: 26, height: 26)
                        Text("启动时长")
                            .dsText(DSTypography.rowLabel)
                        Spacer()
                        Text("\(duration) 分钟")
                            .dsText(DSTypography.numeric, color: DSColor.accent)
                    }

                    HStack(spacing: DSSpacing.xs) {
                        ForEach(KiaEngineReservation.durations, id: \.self) { minutes in
                            selectableChip(
                                title: "\(minutes) 分钟",
                                isSelected: duration == minutes
                            ) {
                                withAnimation(.easeOut(duration: 0.16)) {
                                    duration = minutes
                                }
                            }
                        }
                    }
                }
                .padding(.top, DSSpacing.sm)
                .padding(.bottom, DSSpacing.xxs)
            }
        }
    }

    // MARK: - Climate Card

    private func applyScene(_ options: ClimateOptions) {
        climate = options.climate ? .on : .off
        temperature = options.kiaSceneLevel
        duration = options.duration
        defrost = options.climate && options.defrost
        heating = options.climate && supportsHeating && options.rearDefrostEnabled
    }

    private var climateCard: some View {
        DSCardSection(title: "空调设定") {
            VStack(alignment: .leading, spacing: 0) {
                if isSynced && supportsTemperature {
                    Menu {
                        ForEach(KiaClimateScene.allCases, id: \.self) { scene in
                            Button { applyScene(scene.options(rearHeating: supportsHeating)) } label: {
                                Label(scene.rawValue, systemImage: scene.symbol)
                            }
                        }
                        ForEach(vehicle.safeClimatePresets.sorted { $0.sortOrder < $1.sortOrder }, id: \.id) { preset in
                            Button { applyScene(preset.climateOptions) } label: {
                                Label(preset.name, systemImage: preset.iconName)
                            }
                            .disabled(![5, 10].contains(preset.climateOptions.duration))
                        }
                    } label: {
                        Label("从场景填入空调与时长", systemImage: "slider.horizontal.3")
                    }
                    .buttonStyle(.glass)
                    .padding(.bottom, DSSpacing.sm)
                    .disabled(isBusy)
                }
                VStack(alignment: .leading, spacing: DSSpacing.sm) {
                    HStack(spacing: DSSpacing.md) {
                        Image(systemName: "fan")
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(climate == .off ? DSColor.textSecondary : DSColor.accent)
                            .frame(width: 26, height: 26)
                        Text("空调模式")
                            .dsText(DSTypography.rowLabel)
                        Spacer()
                        Text(climateTitle(climate))
                            .dsText(DSTypography.caption, color: DSColor.textSecondary)
                    }

                    HStack(spacing: DSSpacing.xs) {
                        ForEach(KiaEngineReservation.Climate.allCases, id: \.self) { mode in
                            selectableChip(
                                title: climateShortTitle(mode),
                                isSelected: climate == mode
                            ) {
                                withAnimation(.easeOut(duration: 0.16)) {
                                    climate = mode
                                }
                            }
                        }
                    }
                }
                .padding(.vertical, DSSpacing.xs)

                if climate == .on {
                    if supportsTemperature || profileUnavailable {
                        hairline
                            .padding(.vertical, DSSpacing.sm)
                        ClimateTemperatureControl(temperature: $temperature)
                        if supportsTemperature {
                            hairline
                                .padding(.top, DSSpacing.sm)
                            DSRow(
                                icon: "windshield.front.and.heat.waves",
                                iconTint: defrost ? DSColor.accent : DSColor.textSecondary,
                                title: "前挡除霜",
                                showsSeparator: supportsHeating
                            ) {
                                Toggle("前挡除霜", systemImage: "windshield.front.and.wiper", isOn: $defrost)
                                    .labelsHidden()
                                    .tint(DSColor.accent)
                            }
                        }
                    }

                    if supportsHeating {
                        if !supportsTemperature {
                            hairline
                                .padding(.top, DSSpacing.sm)
                        }
                        DSRow(
                            icon: "flame",
                            iconTint: heating ? DSColor.warning : DSColor.textSecondary,
                            title: heatingLabel,
                            showsSeparator: false
                        ) {
                            Toggle(heatingLabel, isOn: $heating)
                                .labelsHidden()
                                .tint(DSColor.accent)
                        }
                    }

                    if profileUnavailable {
                        hairline
                            .padding(.vertical, DSSpacing.sm)
                        profileUnavailableNotice
                    }
                }
            }
        }
    }

    private var profileUnavailableNotice: some View {
        HStack(spacing: DSSpacing.sm) {
            Image(systemName: "info.circle")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(DSColor.textSecondary)

            VStack(alignment: .leading, spacing: 2) {
                Text(loadState == .loading ? "正在读取车辆空调配置…" : "未获取到车辆空调配置")
                    .dsText(DSTypography.caption, color: DSColor.textPrimary)
                if loadState != .loading {
                    Text("开启空调时需读取车辆配置以确定温度与除霜支持情况")
                        .dsText(DSTypography.label, color: DSColor.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: DSSpacing.xs)

            if loadState != .loading {
                Button {
                    Task { await loadProfile() }
                } label: {
                    if busyAction == .loadingProfile {
                        ProgressView()
                            .controlSize(.small)
                            .tint(DSColor.accent)
                            .frame(minWidth: 56, minHeight: 30)
                    } else {
                        Text("重新读取")
                            .dsText(DSTypography.label, color: DSColor.accent)
                    }
                }
                .buttonStyle(.glass)
                .disabled(isBusy)
            }
        }
        .padding(DSSpacing.sm)
        .glassEffect(.regular, in: .rect(cornerRadius: DSRadius.inset))
    }

    // MARK: - Action Section

    private var actionSection: some View {
        TimelineView(.everyMinute) { context in
            let canSubmit = canSubmitDraft(asOf: context.date)
            VStack(spacing: DSSpacing.sm) {
                DSPrimaryButton(
                    existing == nil ? "设置预约" : "保存更改",
                    systemImage: "checkmark",
                    isBusy: busyAction == .saving,
                    isEnabled: canSubmit
                ) {
                    if existing != nil {
                        confirmReplace = true
                    } else {
                        Task { await save() }
                    }
                }

                if let reason = submitDisabledReason(asOf: context.date) {
                    Text(reason)
                        .dsText(DSTypography.caption, color: DSColor.textTertiary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                }

                if isSynced, existing != nil {
                    Button {
                        confirmCancel = true
                    } label: {
                        HStack(spacing: DSSpacing.xs) {
                            if busyAction == .canceling {
                                ProgressView()
                                    .tint(DSColor.danger)
                            } else {
                                Image(systemName: "trash")
                                    .font(.system(size: 14, weight: .semibold))
                            }
                            Text(busyAction == .canceling ? "正在取消预约…" : "取消当前预约")
                                .font(.system(size: 15, weight: .semibold, design: .rounded))
                        }
                        .foregroundStyle(DSColor.danger)
                        .frame(maxWidth: .infinity, minHeight: 48)
                    }
                    .buttonStyle(.glass)
                    .tint(DSColor.danger)
                    .disabled(isBusy)
                }
            }
            .padding(.top, DSSpacing.xs)
        }
    }

    private func canSubmitDraft(asOf now: Date) -> Bool {
        isSynced && !isBusy && draft.isFuture(asOf: now) && !(profileUnavailable && climate == .on)
    }

    private func submitDisabledReason(asOf now: Date) -> String? {
        guard !isBusy else { return nil }
        if cachedAt != nil { return "请刷新预约后再保存" }
        switch loadState {
        case .unverified:
            return "请先刷新预约状态"
        case .loading:
            return "正在同步预约状态，请稍候…"
        case .failed:
            return "尚未同步当前预约状态，请先点击上方「重新获取」后再保存"
        case .synced:
            if !draft.isFuture(asOf: now) {
                return "请选择晚于当前时间的启动时间"
            }
            if profileUnavailable && climate == .on {
                return "请先读取车辆空调配置，或选择「关闭空调 / 沿用上次」"
            }
            return nil
        }
    }

    // MARK: - Shared UI Helpers

    private func selectableChip(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 14, weight: isSelected ? .semibold : .medium, design: .rounded))
                .foregroundStyle(isSelected ? DSColor.accent : DSColor.textSecondary)
                .frame(maxWidth: .infinity, minHeight: 40)
                .glassEffect(.regular.tint(isSelected ? DSColor.accentSoft : nil).interactive(), in: .rect(cornerRadius: DSRadius.button))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var hairline: some View {
        Rectangle()
            .fill(DSColor.separator)
            .frame(height: 1 / displayScale)
    }

    // MARK: - Formatting Helpers

    private func climateTitle(_ mode: KiaEngineReservation.Climate) -> String {
        switch mode {
        case .off: return "关闭空调"
        case .on: return "开启空调"
        case .previousSettings: return "沿用上次设置"
        }
    }

    private func climateShortTitle(_ mode: KiaEngineReservation.Climate) -> String {
        switch mode {
        case .off: return "关闭空调"
        case .on: return "开启空调"
        case .previousSettings: return "沿用上次"
        }
    }

    private func reservationTags(_ reservation: KiaEngineReservation) -> [String] {
        var tags: [String] = []
        if let minutes = reservation.igniOnDuration {
            tags.append("运行 \(minutes) 分钟")
        }
        if let raw = reservation.airCtrl, let mode = KiaEngineReservation.Climate(rawValue: raw) {
            switch mode {
            case .off:
                tags.append("关闭空调")
            case .previousSettings:
                tags.append("沿用上次空调")
            case .on:
                if let level = reservation.airTemp?.level {
                    switch level {
                    case .low:
                        tags.append("快速降温 (Low)")
                    case .high:
                        tags.append("快速升温 (High)")
                    case .celsius(let c):
                        tags.append("空调 \(c)°C")
                    }
                } else {
                    tags.append("开启空调")
                }
            }
        }
        if reservation.defrost == "1" {
            tags.append("前挡除霜")
        }
        if reservation.heating1 == 1 {
            tags.append(heatingLabel)
        }
        return tags
    }

    private func formatTime(_ target: Date) -> String {
        ChinaDisplayTime.clock(target)
    }

    private func formatDate(_ target: Date, relativeTo now: Date) -> String {
        let cal = KiaEngineReservation.calendar
        let sameYear = cal.component(.year, from: target) == cal.component(.year, from: now)
        let formatter = DateFormatter()
        formatter.calendar = cal
        formatter.timeZone = KiaEngineReservation.timeZone
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = sameYear ? "M月d日 EEEE" : "yyyy年M月d日 EEEE"
        return formatter.string(from: target)
    }

    private func countdownLabel(to target: Date, from now: Date) -> (text: String, isPast: Bool) {
        let delta = Int(target.timeIntervalSince(now))
        if delta <= 0 {
            return ("预约时间已过", true)
        }
        let minutes = max(1, (delta + 59) / 60)
        let days = minutes / (24 * 60)
        let hours = (minutes % (24 * 60)) / 60
        let mins = minutes % 60
        if days > 0 {
            return (hours > 0 ? "约 \(days) 天 \(hours) 小时后启动" : "约 \(days) 天后启动", false)
        }
        if hours > 0 {
            return (mins > 0 ? "约 \(hours) 小时 \(mins) 分钟后启动" : "约 \(hours) 小时后启动", false)
        }
        return ("约 \(mins) 分钟后启动", false)
    }

    // MARK: - Networking

    private func readyAccount() throws -> BBAccount {
        guard let account = vehicle.account else { throw APIError(message: "车辆未关联账号") }
        return account
    }

    private func load(forceProfile: Bool = false) async {
        guard !isBusy else { return }
        busyAction = .loading
        if !isSynced {
            loadState = .loading
        }
        defer { busyAction = nil }
        feedback = nil
        do {
            let account = try readyAccount()
            existing = try await account.fetchChinaEngineReservation(vin: vehicle.vin, modelContext: modelContext)
            cachedAt = nil
            await syncReceipt()
            vehicle.offlinePages.save(LastReservation(reservation: existing), as: "reservation")
            populateEditor()
            loadState = .synced
            await readProfile(force: forceProfile)
        } catch is CancellationError {
            if loadState == .loading { loadState = cachedAt == nil ? .unverified : .synced }
            return
        } catch {
            loadState = .failed("读取预约失败 · \(error.localizedDescription)")
        }
    }

    private func loadProfile() async {
        guard !isBusy else { return }
        busyAction = .loadingProfile
        defer { busyAction = nil }
        await readProfile(force: true)
        if profileUnavailable {
            feedback = ActionFeedback(text: "仍未获取到车辆空调配置，请稍后重试", isError: true)
        }
    }

    private func readProfile(force: Bool) async {
        profile = try? await readyAccount().fetchChinaVehicleProfile(
            vin: vehicle.vin,
            modelContext: modelContext, force: force
        )
    }

    private func populateEditor() {
        let loadedDate = existing?.prctIgniTime.date
        date = loadedDate.flatMap { $0 > .now ? $0 : nil } ?? .now.addingTimeInterval(3600)
        let savedDuration = existing?.igniOnDuration ?? 5
        duration = KiaEngineReservation.durations.contains(savedDuration) ? savedDuration : 5
        climate = KiaEngineReservation.Climate(rawValue: existing?.airCtrl ?? 0) ?? .off
        temperature = existing?.airTemp?.level ?? .celsius(22)
        defrost = existing?.defrost == "1"
        heating = existing?.heating1 == 1
    }

    private func save() async {
        guard !isBusy, isSynced else { return }
        let submitted = draft
        guard submitted.isFuture() else {
            feedback = ActionFeedback(text: "保存失败 · 请选择未来的预约时间", isError: true)
            return
        }
        busyAction = .saving
        defer { busyAction = nil }
        feedback = nil
        do {
            var submission: String?
            existing = try await readyAccount().setChinaEngineReservation(
                vin: vehicle.vin,
                draft: submitted,
                profile: profile,
                modelContext: modelContext, onSubmission: { submission = $0 }
            )
            await syncReceipt(submission: submission, replaced: true)
            vehicle.offlinePages.save(LastReservation(reservation: existing), as: "reservation")
            populateEditor()
            feedback = ActionFeedback(text: "服务器已保存预约。临近启动时间可手动刷新查看预约状态。", isError: false)
        } catch is CancellationError {
            return
        } catch {
            loadState = .failed("上次保存未获服务端确认，请重新获取当前预约状态")
            feedback = ActionFeedback(text: "无法确认预约已保存 · \(error.localizedDescription)", isError: true)
        }
    }

    private func cancel() async {
        guard !isBusy, isSynced, existing != nil else { return }
        busyAction = .canceling
        defer { busyAction = nil }
        feedback = nil
        do {
            try await readyAccount().cancelChinaEngineReservation(vin: vehicle.vin, modelContext: modelContext)
            existing = nil
            receiptHint = nil
            if var current = receipt {
                ReservationNotice.remove(current)
                current.cancelled = true
                storeReceipt(current)
            }
            vehicle.offlinePages.save(LastReservation(reservation: nil), as: "reservation")
            populateEditor()
            feedback = ActionFeedback(text: "预约已取消", isError: false)
        } catch is CancellationError {
            return
        } catch {
            loadState = .failed("上次取消未获服务端确认，请重新获取当前预约状态")
            feedback = ActionFeedback(text: "无法确认预约已取消 · \(error.localizedDescription)", isError: true)
        }
    }
}
