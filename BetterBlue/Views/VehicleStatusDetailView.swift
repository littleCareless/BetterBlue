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

    private enum BodyStyle: String {
        case sedan, suv, mpv

        var height: CGFloat { self == .mpv ? 684 : 686 }
        var wheel: CGPoint { self == .mpv ? .init(x: 117, y: 227) : .init(x: 115, y: 250) }
        var rearGlass: CGFloat {
            switch self {
            case .sedan: 578
            case .suv: 611
            case .mpv: 631.5
            }
        }
        var mirrors: (CGPoint, CGPoint) {
            switch self {
            case .sedan: (.init(x: 38, y: 233.5), .init(x: 311.5, y: 230.5))
            case .suv: (.init(x: 36, y: 229.5), .init(x: 317, y: 232))
            case .mpv: (.init(x: 35.5, y: 207), .init(x: 317.5, y: 211))
            }
        }
        var seats: [(KiaCabinFeature, String, String, CGFloat, CGFloat)] {
            let frontY: CGFloat = self == .mpv ? 288 : 303
            let rearY: CGFloat = self == .mpv ? 404 : (self == .suv ? 421 : 438)
            return [
                (.driver, "驾驶座", "drvSeatHeatState", self == .sedan ? 117 : 116, frontY),
                (.passenger, "副驾驶座", "astSeatHeatState", self == .mpv ? 229.3 : (self == .suv ? 232 : 233), frontY),
                (.rearLeft, "后排左座", "rlSeatHeatState", self == .mpv ? 132 : (self == .suv ? 127 : 119.3), rearY),
                (.rearRight, "后排右座", "rrSeatHeatState", self == .mpv ? 218 : (self == .suv ? 226.7 : 228), rearY)
            ]
        }
    }

    private var style: BodyStyle {
        let projects: [String: BodyStyle] = ["DL3C": .sedan, "DL3A": .sedan]
        return projects[vehicle.projectNm ?? ""] ?? BodyStyle(rawValue: vehicle.bodyType ?? "") ?? .sedan
    }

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
    private var batterySection: some View {
        if vehicle.isChinaKia, vehicle.cabinStatus?.kiaBattery != nil || vehicle.cabinStatus?.kiaRawSOC != nil {
            DSCardSection(title: "12 V 蓄电池") {
                let date = vehicle.syncDate ?? vehicle.lastSuccessfulStatusFetch ?? vehicle.lastUpdated
                let battery = vehicle.cabinStatus?.kiaBattery
                let values: [(String, Int?)] = [
                    (KiaVehicleReading.rawBatteryLabel, (battery?.batSoc ?? vehicle.cabinStatus?.kiaRawSOC).map { Int($0) }),
                    ("蓄电池状态", battery?.batState), ("自动断电模式", battery?.powerAutoCutMode),
                    ("配电盒供电模式", battery?.sjbDeliveryMode), ("警告参考值", battery?.batWarning),
                    ("警报参考值", battery?.batAlert)
                ]
                let visible = values.filter { $0.1 != nil }
                ForEach(visible.indices, id: \.self) { index in
                    if let value = visible[index].1 {
                        statusRow(icon: "carbattery", title: visible[index].0,
                                  value: ["蓄电池状态","自动断电模式","配电盒供电模式"].contains(visible[index].0)
                                      ? "含义待确认（编号 \(value)）" : String(value),
                                  tint: DSColor.textPrimary, last: date == nil && index == visible.count - 1)
                    }
                }
                if let date {
                    statusRow(icon: "clock", title: vehicle.syncDate == nil ? "上次获取" : "车辆上报",
                              value: ChinaDisplayTime.record(date, seconds: true),
                              tint: DSColor.textSecondary, last: true)
                }
                if let soc = battery?.batSoc ?? vehicle.cabinStatus?.kiaRawSOC {
                    Text(soc > 100
                        ? "本次 SOC 原值超出百分比范围，无法据此判断剩余电量。"
                        : "本车 SOC 的单位尚未确认，按车端原值显示。12 V 指蓄电池规格。")
                        .dsText(DSTypography.caption, color: DSColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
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

    var body: some View {
        VStack(spacing: 0) {
            Picker("车况分类", selection: $selectedTab) {
                ForEach(VehicleStatusTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, DSSpacing.pageMargin)
            .padding(.top, DSSpacing.xs)
            .padding(.bottom, DSSpacing.sm)

            GeometryReader { proxy in
                let wide = proxy.size.width > proxy.size.height && proxy.size.width >= 540
                if wide {
                    HStack(spacing: DSSpacing.sm) {
                        carDiagram.frame(width: proxy.size.width * 0.4)
                        informationPages(header: 0, viewport: proxy.size.height)
                    }
                    .padding(.horizontal, DSSpacing.pageMargin)
                } else {
                    let height = min(480, proxy.size.height * 0.54)
                    let header = height + DSSpacing.sm
                    let offset = min(header, offsets[selectedTab] ?? 0)
                    let progress = offset / header
                    // Keep the scroll viewport fixed. Resizing it on every scroll
                    // event would change the offset again near the end of a page.
                    ZStack(alignment: .top) {
                        informationPages(header: header, viewport: proxy.size.height)
                        carDiagram
                            .padding(.horizontal, DSSpacing.pageMargin)
                            .frame(height: height)
                            .scaleEffect(reduceMotion ? 1 : 1 - progress * 0.12, anchor: .top)
                            .opacity(reduceMotion ? 1 : 1 - progress * progress)
                            .offset(y: -offset)
                            .allowsHitTesting(progress < 0.98)
                            .accessibilityHidden(progress >= 0.98)
                            .simultaneousGesture(
                                DragGesture(minimumDistance: 20).onEnded { drag in
                                    let dy = drag.translation.height
                                    guard abs(dy) > 32, abs(dy) > abs(drag.translation.width) * 1.25 else { return }
                                    scrollDiagram(to: dy < 0 ? header : 0)
                                }
                            )
                    }
                    .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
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
                .disabled(isRefreshing)
                .accessibilityLabel("刷新车况")
            }
        }
        .task(id: vehicle.regId) {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("k5-status-evidence"),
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
            Text((vehicle.isChinaKia ? vehicle.syncDate : vehicle.lastUpdated).map { "车辆上报时间 " + ChinaDisplayTime.record($0, seconds: true) } ?? "暂无上报时间")
        }
    }

    // MARK: - Header

    private var statusHeader: some View {
        HStack(spacing: DSSpacing.sm) {
            Text(vehicle.displayName)
                .dsText(DSTypography.headline, color: DSColor.textPrimary)
            Spacer()
            if let updated = vehicle.syncDate ?? vehicle.lastSuccessfulStatusFetch ?? vehicle.lastUpdated {
                Text((vehicle.syncDate == nil ? "上次获取 " : "最后更新 ") + formatLastUpdated(updated))
                    .dsText(DSTypography.caption, color: DSColor.textTertiary)
            } else {
                Text("暂无状态上报")
                    .dsText(DSTypography.caption, color: DSColor.textTertiary)
            }
        }
        .padding(.horizontal, DSSpacing.xxs)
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
            point: .init(x: 175, y: 76),
            scale: scale
        )
        // 前挡除霜
        diagramPill(
            "除霜",
            icon: "windshield.front.and.heat.waves",
            value: onOffText(defrostOn),
            active: defrostOn == true,
            point: .init(x: 175, y: 173),
            scale: scale
        )
        // 空调 + 温度
        diagramPill(
            climateDiagramLabel,
            icon: "fan.fill",
            value: climateSummaryText,
            active: vehicle.reportedAirOn == true,
            point: .init(x: 175, y: 292),
            scale: scale
        )
        // 车门锁
        diagramPill(
            lockText,
            icon: vehicle.lockStatus == .locked ? "lock.fill" : "lock.open.fill",
            value: lockText,
            active: vehicle.lockStatus == .unlocked,
            warning: vehicle.lockStatus == .unlocked,
            point: .init(x: 175, y: 405),
            scale: scale
        )
        // 后窗加热
        if showsRearWindowHeat {
            diagramPill(
                "后窗加热",
                icon: "windshield.rear.and.heat.waves",
                value: onOffText(rearWindowHeatOn),
                active: rearWindowHeatOn == true,
                point: .init(x: 175, y: style.rearGlass),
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
                icon: vehicle.lockStatus == .locked ? "lock.fill" : "lock.open.fill",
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
        let windows = vehicle.windowOpen
        windowPill("左前窗", open: windows?.frontLeft, point: .init(x: 68, y: 265), scale: scale)
        windowPill("右前窗", open: windows?.frontRight, point: .init(x: 282, y: 265), scale: scale)
        windowPill("左后窗", open: windows?.backLeft, point: .init(x: 68, y: 425), scale: scale)
        windowPill("右后窗", open: windows?.backRight, point: .init(x: 282, y: 425), scale: scale)
    }

    @ViewBuilder
    private var windowsContent: some View {
        let windows = vehicle.windowOpen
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
        let doors = vehicle.doorOpen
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
        let doors = vehicle.doorOpen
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
                        VStack(alignment: .leading, spacing: DSSpacing.cardGap) {
                            statusHeader
                            chinaReadings(warnings: true)
                            switch tab {
                            case .inside:
                                insideContent
                                batterySection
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
        ))
    }

    private struct DiagramLayout {
        let size: CGSize
        let referenceHeight: CGFloat

        var scale: CGFloat { min(size.width / 350, size.height / referenceHeight, 260 / 350) }

        func position(_ point: CGPoint) -> CGPoint {
            // Keep the side controls accessible even when the image is narrow.
            let spread = min(max(scale, 0.88), max(0, size.width - 48) / 286)
            let y = size.height / 2 + (point.y - referenceHeight / 2) * scale
            let margin = min(23, size.height / 2)
            return CGPoint(x: size.width / 2 + (point.x - 175) * spread,
                           y: min(max(margin, y), size.height - margin))
        }
    }

    // Keep one image outside the pager. Only the markers follow the selection.
    private var carDiagram: some View {
        DSCard(padding: DSSpacing.sm) {
            GeometryReader { proxy in
                let layout = DiagramLayout(size: proxy.size, referenceHeight: style.height)
                (UIImage(named: "car_\(style.rawValue)").map { Image(uiImage: $0) } ?? Image(systemName: "car.top.fill"))
                    .resizable()
                    .frame(width: 350 * layout.scale, height: style.height * layout.scale)
                    .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                    .accessibilityHidden(true)
                switch selectedTab {
                case .inside: insideMarkers(layout)
                case .windows: windowsMarkers(layout)
                case .outside: outsideMarkers(layout)
                }
            }
        }
        .contentShape(Rectangle())
        .simultaneousGesture(
            DragGesture(minimumDistance: 18).onEnded { drag in
                let dx = drag.translation.width
                let tabs = VehicleStatusTab.allCases
                guard abs(dx) >= 36, abs(dx) > abs(drag.translation.height) * 1.25,
                      let index = tabs.firstIndex(of: selectedTab) else { return }
                let target = index + (dx < 0 ? 1 : -1)
                if tabs.indices.contains(target) { selectedTab = tabs[target] }
            }
        )
    }

    private func diagramPill(
        _ label: String,
        icon: String,
        value: String,
        active: Bool,
        warning: Bool = false,
        point: CGPoint,
        scale: DiagramLayout
    ) -> some View {
        let background: Color = if warning {
            DSColor.warning
        } else if active {
            DSColor.accent
        } else {
            Color.black.opacity(0.75)
        }
        return Button {
            selectionAlert = "\(label) · \(value)"
        } label: {
            HStack(spacing: 4) {
                Image(systemName: icon)
                if scale.size.width >= 265 && scale.scale >= 0.32 { Text(label).fixedSize() }
            }
            .font(.system(size: 12, weight: .semibold, design: .rounded))
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .frame(minHeight: 30)
            .background(background, in: Capsule())
            .overlay(Capsule().stroke(.white.opacity(0.35), lineWidth: 1))
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(value)
        .position(scale.position(point))
    }

    private func diagramIconBadge(
        _ name: String,
        icon: String,
        value: String,
        active: Bool,
        point: CGPoint,
        scale: DiagramLayout
    ) -> some View {
        Button {
            selectionAlert = "\(name) · \(value)"
        } label: {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(active ? DSColor.accent : Color.black.opacity(0.75), in: Circle())
                .overlay(Circle().stroke(.white.opacity(0.35), lineWidth: 1))
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityValue(value)
        .position(scale.position(point))
    }

    private func windowPill(_ name: String, open: Bool?, point: CGPoint, scale: DiagramLayout) -> some View {
        let icon = open == true ? "arrow.down.square.fill" : (open == false ? "checkmark.circle.fill" : "questionmark.circle")
        return diagramPill(
            name,
            icon: icon,
            value: openClosedText(open),
            active: open == false,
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
            active: open == false,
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

    private var climateDiagramLabel: String {
        if vehicle.reportedAirOn == true, let temp = vehicle.reportedSetPoint {
            return "空调 \(temp)"
        }
        return "空调"
    }

    private var climateSummaryText: String {
        switch vehicle.reportedAirOn {
        case true:
            if let temp = vehicle.reportedSetPoint {
                return "开启 · \(temp)"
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
