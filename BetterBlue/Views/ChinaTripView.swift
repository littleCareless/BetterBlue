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
    @State private var summaryRead: Date?
    @State private var detailRead: Date?
    @State private var monthRead: Date?
    @State private var monthFailed = false
    @State private var showDuration = false
    @Environment(\.dynamicTypeSize) private var typeSize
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
        let month = ChinaTripDateFormatter.monthString(from: displayedMonth)
        return Set((monthSummary?.tripDayList ?? []).compactMap { record in
            let day = record.tripDayInMonth.filter(\.isNumber)
            guard day.count == 8, day.hasPrefix(month), record.tripCntDay != 0 else { return nil }
            return day
        })
    }

    // Only a sole undated record can inherit its request date.
    private func matchingDay<Record>(_ records: [Record], by key: KeyPath<Record, String>) -> Record? {
        guard !records.isEmpty else { return nil }
        let target = ChinaTripDateFormatter.dayString(from: selectedDate)
        if records.count == 1, let only = records.first, only[keyPath: key].isEmpty { return only }
        return records.first { $0[keyPath: key].filter(\.isNumber) == target }
    }

    private var selectedDayRecord: ChinaTripDayRecord? {
        matchingDay(daySummary?.dayTripList ?? [], by: \.tripDay)
    }

    private var primaryDetail: ChinaTripDetail? {
        matchingDay(tripDetails, by: \.tripDay)
    }

    private var mismatchedDate: Bool {
        (primaryDetail == nil && !tripDetails.isEmpty) ||
        (selectedDayRecord == nil && daySummary?.dayTripList.isEmpty == false)
    }

    private var hasDayData: Bool {
        primaryDetail != nil || selectedDayRecord != nil
    }

    var body: some View {
        if vehicle.account?.brandEnum == .fake {
            DSPage {
                fuelOverviewCard
                DSCardSection(title: "行程记录") {
                    Text("模拟车辆只显示本地油量、续航和里程。关联实车后，可在这里按日或按月查看行程。")
                        .font(.subheadline).foregroundStyle(DSColor.textSecondary)
                }
                NavigationLink {
                    FakeVehicleDetailView(vehicle: vehicle)
                } label: {
                    Label("编辑模拟状态", systemImage: "slider.horizontal.3")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.glass)
            }
            .navigationTitle("行程与油耗")
            .navigationBarTitleDisplayMode(.inline)
        } else {
            connectedTrips
        }
    }

    private var connectedTrips: some View {
        DSPage {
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

    // MARK: - Vehicle readings, independent of the selected trip date

    private var fuelOverviewCard: some View {
        DSCard {
            VStack(alignment: .leading, spacing: DSSpacing.sm) {
                Label(vehicle.account?.brandEnum == .fake ? "模拟车辆 · 本地记录" : "车辆最近状态", systemImage: "fuelpump.fill")
                    .font(.headline).accessibilityAddTraits(.isHeader)
                let percent = vehicle.cabinStatus?.fuelPercent ?? vehicle.gasRange?.percentage
                FuelReadings(percent: percent, range: vehicle.gasRange?.range, updated: vehicle.syncDate)
                let odometer = vehicle.odometer
                let km = odometer.units.convert(odometer.length, to: .kilometers)
                DSInfoRow("总里程", value: km.isFinite && km > 0 ? odometer.units.format(odometer.length, to: .kilometers) : "暂无数据")
                if vehicle.isChinaKia, let warning = vehicle.cabinStatus?.kiaReadings?.first(where: { $0.title == "燃油不足" }) {
                    DSInfoRow("上报油量提醒", value: warning.value, symbol: "fuelpump", warning: warning.warningIcon != nil)
                }
                DSHairlineDivider()
                if let economy = averageFuelEconomy {
                    Text("上次上报的平均油耗").font(.subheadline.weight(.medium))
                    DSInfoRow("累计", value: formatFuelEconomy(economy.accumulated))
                    DSInfoRow("加油后", value: formatFuelEconomy(economy.afterRefuel))
                    DSInfoRow("本次", value: formatFuelEconomy(economy.drive))
                } else {
                    Text("暂无车辆平均油耗。可在「燃油与续航」连续记录两次加满，估算区间油耗。")
                        .font(.footnote).foregroundStyle(DSColor.textSecondary)
                }
            }
        }
    }

    // MARK: - 2. 日历选择器卡片（对齐原厂 DrivingInfoDetailFragment）

    private func monthButton(by delta: Int) -> some View {
        let previous = delta < 0
        let enabled = previous ? canGoPrevMonth : canGoNextMonth
        return Button {
            stepMonth(by: delta)
        } label: {
            Image(systemName: previous ? "chevron.left" : "chevron.right")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(enabled ? DSColor.textPrimary : DSColor.textTertiary)
                .frame(width: 44, height: 44)
                .background(Circle().fill(DSColor.fillSoft))
        }
        .buttonStyle(DSPressStyle())
        .disabled(!enabled)
        .accessibilityLabel(previous ? "上个月" : "下个月")
        .accessibilityValue(monthHeaderText(displayedMonth))
    }

    private var monthHeader: some View {
        let title = Text(monthHeaderText(displayedMonth))
            .dsText(DSTypography.headline)
            .accessibilityAddTraits(.isHeader)
        return ViewThatFits(in: .horizontal) {
            HStack {
                monthButton(by: -1)
                title.fixedSize().frame(maxWidth: .infinity)
                monthButton(by: 1)
            }
            VStack {
                title.multilineTextAlignment(.center)
                HStack {
                    monthButton(by: -1)
                    Spacer()
                    monthButton(by: 1)
                }
            }
        }
    }

    private var calendarCard: some View {
        DSCard(padding: DSSpacing.md) {
            VStack(alignment: .leading, spacing: DSSpacing.sm) {
                monthHeader
                if loadingMonth {
                    ProgressView("正在查询月统计…")
                } else if let summary = monthSummary {
                    let days = summary.monthTripDayCnt
                    let distance = formatKm(summary.tripDist)
                    Text((days >= 0 ? "本月行驶 \(days) 天 · 里程 " : "本月里程 ") + distance)
                        .dsText(DSTypography.caption, color: DSColor.textSecondary)
                }

                if monthFailed {
                    Label(monthRead == nil ? "月份查询失败，行程标记不可用。" : "月份查询失败，保留上次记录。",
                          systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(DSColor.warning)
                }
                if let monthRead {
                    if monthSummary == nil && !monthFailed {
                        Text("本月查询未返回行程标记。")
                            .font(.footnote).foregroundStyle(DSColor.textSecondary)
                    }
                    Text("月统计查询于 " + ChinaDisplayTime.compact(monthRead))
                        .font(.caption).foregroundStyle(DSColor.textSecondary)
                } else if !loadingMonth && !monthFailed {
                    Text("本月暂无本地统计，下拉可查询。").font(.footnote).foregroundStyle(DSColor.textSecondary)
                }

                daySelector
                selectedDayHeader
                    .frame(minHeight: 44)
                if let summaryRead {
                    Text("日汇总查询于 " + ChinaDisplayTime.compact(summaryRead))
                        .font(.caption).foregroundStyle(DSColor.textSecondary)
                }
                if let detailRead {
                    Text("驾驶明细查询于 " + ChinaDisplayTime.compact(detailRead))
                        .font(.caption).foregroundStyle(DSColor.textSecondary)
                }
                if loadingDay && hasDayData {
                    ProgressView("正在更新行程…")
                } else if hasDayData {
                    Text("选择日期先查看本地记录，下拉更新当日行程及月统计。")
                        .font(.footnote).foregroundStyle(DSColor.textSecondary)
                }
            }
        }
        .sensoryFeedback(.selection, trigger: restored ? selectedDate : nil) { old, new in
            old != nil && old != new
        }
    }

    private var selectedDayHeader: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: DSSpacing.xxs))
            : AnyLayout(HStackLayout(spacing: DSSpacing.xs))
        return layout {
            Text("已选 " + selectedDateLabel + (selectedDate == today ? " · 今天" : ""))
                .dsText(DSTypography.caption, color: DSColor.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            if selectedDate != today {
                Button {
                    selectDay(today)
                } label: {
                    Text("回到今天")
                        .font(.subheadline.weight(.medium))
                        .fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: true)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(DSPressStyle())
                .foregroundStyle(DSColor.accent)
                .accessibilityHint("查看今天的本地记录")
            }
        }
    }

    @ViewBuilder
    private var daySelector: some View {
        let days = monthGridDays
        let marked = markedDayStrings
        let month = ChinaTripDateFormatter.monthString(from: displayedMonth)
        let menu = Menu {
            Picker("选择日期", selection: Binding(get: { selectedDate }, set: { selectDay($0) })) {
                ForEach(days.compactMap { $0 }.filter { $0 <= today }, id: \.self) { day in
                    let number = Self.shanghaiCalendar.component(.day, from: day)
                    let hasTrip = marked.contains(month + String(format: "%02d", number))
                    Text(ChinaDisplayTime.day(day, year: false) + (hasTrip ? " · 有行程" : "")).tag(day)
                }
            }
            .pickerStyle(.inline)
        } label: {
            Label("选择日期", systemImage: "calendar")
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityValue(selectedDateLabel)
        .accessibilityHint("查看所选日期的本地记录")
        if typeSize.isAccessibilitySize {
            menu
        } else {
            // Seven independent 44-point targets, or the same menu as large type.
            ViewThatFits(in: .horizontal) {
                dayGrid(days, marked: marked, month: month).frame(minWidth: 7 * 44)
                menu
            }
        }
    }

    private func dayGrid(_ days: [Date?], marked: Set<String>, month: String) -> some View {
        let columns = Array(repeating: GridItem(.flexible(minimum: 44), spacing: 0), count: 7)
        return VStack(alignment: .trailing, spacing: DSSpacing.xxs) {
            LazyVGrid(columns: columns, spacing: 2) {
                ForEach(Self.weekdaySymbols, id: \.self) { symbol in
                    Text(symbol)
                        .dsText(DSTypography.label, color: DSColor.textSecondary)
                        .frame(maxWidth: .infinity)
                        .accessibilityHidden(true)
                }
                ForEach(Array(days.enumerated()), id: \.offset) { _, date in
                    if let date {
                        let number = Self.shanghaiCalendar.component(.day, from: date)
                        dayCell(for: date, dayNum: number, hasTrip: marked.contains(month + String(format: "%02d", number)))
                    } else {
                        Color.clear.frame(height: 44).accessibilityHidden(true)
                    }
                }
            }
            if !marked.isEmpty {
                HStack(spacing: DSSpacing.xxs) {
                    Circle().fill(DSColor.accent).frame(width: 6, height: 6)
                    Text("有行程").dsText(DSTypography.label, color: DSColor.textSecondary)
                }
                .accessibilityHidden(true)
            }
        }
    }

    private func dayCell(for date: Date, dayNum: Int, hasTrip: Bool) -> some View {
        let isFuture = date > today
        let isSelected = Self.shanghaiCalendar.isDate(date, inSameDayAs: selectedDate)
        let weekday = Self.weekdaySymbols[Self.shanghaiCalendar.component(.weekday, from: date) - 1]
        let spokenDate = (date == today ? "今天，" : "") + ChinaDisplayTime.day(date) + " 星期" + weekday

        return Button {
            selectDay(date)
        } label: {
            VStack(spacing: 2) {
                Text("\(dayNum)")
                    .font(.system(.subheadline, design: .rounded, weight: isSelected ? .semibold : .regular))
                    .lineLimit(1).minimumScaleFactor(0.6)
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
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .background(
                Circle()
                    .fill(isSelected ? DSColor.accentSoft : .clear)
                    .frame(maxWidth: 40, maxHeight: 40)
            )
        }
        .buttonStyle(DSPressStyle())
        .disabled(isFuture)
        .accessibilityHidden(isFuture)
        .accessibilityLabel(spokenDate)
        .accessibilityValue(Text(hasTrip ? "有行程" : ""))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityHint("查看这一天的本地记录")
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
        if mismatchedDate {
            Label("返回的部分记录与所选日期不符，已略过。", systemImage: "exclamationmark.triangle")
                .font(.footnote).foregroundStyle(DSColor.warning)
        }
        if loadingDay && !hasDayData {
            DSLoadingView(label: "正在查询行程…")
        } else if let errorMessage, !hasDayData {
            DSErrorView(title: "行程查询失败", message: errorMessage) {
                Task { await reloadAll() }
            }
        } else if hasDayData {
            if let errorMessage {
                Label("行程未能全部更新，可能包含上次记录。\n" + errorMessage, systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(DSColor.warning)
            }
            coreMetricsCard
            if let detail = primaryDetail {
                drivingBehaviorCard(detail)
            }
            if let trips = selectedDayRecord?.tripList, !trips.isEmpty {
                tripSegmentsCard(trips).id(selectedDate)
            }
        } else {
            DSEmptyStateView(
                icon: "car.side",
                title: summaryRead == nil && detailRead == nil ? "当天暂无本地记录" : "当天未查到行程",
                message: selectedDateLabel + " · 选择日期后可手动查询",
                actionTitle: "查询所选日期"
            ) {
                Task { await reloadAll() }
            }
        }
    }

    private var coreMetricsCard: some View {
        let detail = primaryDetail
        let record = selectedDayRecord
        // Fill gaps only from a summary for this same day. A reported zero
        // in the detailed record takes priority over a non-zero summary.
        func reported<T: SignedNumeric & Comparable>(_ primary: T?, _ summary: T?) -> T {
            if let primary, primary >= 0 { return primary }
            return summary ?? -1
        }
        let count = reported(detail?.dayTripCnt, record?.dayTripCnt)
        let dist = reported(detail?.tripDist, record?.tripDist)
        let drvTime = reported(detail?.tripDrvTime, record?.tripDrvTime)
        let idleTime = reported(detail?.tripIdleTime, record?.tripIdleTime)
        let avgSpeed = reported(detail?.tripAvgSpeed, record?.tripAvgSpeed)
        let maxSpeed = reported(detail?.tripMaxSpeed, record?.tripMaxSpeed)

        return DSInfoGroup(ChinaDisplayTime.day(selectedDate, year: false) + "行程概览") {
            DSInfoRow("距离", value: formatKm(dist), symbol: "road.lanes", active: dist.isFinite && dist >= 0)
            DSInfoRow("当日行程次数", value: count >= 0 ? "\(count) 次" : "暂无数据", symbol: "list.number")
            DSInfoRow("行驶时间", value: formatDurationMinutes(drvTime))
            DSInfoRow("怠速时间", value: formatDurationMinutes(idleTime), symbol: "pause.circle")
            DSInfoRow("平均速度", value: formatSpeed(avgSpeed, decimals: 1), symbol: "speedometer")
            DSInfoRow("最高速度", value: formatSpeed(maxSpeed, decimals: 0), symbol: "gauge.with.needle.fill")
        }
    }

    private func drivingBehaviorCard(_ detail: ChinaTripDetail) -> some View {
        DSInfoGroup("驾驶行为明细") {
            DSInfoRow("急刹车时长", value: formatBehaviorTime(detail.tripHardBreakingTime))
            DSInfoRow("急加速时长", value: formatBehaviorTime(detail.tripRapidAccelationTime))
            DSInfoRow("超速时长", value: formatBehaviorTime(detail.tripExcessiveSpeedTime), symbol: "speedometer")
        }
    }

    private func tripSegmentsCard(_ trips: [ChinaTripItem]) -> some View {
        DSCardSection(title: "分段行程（\(trips.count)）") {
            if trips.count > 1 {
                if typeSize.isAccessibilitySize {
                    Toggle("按行驶时间对比", isOn: $showDuration)
                } else {
                    Picker("分段对比指标", selection: $showDuration) {
                        Text("距离").tag(false)
                        Text("行驶时间").tag(true)
                    }.pickerStyle(.segmented)
                }
                DSComparisonChart(samples: trips.enumerated().map { index, item in
                    .init(id: index, label: "第 \(index + 1) 段",
                          value: showDuration ? Double(item.tripDrvTime) : item.tripDist)
                }, unit: showDuration ? "分钟" : "km")
                .id(showDuration)
            }
            ForEach(Array(trips.enumerated()), id: \.offset) { index, item in
                if index > 0 { DSHairlineDivider() }
                DisclosureGroup {
                    DSInfoRow("行驶时间", value: formatDurationMinutes(item.tripDrvTime))
                    DSInfoRow("怠速时间", value: formatDurationMinutes(item.tripIdleTime), symbol: "pause.circle")
                    DSInfoRow("平均速度", value: formatSpeed(item.tripAvgSpeed, decimals: 1), symbol: "speedometer")
                    DSInfoRow("最高速度", value: formatSpeed(item.tripMaxSpeed, decimals: 0), symbol: "gauge.with.needle.fill")
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("第 \(index + 1) 段").font(.caption).foregroundStyle(DSColor.textSecondary)
                        DSInfoRow(segmentTimeLabel(item), value: formatKm(item.tripDist),
                                  symbol: "road.lanes", active: item.tripDist.isFinite && item.tripDist >= 0)
                    }
                    .padding(.vertical, DSSpacing.xs)
                }
                .tint(DSColor.textSecondary)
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
        selectDay(clamped == maxMonth ? today : clamped)
    }

    private func selectDay(_ date: Date) {
        guard date != selectedDate, date >= minMonth, date <= today else { return }
        let month = Self.startOfMonth(for: date)
        if month != displayedMonth {
            displayedMonth = month
            restoreMonth()
        }
        selectedDate = date
        restoreDay()
    }

    private func restoreMonth() {
        let key = "month-" + ChinaTripDateFormatter.monthString(from: displayedMonth)
        let saved = vehicle.offlinePages.load(key, as: Summary.self)
        monthSummary = saved?.value.value
        monthRead = saved?.date
        monthFailed = false
    }

    private func restoreDay() {
        let day = ChinaTripDateFormatter.dayString(from: selectedDate)
        let summary = vehicle.offlinePages.load("day-" + day, as: Summary.self)
        let details = vehicle.offlinePages.load("details-" + day, as: [ChinaTripDetail].self)
        daySummary = summary?.value.value
        tripDetails = details?.value ?? []
        errorMessage = nil
        summaryRead = summary?.date
        detailRead = details?.date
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
            monthFailed = false
            monthRead = .now
            vehicle.offlinePages.save(Summary(value: result), as: "month-" + monthStr)
        } catch is CancellationError {
            return
        } catch {
            guard monthStr == ChinaTripDateFormatter.monthString(from: displayedMonth) else { return }
            monthFailed = true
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
            summaryRead = .now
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
            detailRead = .now
        } catch is CancellationError {
            return
        } catch {
            guard selectedDate == day else { return }
            if firstError == nil {
                firstError = error.localizedDescription
            }
        }

        errorMessage = firstError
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
        guard km.isFinite, km >= 0 else { return "暂无数据" }
        return String(format: "%.1f km", km)
    }

    private func formatSpeed(_ kmh: Double, decimals: Int) -> String {
        guard kmh.isFinite, kmh >= 0 else { return "暂无数据" }
        return String(format: "%.\(decimals)f km/h", kmh)
    }

    /// CCSP tripDrvTime / tripIdleTime 单位为分钟
    private func formatDurationMinutes(_ minutes: Int) -> String {
        guard minutes >= 0 else { return "暂无数据" }
        if minutes >= 60 {
            let h = minutes / 60
            let rem = minutes % 60
            return rem == 0 ? "\(h) 小时" : "\(h) 小时 \(rem) 分"
        }
        return "\(minutes) 分钟"
    }

    private func formatBehaviorTime(_ value: Double) -> String {
        guard value.isFinite, value >= 0 else { return "暂无数据" }
        return value.formatted(.number.precision(.fractionLength(0...1))) + " 秒"
    }

    private func formatFuelEconomy(_ value: Double?) -> String {
        guard let value, value.isFinite, value > 0 else { return "暂无数据" }
        return String(format: "%.1f", value)
    }

    private func segmentTimeLabel(_ item: ChinaTripItem) -> String {
        let start = formatHHMMSS(item.tripStartTime)
        let end = formatHHMMSS(item.tripEndTime)
        if let start, let end {
            return "\(start) – \(end)"
        }
        if let time = formatHHMMSS(item.tripTime) {
            return time
        }
        if let start { return "出发 " + start }
        if let end { return "结束 " + end }
        return "时间未提供"
    }

    private func formatHHMMSS(_ raw: String?) -> String? {
        guard let raw, raw.count == 4 || raw.count == 6, raw.allSatisfy(\.isNumber),
              let hour = Int(raw.prefix(2)), hour < 24,
              let minute = Int(raw.dropFirst(2).prefix(2)), minute < 60 else { return nil }
        if raw.count == 6 {
            guard let second = Int(raw.suffix(2)), second < 60 else { return nil }
        }
        let hh = raw.prefix(2)
        let mm = raw.dropFirst(2).prefix(2)
        return "\(hh):\(mm)"
    }
}
