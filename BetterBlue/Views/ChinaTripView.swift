//
//  ChinaTripView.swift
//  行程与油耗（中国区 tripinfo / tripinfo/detail + 油量续航 + MQTT 油耗预留）
//

import BetterBlueKit
import SwiftData
import SwiftUI

struct ChinaTripView: View {
    let vehicle: BBVehicle

    @Environment(\.modelContext) private var modelContext

    @State private var displayedMonth: Date = ChinaTripView.startOfMonth(for: Date())
    @State private var selectedDate: Date = ChinaTripView.startOfDay(for: Date())

    private struct Summary: Codable { let value: ChinaTripSummary? }
    @State private var restored = false
    @State private var lastTripRead: Date?
    @State private var monthSummary: ChinaTripSummary?
    @State private var daySummary: ChinaTripSummary?
    @State private var tripDetails: [ChinaTripDetail] = []
    @State private var averageFuelEconomy: ChinaAverageFuelEconomy?

    @State private var loadingMonth = false
    @State private var loadingDay = false
    @State private var errorMessage: String?

    private static let shanghaiCalendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        cal.firstWeekday = 1 // 周日开始，与原厂 DrivingInfoDetailFragment 一致
        return cal
    }()

    private static let weekdaySymbols = ["日", "一", "二", "三", "四", "五", "六"]

    private static func startOfDay(for date: Date) -> Date {
        shanghaiCalendar.startOfDay(for: date)
    }

    private static func startOfMonth(for date: Date) -> Date {
        let comps = shanghaiCalendar.dateComponents([.year, .month], from: date)
        return shanghaiCalendar.date(from: comps) ?? startOfDay(for: date)
    }

    private var today: Date {
        Self.startOfDay(for: Date())
    }

    private var maxMonth: Date {
        Self.startOfMonth(for: Date())
    }

    private var minMonth: Date {
        Self.shanghaiCalendar.date(byAdding: .month, value: -5, to: maxMonth) ?? maxMonth
    }

    private var canGoPrevMonth: Bool {
        displayedMonth > minMonth
    }

    private var canGoNextMonth: Bool {
        displayedMonth < maxMonth
    }

    private var markedDayStrings: Set<String> {
        Set((monthSummary?.tripDayList ?? []).map(\.tripDayInMonth))
    }

    private var selectedDayRecord: ChinaTripDayRecord? {
        let target = ChinaTripDateFormatter.dayString(from: selectedDate)
        return daySummary?.dayTripList.first(where: { $0.tripDay == target })
            ?? daySummary?.dayTripList.first
    }

    private var primaryDetail: ChinaTripDetail? {
        tripDetails.first
    }

    private var hasDayData: Bool {
        primaryDetail != nil || selectedDayRecord != nil
    }

    var body: some View {
        DSPage {
            if let lastTripRead { Text("行程查询 · " + ChinaDisplayTime.record(lastTripRead)).font(.caption).foregroundStyle(.secondary) }
            fuelOverviewCard
            calendarCard
            dailyTripSection
            KiaPageReadings(vehicle, .trips)
        }
        .navigationTitle("行程与油耗")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            await reloadAll()
        }
        .onAppear {
            guard !restored else { return }
            restored = true
            if let last = vehicle.offlinePages.load("tripSelection", as: Date.self),
               last.value >= minMonth, last.value <= today {
                selectedDate = last.value
                displayedMonth = Self.startOfMonth(for: last.value)
            }
            restoreMonth()
            restoreDay()
        }
    }

    // MARK: - 1. 油量与续航卡片（REST 已有数据 + MQTT 油耗位）

    private var fuelOverviewCard: some View {
        DSCard {
            VStack(alignment: .leading, spacing: DSSpacing.md) {
                HStack(spacing: DSSpacing.xs) {
                    Image(systemName: vehicle.gasRange != nil ? "fuelpump.fill" : "bolt.car.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(DSColor.accent)
                    Text("油量与续航")
                        .dsText(DSTypography.label, color: DSColor.textTertiary)
                    Spacer()
                    if let updated = vehicle.syncDate {
                        Text(formatLastUpdated(updated))
                            .dsText(DSTypography.label, color: DSColor.textTertiary)
                    }
                }

                if let gas = vehicle.gasRange {
                    fuelLevelSection(
                        title: "剩余油量",
                        percentage: gas.percentage,
                        rangeKm: Int(gas.range.length.rounded()),
                        isLow: gas.percentage <= 15
                    )
                } else {
                    HStack(spacing: DSSpacing.md) {
                        metricTile(title: "剩余油量", value: "—")
                        metricTile(title: "预估续航", value: "—")
                    }
                }

                HStack(spacing: DSSpacing.sm) {
                    metricTile(
                        title: "总里程",
                        value: vehicle.odometer.length > 0
                            ? "\(Int(vehicle.odometer.length.rounded())) km"
                            : "—"
                    )
                    metricTile(
                        title: "低油量提醒",
                        value: lowFuelStatusText,
                        valueColor: isLowFuel ? DSColor.warning : DSColor.textSecondary
                    )
                }

                Divider()
                    .overlay(DSColor.separator)

                VStack(alignment: .leading, spacing: DSSpacing.xs) {
                    HStack {
                        Text("平均油耗")
                            .dsText(DSTypography.label, color: DSColor.textTertiary)
                        Spacer()
                        Text(averageFuelEconomy == nil ? "本车不提供" : "实时通道")
                            .dsText(DSTypography.label, color: DSColor.textTertiary)
                    }

                    HStack(spacing: DSSpacing.sm) {
                        fuelEconomyTile(
                            title: "累计",
                            value: formatFuelEconomy(averageFuelEconomy?.accumulated)
                        )
                        fuelEconomyTile(
                            title: "加油后",
                            value: formatFuelEconomy(averageFuelEconomy?.afterRefuel)
                        )
                        fuelEconomyTile(
                            title: "本次",
                            value: formatFuelEconomy(averageFuelEconomy?.drive)
                        )
                    }

                    if averageFuelEconomy == nil {
                        Text("本车服务端只上报油量、续航和总里程，不提供平均油耗。")
                            .dsText(DSTypography.caption, color: DSColor.textTertiary)
                            .padding(.top, DSSpacing.xxs)
                    }
                }
            }
        }
    }

    private var isLowFuel: Bool {
        if let gas = vehicle.gasRange { return gas.percentage <= 15 }
        return false
    }

    private var lowFuelStatusText: String {
        guard vehicle.gasRange != nil else { return "—" }
        return isLowFuel ? "偏低" : "正常"
    }

    private func fuelLevelSection(title: String, percentage: Double, rangeKm: Int, isLow: Bool) -> some View {
        let clamped = max(0, min(100, percentage))
        return VStack(alignment: .leading, spacing: DSSpacing.sm) {
            HStack(alignment: .firstTextBaseline) {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text("\(Int(clamped.rounded()))")
                        .dsText(DSTypography.metricSmall)
                        .monospacedDigit()
                    Text("%")
                        .dsText(DSTypography.unit, color: DSColor.textSecondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("预估续航")
                        .dsText(DSTypography.label, color: DSColor.textTertiary)
                    Text("\(rangeKm) km")
                        .dsText(DSTypography.headline, color: DSColor.textPrimary)
                        .monospacedDigit()
                }
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(DSColor.surfaceSunken)
                    Capsule()
                        .fill(isLow ? DSColor.warning : DSColor.accent)
                        .frame(width: max(6, geo.size.width * CGFloat(clamped / 100.0)))
                }
            }
            .frame(height: 8)
            .accessibilityLabel("\(title) \(Int(clamped.rounded()))%，预估续航 \(rangeKm) 公里")
        }
    }

    private func metricTile(title: String, value: String, valueColor: Color = DSColor.textPrimary) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .dsText(DSTypography.label, color: DSColor.textTertiary)
            Text(value)
                .dsText(DSTypography.numeric, color: valueColor)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(DSSpacing.sm)
        .glassEffect(.regular, in: .rect(cornerRadius: DSRadius.inset))
    }

    private func fuelEconomyTile(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .dsText(DSTypography.label, color: DSColor.textTertiary)
            Text(value)
                .dsText(DSTypography.numeric, color: averageFuelEconomy == nil ? DSColor.textTertiary : DSColor.textPrimary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, DSSpacing.xs)
        .padding(.horizontal, DSSpacing.sm)
        .glassEffect(.regular, in: .rect(cornerRadius: DSRadius.inset))
    }

    // MARK: - 2. 日历选择器卡片（对齐原厂 DrivingInfoDetailFragment）

    private var calendarCard: some View {
        DSCard {
            VStack(alignment: .leading, spacing: DSSpacing.md) {
                HStack {
                    Button {
                        stepMonth(by: -1)
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(canGoPrevMonth ? DSColor.textPrimary : DSColor.textTertiary.opacity(0.4))
                            .frame(width: 32, height: 32)
                            .background(Circle().fill(DSColor.fillSoft))
                    }
                    .buttonStyle(.plain)
                    .disabled(!canGoPrevMonth)

                    Spacer()

                    VStack(spacing: 2) {
                        Text(monthHeaderText(displayedMonth))
                            .dsText(DSTypography.headline)
                        if loadingMonth {
                            Text("正在查询本月记录…")
                                .dsText(DSTypography.label, color: DSColor.textTertiary)
                        } else if let summary = monthSummary, summary.monthTripDayCnt > 0 {
                            Text("本月行驶 \(summary.monthTripDayCnt) 天 · \(formatKm(summary.tripDist))")
                                .dsText(DSTypography.label, color: DSColor.textSecondary)
                        }
                    }

                    Spacer()

                    Button {
                        stepMonth(by: 1)
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(canGoNextMonth ? DSColor.textPrimary : DSColor.textTertiary.opacity(0.4))
                            .frame(width: 32, height: 32)
                            .background(Circle().fill(DSColor.fillSoft))
                    }
                    .buttonStyle(.plain)
                    .disabled(!canGoNextMonth)
                }

                // 星期表头
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 6) {
                    ForEach(Self.weekdaySymbols, id: \.self) { symbol in
                        Text(symbol)
                            .dsText(DSTypography.label, color: DSColor.textTertiary)
                            .frame(maxWidth: .infinity)
                    }
                }

                // 日期网格
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 6) {
                    ForEach(Array(monthGridDays.enumerated()), id: \.offset) { _, date in
                        if let date {
                            dayCell(for: date)
                        } else {
                            Color.clear.frame(height: 36)
                        }
                    }
                }

                HStack {
                    Text("选定日期：\(selectedDateLabel)")
                        .dsText(DSTypography.caption, color: DSColor.textSecondary)
                    Spacer()
                    if !markedDayStrings.isEmpty {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(DSColor.accent)
                                .frame(width: 6, height: 6)
                            Text("有行程")
                                .dsText(DSTypography.label, color: DSColor.textTertiary)
                        }
                    }
                }
                .padding(.top, DSSpacing.xxs)
            }
        }
    }

    private func dayCell(for date: Date) -> some View {
        let isFuture = date > today
        let isSelected = Self.shanghaiCalendar.isDate(date, inSameDayAs: selectedDate)
        let dayKey = ChinaTripDateFormatter.dayString(from: date)
        let hasTrip = markedDayStrings.contains(dayKey)
        let dayNum = Self.shanghaiCalendar.component(.day, from: date)

        return Button {
            guard !isFuture else { return }
            selectedDate = date
            restoreDay()
        } label: {
            VStack(spacing: 2) {
                Text("\(dayNum)")
                    .font(.system(size: 14, weight: isSelected ? .semibold : .regular, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(
                        isSelected
                            ? DSColor.accent
                            : (isFuture ? DSColor.textTertiary.opacity(0.35) : DSColor.textPrimary)
                    )
                Circle()
                    .fill(hasTrip ? DSColor.accent : .clear)
                    .frame(width: 4, height: 4)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 36)
            .background(
                Circle()
                    .fill(isSelected ? DSColor.accentSoft : .clear)
                    .frame(width: 34, height: 34)
            )
        }
        .buttonStyle(.plain)
        .disabled(isFuture)
    }

    private var monthGridDays: [Date?] {
        guard let range = Self.shanghaiCalendar.range(of: .day, in: .month, for: displayedMonth) else {
            return []
        }
        let firstWeekday = Self.shanghaiCalendar.component(.weekday, from: displayedMonth) // 1=Sun ... 7=Sat
        let leadingEmpty = max(0, firstWeekday - 1)
        var cells: [Date?] = Array(repeating: nil, count: leadingEmpty)
        for day in range {
            if let d = Self.shanghaiCalendar.date(byAdding: .day, value: day - 1, to: displayedMonth) {
                cells.append(Self.startOfDay(for: d))
            }
        }
        return cells
    }

    // MARK: - 3. 当日行程概览与明细

    @ViewBuilder
    private var dailyTripSection: some View {
        if loadingDay && !hasDayData {
            DSLoadingView(label: "正在查询 \(selectedDateLabel) 的行程…")
        } else if let errorMessage, !hasDayData {
            DSErrorView(title: "行程查询失败", message: errorMessage) {
                Task { await reloadAll() }
            }
        } else if hasDayData {
            coreMetricsCard
            if let detail = primaryDetail {
                drivingBehaviorCard(detail)
            }
            if let trips = selectedDayRecord?.tripList, !trips.isEmpty {
                tripSegmentsCard(trips)
            }
        } else {
            DSEmptyStateView(
                icon: "car.side",
                title: lastTripRead == nil ? "当天暂无本地记录" : "当天未查到行程",
                message: selectedDateLabel + " · 选择日期后可手动查询",
                actionTitle: "查询所选日期"
            ) {
                Task { await reloadAll() }
            }
        }
    }

    /// 5 项核心指标（与原厂 UI 一致）
    private var coreMetricsCard: some View {
        let dist = primaryDetail?.tripDist ?? selectedDayRecord?.tripDist ?? 0
        let drvTime = primaryDetail?.tripDrvTime ?? selectedDayRecord?.tripDrvTime ?? 0
        let idleTime = primaryDetail?.tripIdleTime ?? selectedDayRecord?.tripIdleTime ?? 0
        let avgSpeed = primaryDetail?.tripAvgSpeed ?? selectedDayRecord?.tripAvgSpeed ?? 0
        let maxSpeed = primaryDetail?.tripMaxSpeed ?? selectedDayRecord?.tripMaxSpeed ?? 0

        return DSCardSection(title: "当日行程概览") {
            DSRow(icon: "road.lanes", title: "距离") {
                Text(formatKm(dist)).dsText(DSTypography.numeric)
            }
            DSRow(icon: "clock", title: "行驶时间") {
                Text(formatDurationMinutes(drvTime)).dsText(DSTypography.numeric, color: DSColor.textSecondary)
            }
            DSRow(icon: "pause.circle", title: "怠速时间") {
                Text(formatDurationMinutes(idleTime)).dsText(DSTypography.numeric, color: DSColor.textSecondary)
            }
            DSRow(icon: "speedometer", title: "平均速度") {
                Text(formatSpeed(avgSpeed, decimals: 1)).dsText(DSTypography.numeric, color: DSColor.textSecondary)
            }
            DSRow(icon: "gauge.with.needle.fill", title: "最高速度", showsSeparator: false) {
                Text(formatSpeed(maxSpeed, decimals: 0)).dsText(DSTypography.numeric, color: DSColor.textSecondary)
            }
        }
    }

    /// 增强 4 项（来自 tripinfo/detail 10 字段响应）
    private func drivingBehaviorCard(_ detail: ChinaTripDetail) -> some View {
        DSCardSection(title: "驾驶行为明细") {
            DSRow(icon: "list.number", title: "当日行程次数") {
                Text("\(detail.dayTripCnt) 次").dsText(DSTypography.numeric)
            }
            DSRow(icon: "exclamationmark.octagon", title: "急刹车时长") {
                Text(formatBehaviorTime(detail.tripHardBreakingTime))
                    .dsText(DSTypography.numeric, color: DSColor.textSecondary)
            }
            DSRow(icon: "hare", title: "急加速时长") {
                Text(formatBehaviorTime(detail.tripRapidAccelationTime))
                    .dsText(DSTypography.numeric, color: DSColor.textSecondary)
            }
            DSRow(icon: "flame", title: "超速时长", showsSeparator: false) {
                Text(formatBehaviorTime(detail.tripExcessiveSpeedTime))
                    .dsText(DSTypography.numeric, color: DSColor.textSecondary)
            }
        }
    }

    /// 单日分段行程列表（来自 dayTripList[].tripList）
    private func tripSegmentsCard(_ trips: [ChinaTripItem]) -> some View {
        DSCardSection(title: "分段行程（\(trips.count)）") {
            if trips.count > 1 {
                DSComparisonChart(samples: trips.enumerated().map { index, item in
                    .init(id: index, label: "第 \(index + 1) 段", value: item.tripDist)
                }, unit: "km")
            }
            ForEach(Array(trips.enumerated()), id: \.element.id) { index, item in
                let isLast = index == trips.count - 1
                VStack(spacing: 0) {
                    DisclosureGroup {
                        VStack(spacing: DSSpacing.xs) {
                            HStack {
                                Text("行驶时间")
                                    .dsText(DSTypography.caption, color: DSColor.textSecondary)
                                Spacer()
                                Text(formatDurationMinutes(item.tripDrvTime))
                                    .dsText(DSTypography.numeric, color: DSColor.textSecondary)
                            }
                            HStack {
                                Text("怠速时间")
                                    .dsText(DSTypography.caption, color: DSColor.textSecondary)
                                Spacer()
                                Text(formatDurationMinutes(item.tripIdleTime))
                                    .dsText(DSTypography.numeric, color: DSColor.textSecondary)
                            }
                            HStack {
                                Text("平均 / 最高速度")
                                    .dsText(DSTypography.caption, color: DSColor.textSecondary)
                                Spacer()
                                Text("\(formatSpeed(item.tripAvgSpeed, decimals: 1)) · \(formatSpeed(item.tripMaxSpeed, decimals: 0))")
                                    .dsText(DSTypography.numeric, color: DSColor.textSecondary)
                            }
                        }
                        .padding(.top, DSSpacing.xs)
                        .padding(.bottom, DSSpacing.sm)
                    } label: {
                        HStack {
                            Text(segmentTimeLabel(item, index: index))
                                .dsText(DSTypography.rowLabel)
                            Spacer()
                            Text(formatKm(item.tripDist))
                                .dsText(DSTypography.numeric, color: DSColor.accent)
                        }
                        .padding(.vertical, DSSpacing.xs)
                    }
                    .tint(DSColor.textTertiary)

                    if !isLast {
                        Rectangle()
                            .fill(DSColor.separator)
                            .frame(height: 1 / UIScreen.main.scale)
                    }
                }
            }
        }
    }

    // MARK: - Data Loading

    private func stepMonth(by delta: Int) {
        guard let next = Self.shanghaiCalendar.date(byAdding: .month, value: delta, to: displayedMonth) else {
            return
        }
        let clamped = max(minMonth, min(maxMonth, Self.startOfMonth(for: next)))
        guard clamped != displayedMonth else { return }
        displayedMonth = clamped
        selectedDate = clamped == maxMonth ? today : clamped
        restoreMonth()
        restoreDay()
    }

    private func restoreMonth() {
        let key = "month-" + ChinaTripDateFormatter.monthString(from: displayedMonth)
        monthSummary = vehicle.offlinePages.load(key, as: Summary.self)?.value.value
    }

    private func restoreDay() {
        let day = ChinaTripDateFormatter.dayString(from: selectedDate)
        let summary = vehicle.offlinePages.load("day-" + day, as: Summary.self)
        let details = vehicle.offlinePages.load("details-" + day, as: [ChinaTripDetail].self)
        daySummary = summary?.value.value
        tripDetails = details?.value ?? []
        errorMessage = nil
        lastTripRead = [summary?.date, details?.date].compactMap { $0 }.min()
    }

    private func reloadAll() async {
        guard !loadingDay, !loadingMonth else { return }
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await loadMonth() }
            group.addTask { await loadSelectedDay() }
        }
    }

    @MainActor
    private func loadMonth() async {
        guard let account = vehicle.account else { return }
        loadingMonth = true
        defer { loadingMonth = false }
        let monthStr = ChinaTripDateFormatter.monthString(from: displayedMonth)
        do {
            let result = try await account.fetchChinaTripSummary(
                vin: vehicle.vin,
                month: monthStr,
                modelContext: modelContext
            )
            guard monthStr == ChinaTripDateFormatter.monthString(from: displayedMonth) else { return }
            monthSummary = result
            vehicle.offlinePages.save(Summary(value: result), as: "month-" + monthStr)
        } catch {
            // Keep the matching month's last successful markers.
        }
    }

    @MainActor
    private func loadSelectedDay() async {
        guard let account = vehicle.account else {
            errorMessage = "账号未就绪"
            return
        }
        loadingDay = true
        errorMessage = nil
        defer { loadingDay = false }

        let day = selectedDate
        let dayStr = ChinaTripDateFormatter.dayString(from: day)
        var firstError: String?

        do {
            let result = try await account.fetchChinaTripSummary(
                vin: vehicle.vin,
                day: dayStr,
                modelContext: modelContext
            )
            guard selectedDate == day else { return }
            daySummary = result
            vehicle.offlinePages.save(Summary(value: result), as: "day-" + dayStr)
            vehicle.offlinePages.save(day, as: "tripSelection")
            lastTripRead = .now
        } catch is CancellationError {
            return
        } catch {
            guard selectedDate == day else { return }
            firstError = error.localizedDescription
        }

        do {
            let result = try await account.fetchChinaTripDetail(
                vin: vehicle.vin,
                day: dayStr,
                modelContext: modelContext
            )
            guard selectedDate == day else { return }
            tripDetails = result
            vehicle.offlinePages.save(result, as: "details-" + dayStr)
            vehicle.offlinePages.save(day, as: "tripSelection")
            lastTripRead = .now
        } catch is CancellationError {
            return
        } catch {
            guard selectedDate == day else { return }
            if firstError == nil {
                firstError = error.localizedDescription
            }
        }

        // 若接口成功返回空数据（本车实测状态），不把 errorMessage 设为错误
        if primaryDetail == nil && selectedDayRecord == nil {
            errorMessage = firstError
        }
    }

    // MARK: - Formatters

    private var selectedDateLabel: String {
        ChinaDisplayTime.day(selectedDate)
    }

    private func monthHeaderText(_ date: Date) -> String {
        let comps = Self.shanghaiCalendar.dateComponents([.year, .month], from: date)
        return "\(comps.year ?? 0)年\(comps.month ?? 0)月"
    }

    private func formatKm(_ km: Double) -> String {
        String(format: "%.1f km", km)
    }

    private func formatSpeed(_ kmh: Double, decimals: Int) -> String {
        String(format: "%.\(decimals)f km/h", kmh)
    }

    /// CCSP tripDrvTime / tripIdleTime 单位为分钟
    private func formatDurationMinutes(_ minutes: Int) -> String {
        let m = max(0, minutes)
        if m >= 60 {
            let h = m / 60
            let rem = m % 60
            return rem == 0 ? "\(h) 小时" : "\(h) 小时 \(rem) 分"
        }
        return "\(m) 分钟"
    }

    private func formatBehaviorTime(_ value: Double) -> String {
        if value <= 0 { return "0 秒" }
        if value.rounded() == value {
            return "\(Int(value)) 秒"
        }
        return String(format: "%.1f 秒", value)
    }

    private func formatFuelEconomy(_ value: Double?) -> String {
        guard let value, value > 0 else { return "—" }
        return String(format: "%.1f", value)
    }

    private func segmentTimeLabel(_ item: ChinaTripItem, index: Int) -> String {
        if let start = formatHHMMSS(item.tripStartTime), let end = formatHHMMSS(item.tripEndTime) {
            return "\(start) – \(end)"
        }
        if let time = formatHHMMSS(item.tripTime) {
            return time
        }
        return "行程 \(index + 1)"
    }

    private func formatHHMMSS(_ raw: String?) -> String? {
        guard let raw, raw.count >= 4 else { return nil }
        let hh = raw.prefix(2)
        let mm = raw.dropFirst(2).prefix(2)
        return "\(hh):\(mm)"
    }
}
