//
//  VehicleStatusDetailView.swift
//  车况页（内部 / 车窗 / 外部三分类）
//

import BetterBlueKit
import SwiftData
import SwiftUI

enum VehicleStatusTab: String, CaseIterable, Identifiable {
    case inside = "内部"
    case windows = "车窗"
    case outside = "外部"

    var id: String { rawValue }
}

struct VehicleStatusDetailView: View {
    let vehicle: BBVehicle

    @Environment(\.modelContext) private var modelContext
    @State private var selectedTab: VehicleStatusTab = .inside
    @State private var selectionAlert: String?
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var offsets: [VehicleStatusTab: CGFloat] = [:]
    @State private var positions = Dictionary(uniqueKeysWithValues:
        VehicleStatusTab.allCases.map { ($0, ScrollPosition(edge: .top)) })

    private func scrollDiagram(to y: CGFloat) {
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.3)) {
            positions[selectedTab]?.scrollTo(y: y)
        }
    }

    #if DEBUG
    @MainActor private static var hasCapturedEvidence = false
    #endif

    @State private var needsPIN = false
    private let refreshCoordinator = VehicleRefreshCoordinator.shared

    private var style: CabinBodyStyle { vehicle.cabinBodyStyle }

    private var features: Set<String> {
        Set(vehicle.cabinFeatureNames ?? [])
    }

    private var showsRearWindowHeat: Bool {
        if !vehicle.isChinaKia { return vehicle.cabinStatus?.rearWindowHeating != nil }
        if vehicle.cabinFeatureNames == nil { return true }
        return features.contains(KiaCabinFeature.rearWindow.rawValue)
    }

    private var showsSteeringHeat: Bool {
        !vehicle.isChinaKia || features.contains(KiaCabinFeature.steering.rawValue)
    }

    private var showsMirrorHeat: Bool {
        if !vehicle.isChinaKia { return vehicle.cabinStatus?.mirrorHeating != nil }
        return features.contains(KiaCabinFeature.mirrors.rawValue)
    }

    private var supportedSeats: [(KiaCabinFeature, String, String, CGFloat, CGFloat)] {
        guard !vehicle.isChinaKia || vehicle.cabinFeatureNames != nil else { return [] }
        return style.seats.filter { features.contains($0.0.rawValue) }
    }

    private var engineRunning: Bool? {
        vehicle.cabinStatus?.engineOn ?? vehicle.engineOn
    }

    private var defrostOn: Bool? {
        vehicle.isChinaKia ? vehicle.cabinStatus?.defrostOn : vehicle.climateStatus?.defrostOn
    }

    private var steeringHeatOn: Bool? {
        vehicle.isChinaKia ? vehicle.cabinStatus?.steeringWheelHeatingOn : vehicle.climateStatus?.steeringWheelHeatingOn
    }

    private var rearWindowHeatOn: Bool? {
        vehicle.cabinStatus?.rearWindowHeating
    }

    private var mirrorHeatOn: Bool? {
        vehicle.cabinStatus?.mirrorHeating
    }

    private var lockText: String {
        switch vehicle.lockStatus {
        case .locked: return "已上锁"
        case .unlocked: return "未上锁"
        default: return "未知"
        }
    }

    private var isRefreshing: Bool {
        refreshCoordinator.state(for: vehicle).refreshing
    }

    @ViewBuilder
    private func chinaReadings(warnings: Bool) -> some View {
        if vehicle.isChinaKia, let readings = vehicle.cabinStatus?.kiaReadings {
            let rows = readings.filter { row in
                if warnings { return row.warningIcon != nil }
                return row.warningIcon == nil && (row.activeIcon != nil ||
                    ["智能钥匙电池", "变速箱条件", "休眠模式检查", "雨刷除冰", "制动油", "发动机机油", "玻璃水", "燃油不足"].contains(row.title))
            }
            if !rows.isEmpty {
                DSCardSection(title: warnings ? "车辆提示" : "车辆读数") {
                    ForEach(rows) { row in
                        chinaReadingRow(row, last: rows.last?.id == row.id)
                    }
                }
            }
        }
    }

    private func chinaReadingRow(_ row: KiaVehicleReading, last: Bool) -> some View {
        let icon = row.warningIcon ?? row.activeIcon ?? DSInfoRow.icon(for: row.title)
        let tint: Color = row.warningIcon != nil ? DSColor.warning :
            (row.activeIcon == nil ? DSColor.textSecondary : DSColor.accent)
        return statusRow(icon: icon, title: row.title, value: row.value, tint: tint, last: last)
    }

    private func categoryBar(header: CGFloat) -> some View {
        HStack(spacing: DSSpacing.sm) {
            Picker("车况分类", selection: $selectedTab) {
                ForEach(VehicleStatusTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityHint("也可以左右滑动车图或下方列表切换分类")

            if header > 0 {
                let collapsed = (offsets[selectedTab] ?? 0) >= header * 0.5
                Button {
                    scrollDiagram(to: collapsed ? 0 : header)
                } label: {
                    HStack(spacing: DSSpacing.xxs) {
                        Image(systemName: collapsed ? "chevron.down" : "chevron.up")
                        if !typeSize.isAccessibilitySize {
                            Text(collapsed ? "展开" : "收起").fixedSize()
                        }
                    }
                    .dsText(DSTypography.caption.weight(.medium), color: DSColor.accent)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(DSPressStyle())
                .accessibilityLabel(collapsed ? "展开车图" : "收起车图")
                .accessibilityHint(collapsed ? "回到当前分类顶部" : "显示更多车况详情")
            }
        }
        .padding(.horizontal, DSSpacing.pageMargin)
        .frame(minHeight: 44)
    }

    var body: some View {
        GeometryReader { bounds in
            let wide = bounds.size.width > bounds.size.height && bounds.size.width >= 540
            let height = min(480, max(256, (bounds.size.height - 44) * (typeSize.isAccessibilitySize ? 0.42 : 0.52)))
            let header = wide ? 0 : height + DSSpacing.xs
            VStack(spacing: 0) {
                categoryBar(header: header)
                GeometryReader { proxy in
                    if wide {
                        HStack(spacing: 0) {
                            ScrollView {
                                carDiagram(header: 0).frame(height: max(256, proxy.size.height))
                            }
                            .scrollBounceBehavior(.basedOnSize)
                            .frame(width: max(224, bounds.size.width * 0.4))
                            .padding(.leading, DSSpacing.pageMargin)
                            informationPages(header: 0, viewport: proxy.size.height)
                        }
                    } else {
                        let offset = min(header, offsets[selectedTab] ?? 0)
                        let progress = offset / header
                        // Keep the scroll viewport fixed. Resizing it on every scroll
                        // event would change the offset again near the end of a page.
                        ZStack(alignment: .top) {
                            informationPages(header: header, viewport: proxy.size.height)
                            carDiagram(header: header)
                                .padding(.horizontal, DSSpacing.pageMargin)
                                .frame(height: height)
                                .scaleEffect(reduceMotion ? 1 : 1 - progress * 0.12, anchor: .top)
                                .opacity(reduceMotion ? 1 : 1 - progress * progress)
                                .offset(y: -offset)
                                .allowsHitTesting(progress < 0.98)
                                .accessibilityHidden(progress >= 0.98)
                        }
                        .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
                        // A translated marker must not intercept taps on the fixed category bar.
                        .contentShape(Rectangle())
                        .clipped()
                        #if DEBUG
                        .task {
                            guard ProcessInfo.processInfo.arguments.contains("-CheckStatusCollapse") else { return }
                            try? await Task.sleep(for: .milliseconds(700))
                            scrollDiagram(to: header)
                            try? await Task.sleep(for: .milliseconds(900))
                            NSLog("[Collapse] hidden=%.0f expected=%.0f", offsets[selectedTab] ?? 0, header)
                            scrollDiagram(to: 0)
                            try? await Task.sleep(for: .milliseconds(900))
                            NSLog("[Collapse] restored=%.0f", offsets[selectedTab] ?? 0)
                        }
                        #endif
                    }
                }
                .padding(.bottom, DSSpacing.xs)
            }
        }
        .clipped()
        .background(DSPageBackdrop())
        .navigationTitle("车况")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await triggerManualRefresh() }
                } label: {
                    if isRefreshing {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .buttonStyle(DSPressStyle())
                .disabled(isRefreshing)
                .accessibilityLabel(isRefreshing ? "正在刷新车况" : "刷新车况")
            }
        }
        .task(id: vehicle.regId) {
            #if DEBUG
            if !BetterBlueApp.offlineReview, ProcessInfo.processInfo.arguments.contains("k5-status-evidence"),
               vehicle.isChinaKia, let account = vehicle.account,
               !KiaChinaAPIClient.isBatteryProtected(accountId: vehicle.accountId),
               !Self.hasCapturedEvidence {
                Self.hasCapturedEvidence = true
                _ = try? await account.fetchChinaVehicleProfile(vin: vehicle.vin, modelContext: modelContext)
                guard !Task.isCancelled, !KiaChinaAPIClient.isBatteryProtected(accountId: vehicle.accountId) else { return }
                await triggerManualRefresh()
                return
            }
            #endif
        }
        .chinaPINPrompt($needsPIN, vehicle: vehicle)
        .alert(selectionAlert ?? "", isPresented: Binding(
            get: { selectionAlert != nil },
            set: { if !$0 { selectionAlert = nil } }
        )) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text(reportCaption(at: .now, exact: true).text)
        }
    }

    // MARK: - Header

    // The time of a successful query cannot establish when the car reported.
    private func reportCaption(at now: Date, exact: Bool = false) -> (text: String, caution: Bool) {
        func timestamp(_ date: Date) -> String {
            exact ? ChinaDisplayTime.record(date, seconds: true) : ChinaDisplayTime.compact(date, now: now)
        }
        if vehicle.account?.brandEnum == .fake {
            return ("本地模拟" + (vehicle.syncDate.map { " · " + timestamp($0) } ?? ""), false)
        }
        guard let report = vehicle.syncDate else {
            guard let fetched = vehicle.lastSuccessfulStatusFetch ?? vehicle.lastUpdated else {
                return ("暂无车辆上报", false)
            }
            return ("上报时间未知 · 上次获取 " + timestamp(fetched), true)
        }
        let time = "车辆上报 " + timestamp(report)
        if vehicle.isChinaKia {
            switch VehiclePresenceResolver.presence(lastReportedAt: report, engineOn: engineRunning, now: now) {
            case .stale: return ("数据可能已过期 · " + time, true)
            case .offline: return ("历史数据 · " + time, true)
            case .live, .unknown: break
            }
        } else if refreshCoordinator.isStale(vehicle, now: now) {
            return ("待更新 · " + time, true)
        }
        return (time, false)
    }

    private var statusHeader: some View {
        TimelineView(.everyMinute) { context in
            let report = reportCaption(at: context.date)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: DSSpacing.xs) {
                    vehicleName.fixedSize()
                    Spacer(minLength: 0)
                    reportLabel(report).fixedSize()
                }
                VStack(alignment: .leading, spacing: DSSpacing.xxs) {
                    vehicleName
                    reportLabel(report)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var vehicleName: some View {
        Text(vehicle.displayName)
            .dsText(DSTypography.headline)
            .accessibilityAddTraits(.isHeader)
    }

    private func reportLabel(_ report: (text: String, caution: Bool)) -> some View {
        Text(report.text)
            .dsText(DSTypography.caption, color: report.caution ? DSColor.warning : DSColor.textSecondary)
    }

    private var fuelText: String {
        let level = vehicle.isChinaKia ? vehicle.cabinStatus?.fuelPercent : vehicle.gasRange?.percentage
        guard let level, (0...100).contains(level) else { return "未知" }
        return level.formatted(.number.precision(.fractionLength(0...1))) + "%"
    }

    @ViewBuilder
    private var insideMetrics: some View {
        metric("车门锁", lockText, warning: vehicle.lockStatus == .unlocked)
        metric("引擎", engineText(engineRunning))
        metric("剩余油量", fuelText, numeric: fuelText != "未知")
    }

    @ViewBuilder
    private func overview(_ tab: VehicleStatusTab) -> some View {
        if tab == .inside {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: DSSpacing.sm) {
                    insideMetrics
                        .fixedSize(horizontal: true, vertical: false)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                VStack(alignment: .leading, spacing: DSSpacing.md) { insideMetrics }
            }
        } else {
            let windows = tab == .windows
            let doors = vehicle.reportedDoors
            let glass = vehicle.reportedWindows
            let flags = windows
                ? [glass?.frontLeft, glass?.frontRight, glass?.backLeft, glass?.backRight]
                : [doors?.frontLeft, doors?.frontRight, doors?.backLeft, doors?.backRight]
            let names = zip(["左前", "右前", "左后", "右后"], flags).compactMap { $0.1 == true ? $0.0 : nil }
            let complete = flags.allSatisfy { $0 != nil }
            let aggregate = windows && !complete ? vehicle.anyReportedWindowOpen : nil
            let title = windows ? "未关车窗" : "未关车门"
            if !complete, !names.isEmpty {
                metric(title + " · " + names.joined(separator: "、"),
                       "\(flags.filter { $0 == nil }.count) 处未知", warning: true)
            } else if let aggregate {
                metric("各窗位置未知", aggregate ? "有车窗未关闭" : "车窗已关闭", warning: aggregate)
            } else if complete {
                metric(names.isEmpty ? title : title + " · " + names.joined(separator: "、"),
                       "\(names.count) / 4", warning: !names.isEmpty, numeric: true,
                       spokenValue: names.isEmpty ? "4 扇均已关闭" : "\(names.count) 扇未关闭，共 4 扇")
            } else if flags.contains(false) {
                metric(windows ? "车窗状态" : "车门状态", "\(flags.filter { $0 == nil }.count) 处未知")
            } else {
                metric(windows ? "车窗状态" : "车门状态", "未知")
            }
        }
    }

    private func metric(_ title: String, _ value: String, warning: Bool = false, numeric: Bool = false,
                        spokenValue: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: DSSpacing.xxs) {
            Text(value)
                .font(numeric ? .largeTitle.weight(.semibold).monospacedDigit() : .title3.weight(.semibold))
                .foregroundStyle(warning ? DSColor.warning : value == "未知" ? DSColor.textSecondary : DSColor.textPrimary)
                .minimumScaleFactor(0.8)
            Text(title).dsText(DSTypography.caption, color: DSColor.textSecondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(spokenValue ?? value)
    }

    // MARK: - 内部 Tab

    @ViewBuilder
    private func insideMarkers(_ scale: DiagramLayout) -> some View {
        // 引擎
        diagramPill(
            "引擎",
            icon: "engine.combustion",
            value: engineText(engineRunning),
            active: engineRunning == true,
            point: .init(x: 175, y: 76), row: 0,
            scale: scale
        )
        // 前挡除霜
        diagramPill(
            "除霜",
            icon: "windshield.front.and.heat.waves",
            value: onOffText(defrostOn),
            active: defrostOn == true,
            point: .init(x: 175, y: 173), row: 1,
            scale: scale
        )
        // 空调 + 温度
        diagramPill(
            "空调",
            display: vehicle.reportedSetPoint.map { "设定 " + $0 },
            icon: "fan.fill",
            value: climateSummaryText,
            active: vehicle.reportedAirOn == true,
            point: .init(x: 175, y: 292), row: 2,
            scale: scale
        )
        // 车门锁
        diagramPill(
            "车门锁",
            display: lockText,
            icon: lockIcon,
            value: lockText,
            active: vehicle.lockStatus == .unlocked,
            warning: vehicle.lockStatus == .unlocked,
            point: .init(x: 175, y: 405), row: 3,
            scale: scale
        )
        // 后窗加热
        if showsRearWindowHeat {
            diagramPill(
                "后窗加热",
                icon: "windshield.rear.and.heat.waves",
                value: onOffText(rearWindowHeatOn),
                active: rearWindowHeatOn == true,
                point: .init(x: 175, y: style.rearGlass), row: 4,
                scale: scale
            )
        }
        // 方向盘加热（按车型能力展示）
        if showsSteeringHeat {
            diagramIconBadge(
                "方向盘加热",
                icon: "steeringwheel",
                value: onOffText(steeringHeatOn),
                active: steeringHeatOn == true,
                point: style.wheel,
                scale: scale
            )
        }
        // 后视镜加热（按车型能力展示）
        if showsMirrorHeat {
            diagramIconBadge(
                "左后视镜加热",
                icon: "heat.waves",
                value: onOffText(mirrorHeatOn),
                active: mirrorHeatOn == true,
                point: style.mirrors.0,
                scale: scale
            )
            diagramIconBadge(
                "右后视镜加热",
                icon: "heat.waves",
                value: onOffText(mirrorHeatOn),
                active: mirrorHeatOn == true,
                point: style.mirrors.1,
                scale: scale
            )
        }
        // 座椅加热/通风（按车型能力展示）
        ForEach(supportedSeats, id: \.2) { seat in
            let raw = vehicle.cabinStatus?.seatHeatStates?[seat.2] ?? -1
            let info = seatStateInfo(raw)
            diagramIconBadge(
                seat.1,
                icon: info.icon,
                value: info.text,
                active: info.active,
                point: .init(x: seat.3, y: seat.4),
                scale: scale
            )
        }
    }

    @ViewBuilder
    private var insideContent: some View {
        let hasExtraRows = showsSteeringHeat || showsMirrorHeat || !supportedSeats.isEmpty
        DSCardSection(title: "内部状态") {
            statusRow(
                icon: "fan.fill",
                title: "空调",
                value: climateSummaryText,
                tint: vehicle.reportedAirOn == true ? DSColor.accent : DSColor.textSecondary
            )
            statusRow(
                icon: "windshield.front.and.heat.waves",
                title: "前挡除霜",
                value: onOffText(defrostOn),
                tint: defrostOn == true ? DSColor.accent : DSColor.textSecondary
            )
            if showsRearWindowHeat {
                statusRow(
                    icon: "windshield.rear.and.heat.waves",
                    title: "后窗加热",
                    value: onOffText(rearWindowHeatOn),
                    tint: rearWindowHeatOn == true ? DSColor.accent : DSColor.textSecondary
                )
            }
            statusRow(
                icon: "engine.combustion",
                title: "引擎",
                value: engineText(engineRunning),
                tint: engineRunning == true ? DSColor.accent : DSColor.textSecondary
            )
            statusRow(
                icon: lockIcon,
                title: "车门锁",
                value: lockText,
                tint: lockColor,
                last: !hasExtraRows
            )
            if showsSteeringHeat {
                statusRow(
                    icon: "steeringwheel",
                    title: "方向盘加热",
                    value: onOffText(steeringHeatOn),
                    tint: steeringHeatOn == true ? DSColor.accent : DSColor.textSecondary,
                    last: !showsMirrorHeat && supportedSeats.isEmpty
                )
            }
            if showsMirrorHeat {
                statusRow(
                    icon: "heat.waves",
                    title: "后视镜加热",
                    value: onOffText(mirrorHeatOn),
                    tint: mirrorHeatOn == true ? DSColor.accent : DSColor.textSecondary,
                    last: supportedSeats.isEmpty
                )
            }
            ForEach(Array(supportedSeats.enumerated()), id: \.element.2) { index, seat in
                let raw = vehicle.cabinStatus?.seatHeatStates?[seat.2] ?? -1
                let info = seatStateInfo(raw)
                statusRow(
                    icon: info.icon,
                    title: seat.1,
                    value: info.text,
                    tint: info.active ? DSColor.accent : DSColor.textSecondary,
                    last: index == supportedSeats.count - 1
                )
            }
        }
    }

    // MARK: - 车窗 Tab

    @ViewBuilder
    private func windowsMarkers(_ scale: DiagramLayout) -> some View {
        let windows = vehicle.reportedWindows
        windowPill("左前窗", open: windows?.frontLeft, point: .init(x: 68, y: 265), scale: scale)
        windowPill("右前窗", open: windows?.frontRight, point: .init(x: 282, y: 265), scale: scale)
        windowPill("左后窗", open: windows?.backLeft, point: .init(x: 68, y: 425), scale: scale)
        windowPill("右后窗", open: windows?.backRight, point: .init(x: 282, y: 425), scale: scale)
    }

    @ViewBuilder
    private var windowsContent: some View {
        let windows = vehicle.reportedWindows
        DSCardSection(title: "车窗状态") {
            openClosedRow(icon: "car.window.left", title: "左前窗", open: windows?.frontLeft)
            openClosedRow(icon: "car.window.right", title: "右前窗", open: windows?.frontRight)
            openClosedRow(icon: "car.window.left", title: "左后窗", open: windows?.backLeft)
            openClosedRow(icon: "car.window.right", title: "右后窗", open: windows?.backRight, last: true)
        }
    }

    // MARK: - 外部 Tab

    @ViewBuilder
    private func outsideMarkers(_ scale: DiagramLayout) -> some View {
        let doors = vehicle.reportedDoors
        exteriorPill("引擎盖", open: vehicle.hoodOpen, point: .init(x: 175, y: 74), scale: scale)
        exteriorPill("驾驶门", open: doors?.frontLeft, point: .init(x: 64, y: 270), scale: scale)
        exteriorPill("副驾门", open: doors?.frontRight, point: .init(x: 286, y: 270), scale: scale)
        exteriorPill("天窗", open: vehicle.sunroofOpen, point: .init(x: 175, y: 318), scale: scale)
        exteriorPill("左后门", open: doors?.backLeft, point: .init(x: 64, y: 430), scale: scale)
        exteriorPill("右后门", open: doors?.backRight, point: .init(x: 286, y: 430), scale: scale)
        exteriorPill("后备箱", open: vehicle.trunkOpen, point: .init(x: 175, y: 610), scale: scale)
    }

    @ViewBuilder
    private var outsideContent: some View {
        let doors = vehicle.reportedDoors
        let tireWarning = vehicle.tirePressureWarning

        DSCardSection(title: "车门与开合") {
            openClosedRow(icon: "car.side.front.open", title: "驾驶门（左前）", open: doors?.frontLeft)
            openClosedRow(icon: "car.side.front.open", title: "副驾门（右前）", open: doors?.frontRight)
            openClosedRow(icon: "car.side.rear.open", title: "左后门", open: doors?.backLeft)
            openClosedRow(icon: "car.side.rear.open", title: "右后门", open: doors?.backRight)
            openClosedRow(icon: "car.side.front.open", title: "引擎盖", open: vehicle.hoodOpen)
            openClosedRow(icon: "sun.max", title: "天窗", open: vehicle.sunroofOpen)
            openClosedRow(icon: "car.side.rear.open", title: "后备箱", open: vehicle.trunkOpen, last: true)
        }

        DSCardSection(title: "胎压监测") {
            if vehicle.isChinaKia, let readings = vehicle.cabinStatus?.kiaReadings {
                let tires = readings.filter { $0.title.contains("胎压") }
                if tires.isEmpty {
                    statusRow(icon: "questionmark.circle", title: "胎压状态", value: "未知",
                              tint: DSColor.textTertiary, last: true)
                } else {
                    ForEach(tires) { row in
                        statusRow(icon: row.warningIcon ?? "checkmark.circle", title: row.title, value: row.value,
                                  tint: row.warningIcon == nil ? DSColor.success : DSColor.warning,
                                  last: row.id == tires.last?.id)
                    }
                }
            } else if let tp = tireWarning {
                let hasAny = tp.hasWarning
                statusRow(
                    icon: "tirepressure",
                    title: "胎压状态",
                    value: hasAny ? "警告" : "正常",
                    tint: hasAny ? DSColor.warning : DSColor.success,
                    last: !hasAny
                )
                if hasAny {
                    tireRow("左前胎压", warning: tp.frontLeft)
                    tireRow("右前胎压", warning: tp.frontRight)
                    tireRow("左后胎压", warning: tp.rearLeft)
                    tireRow("右后胎压", warning: tp.rearRight, last: true)
                }
            } else {
                statusRow(
                    icon: "tirepressure",
                    title: "胎压状态",
                    value: "未知",
                    tint: DSColor.textTertiary,
                    last: true
                )
            }
        }
    }

    // MARK: - Diagram Helpers

    private func informationPages(header: CGFloat, viewport: CGFloat) -> some View {
        // Keep glass shadows inside each page's gutters. A tight viewport
        // around the cards cuts their shadows into a dark rectangle.
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(VehicleStatusTab.allCases, id: \.self) { tab in
                    ScrollView {
                        VStack(alignment: .leading, spacing: DSSpacing.md) {
                            statusHeader
                            chinaReadings(warnings: true)
                            overview(tab)
                            switch tab {
                            case .inside:
                                if vehicle.isChinaKia || vehicle.isSimulatedK5 || vehicle.battery12V != nil {
                                    K5BatteryCard(vehicle: vehicle)
                                }
                                insideContent
                                chinaReadings(warnings: false)
                                if vehicle.isChinaKia { KiaPageReadings(vehicle, .power) }
                            case .windows:
                                windowsContent
                            case .outside:
                                outsideContent
                                if vehicle.isChinaKia { KiaPageReadings(vehicle, .lights) }
                            }
                        }
                        .padding(.horizontal, DSSpacing.pageMargin)
                        .padding(.top, DSSpacing.sm)
                        .padding(.bottom, DSSpacing.md)
                        .frame(maxWidth: .infinity, minHeight: viewport, alignment: .top)
                        .padding(.top, header)
                    }
                    .scrollPosition(Binding(
                        get: { positions[tab] ?? ScrollPosition(edge: .top) },
                        set: { positions[tab] = $0 }
                    ))
                    .onScrollGeometryChange(for: CGFloat.self) { geometry in
                        min(header, max(0, geometry.contentOffset.y + geometry.contentInsets.top))
                    } action: { _, offset in
                        offsets[tab] = offset
                    }
                    .scrollIndicators(.hidden)
                    .scrollContentBackground(.hidden)
                    .scrollEdgeEffectHidden(true)
                    .refreshable { await triggerManualRefresh() }
                    .containerRelativeFrame(.horizontal)
                    .accessibilityHidden(tab != selectedTab)
                }
            }
            .scrollTargetLayout()
        }
        .scrollIndicators(.hidden)
        .scrollEdgeEffectHidden(true)
        .mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                    .frame(height: DSSpacing.sm)
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: DSSpacing.xs)
            }
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: Binding<VehicleStatusTab?>(
            get: { selectedTab },
            set: { if let tab = $0 { selectedTab = tab } }
        ), anchor: .center)
    }

    private struct DiagramLayout {
        let size: CGSize
        let referenceHeight: CGFloat

        var scale: CGFloat { min(size.width / 350, size.height / referenceHeight, 260 / 350) }

        // Move the callouts away from the centreline before reducing a hit target.
        // The cabin has five columns (mirrors, seats and centre controls).
        var cabinSpacing: CGFloat { min(76, (size.width - 44) / 4) }

        func position(_ point: CGPoint, width: CGFloat = 44, row: Int? = nil) -> CGPoint {
            let mid = size.width / 2
            let delta = point.x - 175
            let x: CGFloat
            if abs(delta) > 125 {
                x = mid + (delta < 0 ? -2 : 2) * cabinSpacing
            } else if abs(delta) > 90 {
                x = mid + (delta < 0 ? -1 : 1) * min(mid - width / 2, 110)
            } else if delta != 0 {
                x = mid + (delta < 0 ? -1 : 1) * cabinSpacing
            } else {
                x = mid
            }
            // At compact heights use five evenly spaced rows so the central
            // buttons retain their full 44-point hit areas.
            if let row, size.height < 320 {
                return CGPoint(x: x, y: 22 + CGFloat(row) * (size.height - 44) / 4)
            }
            let y = size.height / 2 + (point.y - referenceHeight / 2) * scale
            return CGPoint(x: x, y: min(max(22, y), size.height - 22))
        }
    }

    // Keep one image outside the pager. Only the markers follow the selection.
    private func carDiagram(header: CGFloat) -> some View {
        VStack(spacing: DSSpacing.xxs) {
            GeometryReader { proxy in
                let layout = DiagramLayout(size: proxy.size, referenceHeight: style.height)
                VehicleCabinArtwork(style: style)
                    .frame(width: 350 * layout.scale, height: style.height * layout.scale)
                    .shadow(color: DSColor.heroShadow, radius: 10, y: 5)
                    .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                    .accessibilityHidden(true)
                switch selectedTab {
                case .inside: insideMarkers(layout)
                case .windows: windowsMarkers(layout)
                case .outside: outsideMarkers(layout)
                }
            }
            if !typeSize.isAccessibilitySize {
                Label("左右滑动切换 · 轻点标记查看详情", systemImage: "arrow.left.and.right")
                    .dsText(DSTypography.label, color: DSColor.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        .simultaneousGesture(
            DragGesture(minimumDistance: 18).onEnded { drag in
                let dx = drag.translation.width
                let dy = drag.translation.height
                // In landscape the diagram's own ScrollView handles vertical drags.
                if header > 0, abs(dy) > 32, abs(dy) > abs(dx) * 1.25 {
                    scrollDiagram(to: dy < 0 ? header : 0)
                    return
                }
                let tabs = VehicleStatusTab.allCases
                guard abs(dx) >= 36, abs(dx) > abs(dy) * 1.25,
                      let index = tabs.firstIndex(of: selectedTab) else { return }
                let target = index + (dx < 0 ? 1 : -1)
                if tabs.indices.contains(target) { selectedTab = tabs[target] }
            }
        )
    }

    private func diagramPill(
        _ label: String,
        display: String? = nil,
        icon: String,
        value: String,
        active: Bool,
        warning: Bool = false,
        point: CGPoint,
        row: Int? = nil,
        scale: DiagramLayout
    ) -> some View {
        let room = row == nil ? 96 : 2 * scale.cabinSpacing - 44
        let width: CGFloat = !typeSize.isAccessibilitySize && scale.size.width >= 288 && room >= 80
            ? min(room, 96) : 44
        return marker(label, display: display, icon: icon, value: value, active: active, warning: warning,
                      width: width, position: scale.position(point, width: width, row: row))
    }

    private func diagramIconBadge(
        _ name: String,
        icon: String,
        value: String,
        active: Bool,
        point: CGPoint,
        scale: DiagramLayout
    ) -> some View {
        var position = scale.position(point)
        let frontY = scale.position(.init(x: point.x, y: style.seats[0].4)).y
        if point == style.wheel {
            position.y = min(position.y, frontY - 44)
        } else if point.y > style.seats[0].4 {
            position.y = max(position.y, frontY + 44)
        }
        return marker(name, icon: icon, value: value, active: active, position: position)
    }

    private func marker(
        _ name: String, display: String? = nil, icon: String, value: String, active: Bool, warning: Bool = false,
        width: CGFloat = 44, position: CGPoint
    ) -> some View {
        let filled = warning || active
        let background = warning ? DSColor.warning : active ? DSColor.accent : DSColor.surface
        return Button {
            selectionAlert = "\(name) · \(value)"
        } label: {
            HStack(spacing: DSSpacing.xxs) {
                Image(systemName: icon)
                    .font(.system(size: width > 44 ? 13 : 15, weight: .semibold))
                    .fixedSize()
                if width > 44 {
                    Text(display ?? name)
                        .font(.caption.weight(.medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
            }
            .foregroundStyle(filled ? DSColor.textOnAccent : DSColor.textPrimary)
            .padding(.horizontal, width > 44 ? DSSpacing.xs : 0)
            .frame(minWidth: 34, maxWidth: width > 44 ? width : 34, minHeight: 34, maxHeight: 34)
            .background(background, in: Capsule())
            .overlay(Capsule().strokeBorder(DSColor.border, lineWidth: 0.5))
            .shadow(color: DSColor.heroShadow, radius: 3, y: 2)
            .frame(width: width, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(DSPressStyle())
        .accessibilityLabel(name)
        .accessibilityValue(value)
        .accessibilityHint("查看状态和上报时间")
        .position(position)
    }

    private func windowPill(_ name: String, open: Bool?, point: CGPoint, scale: DiagramLayout) -> some View {
        let icon = open == true ? "arrow.down.square.fill" : (open == false ? "checkmark.circle.fill" : "questionmark.circle")
        return diagramPill(
            name,
            icon: icon,
            value: openClosedText(open),
            active: false,
            warning: open == true,
            point: point,
            scale: scale
        )
    }

    private func exteriorPill(_ name: String, open: Bool?, point: CGPoint, scale: DiagramLayout) -> some View {
        let icon = open == true ? "exclamationmark.triangle.fill" : (open == false ? "checkmark.circle.fill" : "questionmark.circle")
        return diagramPill(
            name,
            icon: icon,
            value: openClosedText(open),
            active: false,
            warning: open == true,
            point: point,
            scale: scale
        )
    }

    // MARK: - Row Helpers

    private func statusRow(
        icon: String,
        title: String,
        value: String,
        tint: Color,
        last: Bool = false
    ) -> some View {
        VStack(spacing: 0) {
            DSInfoRow(title, value: value, symbol: icon, tint: tint)
            if !last { Divider() }
        }
    }

    private func openClosedRow(icon: String, title: String, open: Bool?, last: Bool = false) -> some View {
        let tint: Color = switch open {
        case true: DSColor.warning
        case false: DSColor.success
        case nil: DSColor.textTertiary
        }
        return statusRow(icon: icon, title: title, value: openClosedText(open), tint: tint, last: last)
    }

    private func tireRow(_ title: String, warning: Bool, last: Bool = false) -> some View {
        statusRow(
            icon: warning ? "exclamationmark.triangle.fill" : "checkmark.circle.fill",
            title: title,
            value: warning ? "胎压异常" : "正常",
            tint: warning ? DSColor.warning : DSColor.success,
            last: last
        )
    }

    // MARK: - Formatting

    private var lockIcon: String {
        switch vehicle.lockStatus {
        case .locked: "lock.fill"
        case .unlocked: "lock.open.fill"
        default: "questionmark.circle"
        }
    }

    private var climateSummaryText: String {
        switch vehicle.reportedAirOn {
        case true:
            if let temp = vehicle.reportedSetPoint {
                return "开启 · 设定 \(temp)"
            }
            return "开启"
        case false:
            return "关闭"
        case nil:
            return "未知"
        }
    }

    private var lockColor: Color {
        switch vehicle.lockStatus {
        case .locked: DSColor.success
        case .unlocked: DSColor.warning
        default: DSColor.textTertiary
        }
    }

    private func onOffText(_ value: Bool?) -> String {
        switch value {
        case true: "开启"
        case false: "关闭"
        case nil: "未知"
        }
    }

    private func openClosedText(_ open: Bool?) -> String {
        switch open {
        case true: "未关闭"
        case false: "已关闭"
        case nil: "未知"
        }
    }

    private func engineText(_ running: Bool?) -> String {
        switch running {
        case true: "运行中"
        case false: "已熄火"
        case nil: "未知"
        }
    }

    private func seatStateInfo(_ value: Int) -> (text: String, icon: String, active: Bool) {
        if (3...5).contains(value) {
            return ("通风 \(value - 2) 档", "fan.fill", true)
        }
        if (6...8).contains(value) {
            return ("加热 \(value - 5) 档", "heat.waves", true)
        }
        if value == 0 {
            return ("关闭", "carseat.left", false)
        }
        return ("未知", "carseat.left", false)
    }

    private func triggerManualRefresh() async {
        do { _ = try await refreshCoordinator.refresh(vehicle, context: modelContext, reason: .manualRefresh) }
        catch { needsPIN = (error as? APIError)?.requiresChinaPINSetup == true }
    }
}
