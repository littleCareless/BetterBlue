//
//  HomePageComponents.swift
//  BetterBlue
//
//  首页车辆展示、状态与信息卡片。车控手势仅挂在滚动内容的透明占位上。
//

import BetterBlueKit
import MapKit
import SwiftUI

// MARK: - ① 首页沉浸式车辆场景

struct HomeHeroStage: View {
    let vehicle: BBVehicle
    let height: CGFloat
    let showsOverheadStatus: Bool
    @Binding var cameraFraming: VehicleCameraFraming
    var pull: CGFloat = 0
    var reportsUnitySlot = true
    @Environment(\.vehicleUnityEnabled) private var unityEnabled
    @Environment(\.vehicleModelDisplay) private var modelDisplay
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let unityPresenting = modelDisplay == .scene
        let reveal = min(1, max(0, (pull - 0.82) / 0.18))
        ZStack {
            Color.clear
            if modelDisplay == .image {
                VehicleHeroArtwork()
                    .padding(.bottom, min(118, height * 0.55) * pull)
                    .transition(.identity)
            } else if modelDisplay == .waitingForFrame {
                ProgressView()
                    .controlSize(.small)
                    .tint(DSColor.textSecondary)
                    .accessibilityLabel("正在加载 3D 车模")
                    .transition(.identity)
            }
            if pull == 0 && (unityPresenting || (modelDisplay == .image && !vehicle.isK5)) {
                let caption = unityPresenting ? "3D 示意车模" : "2D 示意车图"
                Text(vehicle.isSimulatedK5 ? (unityPresenting ? "模拟车辆 · 3D 示意车模" : "模拟车辆") : caption)
                    .font(.caption2)
                    .foregroundStyle(DSColor.textSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(.bottom, 6)
            }
            if showsOverheadStatus {
                Group {
                    if unityPresenting {
                        HomeVehicleStatusOverlay(vehicle: vehicle)
                    } else {
                        HomeVehicleStatusChips(vehicle: vehicle)
                            .frame(maxHeight: .infinity, alignment: .bottom)
                    }
                }
                .opacity(Double(reveal))
                .accessibilityHidden(pull < 1)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .anchorPreference(key: UnityVehicleSlot.self, value: .bounds) { unityEnabled && reportsUnitySlot ? $0 : nil }
        .animation(unityPresenting && !reduceMotion ? .easeOut(duration: 0.38) : nil, value: unityPresenting)
        .onChange(of: cameraFraming) { _, value in
            if unityEnabled { UnityRuntimeManager.shared.setCamera(value, pull: pull) }
        }
        .onChange(of: pull) { _, value in
            if unityEnabled { UnityRuntimeManager.shared.setCamera(cameraFraming, pull: value) }
        }
        .onChange(of: unityPresenting) { _, presenting in
            if presenting { UnityRuntimeManager.shared.setCamera(cameraFraming, pull: pull) }
        }
    }
}

/// Transparent touch layer aligned with the scrolled hero spacer so users can
/// orbit/pan/zoom the stationary background vehicle while cards scroll over it.
struct HomeHeroInteractionLayer: View {
    @Binding var cameraFraming: VehicleCameraFraming
    let height: CGFloat
    var enabled = true
    @Environment(\.vehicleUnityPresenting) private var unityPresenting

    var body: some View {
        Group {
            if unityPresenting {
                VehicleCameraTouchLayer(framing: $cameraFraming, enabled: enabled, resetFraming: .home)
                    .allowsHitTesting(enabled)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("3D 车模")
                    .accessibilityHint("上下轻扫旋转，轻点两下复位")
                    .accessibilityAdjustableAction { direction in
                        switch direction {
                        case .increment: cameraFraming.yaw += .pi / 6
                        case .decrement: cameraFraming.yaw -= .pi / 6
                        @unknown default: break
                        }
                    }
                    .accessibilityAction { cameraFraming = .home }
                    .accessibilityHidden(!enabled)
            } else {
                Color.clear
                    .allowsHitTesting(false)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
    }
}

/// Vehicle data stays in SwiftUI. The same overlay is drawn over either rendering window.
private struct HomeVehicleStatusOverlay: View {
    let vehicle: BBVehicle

    var body: some View {
        VehicleStatusMarkers(vehicle: vehicle)
            .environment(\.colorScheme, .dark)
            .allowsHitTesting(false)
    }
}

/// The same readings as `VehicleStatusMarkers`, as a plain grid for the 2D side-view picture.
private struct HomeVehicleStatusChips: View {
    let vehicle: BBVehicle

    private struct Item: Identifiable {
        let id: String
        let value: Bool?
        let on: String
        let off: String
        var warnWhen: Bool?
    }

    private var items: [Item] {
        let doors = vehicle.reportedDoors
        let locked: Bool? = switch vehicle.lockStatus {
        case .locked: true
        case .unlocked: false
        case .unknown, nil: nil
        }
        return [
            Item(id: "发动机", value: vehicle.engineOn, on: "运行中", off: "已关闭"),
            Item(id: "车锁", value: locked, on: "已上锁", off: "已解锁", warnWhen: false),
            Item(id: "后备箱", value: vehicle.trunkOpen, on: "已打开", off: "已关闭", warnWhen: true),
            Item(id: "左前门", value: doors?.frontLeft, on: "已打开", off: "已关闭", warnWhen: true),
            Item(id: "右前门", value: doors?.frontRight, on: "已打开", off: "已关闭", warnWhen: true),
            Item(id: "左后门", value: doors?.backLeft, on: "已打开", off: "已关闭", warnWhen: true),
            Item(id: "右后门", value: doors?.backRight, on: "已打开", off: "已关闭", warnWhen: true),
        ]
    }

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
            ForEach(items) { item in
                let detail = item.value.map { $0 ? item.on : item.off } ?? "未知"
                let warning = item.value != nil && item.value == item.warnWhen
                VStack(spacing: 2) {
                    Text(item.id)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(DSColor.textSecondary)
                    Text(detail)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(warning ? DSColor.warning : DSColor.textPrimary)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
                .dsGlass(in: .rounded(DSRadius.md))
                .accessibilityElement(children: .combine)
            }
        }
        .dsGlassGroup(spacing: DSSpacing.xs)
        .allowsHitTesting(false)
    }
}

private struct VehicleStatusMarkers: View {
    let vehicle: BBVehicle

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let height = proxy.size.height
            let doors = vehicle.reportedDoors
            let inset = min(44, width * 0.15)

            status("发动机", value: vehicle.engineOn, on: "运行中", off: "已关闭")
                .position(x: width / 2, y: height * 0.08)
            door("左前门", isOpen: doors?.frontLeft)
                .position(x: inset, y: height * 0.38)
            door("左后门", isOpen: doors?.backLeft)
                .position(x: inset, y: height * 0.62)
            door("右前门", isOpen: doors?.frontRight)
                .position(x: width - inset, y: height * 0.38)
            door("右后门", isOpen: doors?.backRight)
                .position(x: width - inset, y: height * 0.62)

            let locked: Bool? = switch vehicle.lockStatus {
            case .locked: true
            case .unlocked: false
            case .unknown, nil: nil
            }
            status("车锁", value: locked, on: "已上锁", off: "已解锁", warnWhen: false)
                .position(x: width / 2, y: height / 2)
            status("后备箱", value: vehicle.trunkOpen, on: "已打开", off: "已关闭", warnWhen: true)
                .position(x: width / 2, y: height * 0.90)
        }
        .dsGlassGroup()
    }

    private func door(_ title: String, isOpen: Bool?) -> some View {
        status(title, value: isOpen, on: "已打开", off: "已关闭", warnWhen: true)
    }

    private func status(
        _ title: String,
        value: Bool?,
        on: String,
        off: String,
        warnWhen: Bool? = nil
    ) -> some View {
        let detail = value.map { $0 ? on : off } ?? "未知"
        let warning = value != nil && value == warnWhen
        let color = warning ? Color(red: 1, green: 0.78, blue: 0.38) : .white
        return VStack(spacing: 2) {
            Text(title)
                .font(.caption2.weight(.medium))
                .foregroundStyle(Color.white.opacity(0.92))
            Text(detail)
                .font(.caption.weight(.bold))
                .foregroundStyle(color)
        }
        .lineLimit(1)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color.black.opacity(0.76), in: DSRadius.rounded(DSRadius.md))
        .dsGlass(in: .rounded(DSRadius.md), fallbackFill: .black)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - ④ 车辆位置 | 空调 双列卡片

struct HomeDualCards: View {
    let location: VehicleStatus.Location?
    var locationFetchedAt: Date? = nil
    var placeName: String? = nil
    let climateOn: Bool?
    let setPoint: String?
    var fuelPercent: Double? = nil
    var fuelRangeText: String? = nil
    var showsFuelCard = false
    var usesScenes = false
    /// Presence grade of the underlying report: stale/offline
    /// readings must not alarm or pose as current comfort state.
    var presence: VehiclePresence = .live
    var stations: NearbyFuelStations? = nil
    var onFuel: () -> Void = {}
    @State private var scannerPresented = false
    let onLocation: () -> Void
    let onClimate: (ClimateOptions.KiaExtreme?) -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize >= .xxLarge
            ? AnyLayout(VStackLayout(spacing: DSSpacing.cardGap))
            : AnyLayout(HStackLayout(spacing: DSSpacing.columnGap))
        VStack(spacing: DSSpacing.cardGap) {
            layout {
                if showsFuelCard { fuelCard }
                if !showsFuelCard || usesScenes { locationCard }
                if !usesScenes { climateCard }
            }
            .fixedSize(horizontal: false, vertical: true)

            if showsFuelCard && !usesScenes { locationCard }
        }
    }

    private var locationCard: some View {
        HomeLocationCard(location: location, locationFetchedAt: locationFetchedAt,
                         placeName: placeName, onOpen: onLocation)
    }

    private var fuelFreshness: String? {
        switch presence {
        case .live: nil
        case .stale: "数据可能已过期"
        case .offline: "多日未更新"
        case .unknown: "更新时间未知"
        }
    }

    private var fuelCard: some View {
        let percent = fuelPercent.flatMap { (0...100).contains($0) ? $0 : nil }
        let low = presence == .live && (percent ?? 100) <= 15
        let tint = presence == .live ? (low ? DSColor.warning : DSColor.success) : DSColor.textTertiary
        let stationTitle = BetterBlueApp.offlineReview ? "燃油详情" :
            (stations?.count.map { "附近 \($0) 座油站" } ?? "附近油站")
        return Button(action: onFuel) {
            DSCard(padding: 0) {
                VStack(alignment: .leading, spacing: DSSpacing.xxs) {
                    HStack(spacing: 6) {
                        Image(systemName: "fuelpump")
                            .foregroundStyle(low ? DSColor.warning : DSColor.textSecondary)
                            .accessibilityHidden(true)
                        Text(low ? "油量偏低" : "剩余油量")
                    }
                    .dsText(.footnote.weight(.medium), color: DSColor.textSecondary)
                    .padding(.trailing, BetterBlueApp.offlineReview ? 0 : 32)
                    .frame(minHeight: 36)

                    fuelReading(percent, low: low)
                    if let percent {
                        ProgressBarTrack(value: percent, tint: tint)
                            .frame(height: 5)
                            .accessibilityHidden(true)
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("续航").dsText(.footnote, color: DSColor.textSecondary)
                        Text(fuelRangeText ?? "—").dsText(.subheadline.weight(.semibold).monospacedDigit())
                    }
                    .padding(.top, DSSpacing.xxs)
                    if let fuelFreshness {
                        Text(fuelFreshness)
                            .dsText(.caption, color: DSColor.textSecondary)
                    }
                    Spacer(minLength: DSSpacing.xxs)
                    HStack(spacing: DSSpacing.xxs) {
                        Text(stationTitle)
                        Spacer(minLength: 0)
                        HomeDisclosure()
                    }
                    .dsText(.footnote.weight(.medium), color: DSColor.accent)
                }
                .padding(.horizontal, DSSpacing.md)
                .padding(.top, DSSpacing.xxs)
                .padding(.bottom, DSSpacing.sm)
                .frame(maxWidth: .infinity, minHeight: 164, maxHeight: .infinity, alignment: .topLeading)
            }
            .contentShape(DSRadius.rounded(DSRadius.card))
        }
        .buttonStyle(DSPressStyle())
        .accessibilityHint(BetterBlueApp.offlineReview ? "查看燃油详情" : "查看燃油详情和附近油站")
        .overlay(alignment: .topTrailing) {
            if !BetterBlueApp.offlineReview {
                Button { scannerPresented = true } label: {
                    Image(systemName: "qrcode.viewfinder")
                        .dsText(.title3.weight(.medium))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(DSPressStyle())
                .padding(.trailing, DSSpacing.xxs)
                .accessibilityLabel("扫描加油二维码")
            }
        }
        .sheet(isPresented: $scannerPresented) { FuelScanner() }
    }

    private func fuelReading(_ percent: Double?, low: Bool) -> some View {
        let percentText = percent.map { "\(Int($0.rounded()))" }
        return HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(percentText ?? "—")
                .font(.system(size: 36, weight: .medium))
                .contentTransition(.numericText())
            if percent != nil {
                Text("%").font(DSTypography.unit)
            }
        }
        .foregroundStyle(low ? DSColor.warning : DSColor.textPrimary)
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(percentText.map { "\($0)%" } ?? "油量未知")
    }

    private var climateCard: some View {
        DSCard(padding: DSSpacing.sm) {
            VStack(spacing: DSSpacing.xs) {
                Button { onClimate(nil) } label: {
                    VStack(alignment: .leading, spacing: DSSpacing.xs) {
                        HStack(spacing: 6) {
                            Image(systemName: "fan").accessibilityHidden(true)
                            Text("空调设定温度")
                            Spacer(minLength: 0)
                            HomeDisclosure()
                        }
                        .dsText(.footnote.weight(.medium), color: DSColor.textSecondary)
                        Text(presence == .live ? (setPoint ?? (climateOn == false ? "已关闭" : "—")) : "状态未知")
                            .dsText(DSTypography.metricSmall)
                            .lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, maxHeight: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(DSPressStyle())
                HStack(spacing: DSSpacing.xs) {
                    DSIconButton(systemImage: "snowflake", title: "急速降温", tint: DSColor.accent, diameter: 44) {
                        onClimate(.low)
                    }
                    .frame(maxWidth: .infinity)
                    DSIconButton(systemImage: "flame.fill", title: "急速升温", tint: DSColor.warning, diameter: 44) {
                        onClimate(.high)
                    }
                    .frame(maxWidth: .infinity)
                }
                .dsGlassGroup(spacing: DSSpacing.xs)
            }
        }
    }
}

private struct HomeDisclosure: View {
    var body: some View {
        Image(systemName: "chevron.forward")
            .dsText(.caption.weight(.semibold), color: DSColor.textTertiary)
            .accessibilityHidden(true)
    }
}

private struct HomeLocationCard: View {
    let location: VehicleStatus.Location?
    var locationFetchedAt: Date? = nil
    var placeName: String? = nil
    let onOpen: () -> Void
    /// The app ships English-only resources, so the system locale (and with it
    /// MapKit's default) yields pinyin. Place names are always requested in Chinese.
    private static let placeLocale = Locale(identifier: "zh_CN")
    private var locale: Locale { Self.placeLocale }
    private var coordinate: CLLocationCoordinate2D? {
        guard !BetterBlueApp.offlineReview, let location, location.hasCoordinates else { return nil }
        let point = CLLocationCoordinate2D(latitude: location.latitude, longitude: location.longitude)
        return CLLocationCoordinate2DIsValid(point) ? point : nil
    }

    private var locationKey: String? {
        coordinate.map {
            "\(Int(($0.latitude * 100000).rounded())):\(Int(($0.longitude * 100000).rounded())):\(locale.identifier)"
        }
    }

    private var locationLabel: String {
        if BetterBlueApp.offlineReview { return "未启用定位" }
        guard coordinate != nil else { return "暂未获取定位" }
        return placeName ?? "查看车辆定位"
    }

    var body: some View {
        Button(action: onOpen) {
            DSCard(padding: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    // Keep the annotation visible even when the place spans two lines.
                    Color.clear
                        .frame(minHeight: 84, maxHeight: .infinity)
                        .overlay { mapPreview }
                        .clipped()
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    HStack(spacing: DSSpacing.xs) {
                        VStack(alignment: .leading, spacing: DSSpacing.xxs) {
                            Text(locationLabel)
                                .dsText(.subheadline.weight(.semibold))
                                .lineLimit(2)
                            Text(locationFetchedAt.map { ChinaDisplayTime.compact($0) } ?? "车辆位置")
                                .dsText(.caption.monospacedDigit(), color: DSColor.textSecondary)
                        }
                        Spacer(minLength: 0)
                        HomeDisclosure()
                    }
                    .multilineTextAlignment(.leading)
                    .padding(.horizontal, DSSpacing.md)
                    .padding(.vertical, DSSpacing.sm)
                }
            }
            .contentShape(DSRadius.rounded(DSRadius.card))
        }
        .buttonStyle(DSPressStyle())
        .accessibilityLabel("车辆位置，\(locationLabel)")
        .accessibilityValue(locationFetchedAt.map { ChinaDisplayTime.compact($0) } ?? "")
        .accessibilityHint(BetterBlueApp.offlineReview ? "查看模拟定位说明" : "打开车辆地图")
    }

    @ViewBuilder private var mapPreview: some View {
        if let coordinate {
            Map(initialPosition: .region(MKCoordinateRegion(
                center: coordinate, latitudinalMeters: 850, longitudinalMeters: 850
            )), interactionModes: []) {
                Annotation("车辆位置", coordinate: coordinate) {
                    Image(systemName: "car.fill")
                        .dsText(.subheadline.weight(.semibold), color: DSColor.textOnAccent)
                        .frame(width: 34, height: 34)
                        .background(DSColor.accent, in: Circle())
                        .overlay { Circle().strokeBorder(DSColor.surface, lineWidth: 2) }
                        .shadow(color: DSColor.heroShadow, radius: 4, y: 2)
                }
            }
            .mapStyle(.standard(pointsOfInterest: .excludingAll))
            .environment(\.locale, locale)
            .id(locationKey)
        } else {
            MapBackground(hasLocation: false)
                .overlay {
                    Image(systemName: "location.slash")
                        .dsText(.title3.weight(.medium), color: DSColor.textSecondary)
                }
        }
    }
}

// MARK: - 抽象地图背景（空状态保留地图结构，不伪造位置）

struct MapBackground: View {
    let hasLocation: Bool

    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            // Match the current appearance for the map placeholder.
            context.fill(Path(CGRect(origin: .zero, size: size)),
                         with: .color(DSColor.surfaceElevated))

            // 街区块（浅一级）
            let blocks: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [
                (0.04, 0.06, 0.30, 0.20), (0.42, 0.04, 0.26, 0.16),
                (0.74, 0.10, 0.22, 0.24), (0.06, 0.40, 0.22, 0.22),
                (0.36, 0.34, 0.30, 0.18), (0.72, 0.46, 0.24, 0.20),
                (0.08, 0.72, 0.28, 0.18), (0.44, 0.66, 0.22, 0.24),
                (0.72, 0.74, 0.24, 0.16),
            ]
            for b in blocks {
                let r = CGRect(x: b.0 * w, y: b.1 * h, width: b.2 * w, height: b.3 * h)
                context.fill(Path(roundedRect: r, cornerRadius: 3),
                             with: .color(DSColor.fillSoft))
            }

            // 道路网（十字 + 斜向）
            var roads = Path()
            roads.move(to: CGPoint(x: 0, y: h * 0.34))
            roads.addLine(to: CGPoint(x: w, y: h * 0.30))
            roads.move(to: CGPoint(x: 0, y: h * 0.68))
            roads.addLine(to: CGPoint(x: w, y: h * 0.72))
            roads.move(to: CGPoint(x: w * 0.34, y: 0))
            roads.addLine(to: CGPoint(x: w * 0.38, y: h))
            roads.move(to: CGPoint(x: w * 0.70, y: 0))
            roads.addLine(to: CGPoint(x: w * 0.74, y: h))
            context.stroke(roads,
                           with: .color(DSColor.surface),
                           lineWidth: 2.5)

            // 定位有效时，地图略微提亮强调（不画假坐标点）
            if !hasLocation {
                context.fill(Path(CGRect(origin: .zero, size: size)),
                             with: .color(DSColor.canvas.opacity(0.12)))
            }
        }
    }
}

// MARK: - ⑤ 聚合功能入口（单一容器）

enum HomeFeatureID: String, CaseIterable {
    case digitalKey, userSettings, safety, diagnostics, trips, reservation, notifications, simulation, more

    var title: String {
        switch self {
        case .digitalKey: "蓝牙钥匙管理"
        case .userSettings: "用户设定"
        case .safety: "车况详情"
        case .simulation: "编辑模拟状态"
        case .diagnostics: "车辆诊断"
        case .trips: "行程与油耗"
        case .reservation: "预约启动"
        case .notifications: "提醒设置"
        case .more: "更多服务"
        }
    }
    var icon: String {
        switch self {
        case .digitalKey: "key.fill"
        case .userSettings: "slider.horizontal.3"
        case .safety: "car.top.door.front.left.open"
        case .simulation: "slider.horizontal.3"
        case .diagnostics: "stethoscope"
        case .trips: "road.lanes"
        case .reservation: "calendar.badge.clock"
        case .notifications: "bell.badge"
        case .more: "ellipsis.circle"
        }
    }
}

struct HomeFeatureList: View {
    let vehicle: BBVehicle
    let onSelect: (HomeFeatureID) -> Void

    private var entries: [HomeFeatureID] {
        var items: [HomeFeatureID] = [.safety, .reservation, .diagnostics, .trips]
        if vehicle.bleFunc == "1", vehicle.account?.brandEnum != .fake { items.append(.digitalKey) }
        items.append(vehicle.account?.brandEnum == .fake ? .simulation : .userSettings)
        return items + [.more]
    }

    private func detail(_ item: HomeFeatureID) -> String? {
        let fake = vehicle.account?.brandEnum == .fake
        switch item {
        case .safety:
            if vehicle.reportedDoors?.anyOpen == true { return "车门未关" }
            if vehicle.anyReportedWindowOpen == true { return "车窗未关" }
            if vehicle.trunkOpen == true { return "后备箱未关" }
            return "门窗 · 胎压"
        case .diagnostics:
            if let faults = vehicle.cabinStatus?.kiaFaults, !faults.isEmpty { return "\(faults.count) 项提示" }
            return fake ? "模拟车辆" : nil
        case .simulation: return "仅本地"
        case .digitalKey: return "微信小程序"
        case .reservation: return fake ? "仅预览" : nil
        case .trips: return fake ? "模拟油量与里程" : nil
        default: return nil
        }
    }

    var body: some View {
        DSCard(padding: 0) {
            VStack(spacing: 0) {
                ForEach(entries, id: \.self) { item in
                    Button { onSelect(item) } label: {
                        HStack(spacing: DSSpacing.sm) {
                            Image(systemName: item.icon)
                                .dsText(.body.weight(.medium))
                                .frame(width: 24)
                                .accessibilityHidden(true)
                            Text(item.title).dsText(DSTypography.rowLabel)
                            Spacer(minLength: 0)
                            if let subtitle = detail(item) {
                                Text(subtitle)
                                    .font(.footnote)
                                    .foregroundStyle(DSColor.textSecondary)
                                    .multilineTextAlignment(.trailing)
                                    .lineLimit(2)
                            }
                            HomeDisclosure()
                        }
                        .padding(.vertical, DSSpacing.sm)
                        .frame(minHeight: 56)
                        .padding(.horizontal, DSSpacing.md)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(DSPressStyle())
                    if item != entries.last {
                        DSHairlineDivider(inset: 0).padding(.leading, DSSpacing.md + 24 + DSSpacing.sm)
                    }
                }
            }
        }
    }
}

// MARK: - ⑥ 底部车辆信息

struct HomeVehicleFooter: View {
    let vehicle: BBVehicle
    let odometerText: String?
    let onMore: () -> Void

    var body: some View {
        Button(action: onMore) {
            VStack(alignment: .leading, spacing: DSSpacing.xs) {
                HStack(spacing: DSSpacing.xs) {
                    Text(vehicle.model.isEmpty ? "车辆信息" : vehicle.model)
                        .dsText(.headline)
                        .lineLimit(2)
                    Spacer(minLength: 0)
                    Text("更多信息").dsText(.footnote, color: DSColor.textSecondary)
                        .layoutPriority(1)
                    HomeDisclosure()
                }
                HStack(alignment: .firstTextBaseline, spacing: DSSpacing.xs) {
                    Text("总里程").dsText(.subheadline, color: DSColor.textSecondary)
                    Text(odometerText ?? "未记录")
                        .dsText(.title3.weight(.semibold).monospacedDigit())
                }
                HStack(alignment: .firstTextBaseline, spacing: DSSpacing.xs) {
                    Text("车架号")
                    Text(vehicle.vin.isEmpty ? "未记录" : "•••• " + String(vehicle.vin.suffix(4)))
                        .monospaced()
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .dsText(.footnote, color: DSColor.textSecondary)
            }
            .multilineTextAlignment(.leading)
            .padding(DSSpacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(DSPressStyle())
        .accessibilityHint("查看完整车辆信息")
    }
}

/// Same continuous scene-to-card transition for guest and signed-in homes.
struct VehicleCardBackdrop: View {
    var fill: Color = DSColor.canvas

    var body: some View {
        VStack(spacing: 0) {
            LinearGradient(stops: [
                .init(color: .clear, location: 0),
                .init(color: fill.opacity(0.34), location: 0.38),
                .init(color: fill.opacity(0.90), location: 0.85),
                .init(color: fill, location: 1)
            ], startPoint: .top, endPoint: .bottom)
            .frame(height: 174)
            fill
                .overlay(alignment: .bottom) {
                    // Extend through the scroll view's bottom inset and overscroll
                    // without adding to the measured content or moving the gradient.
                    fill.frame(height: 600).offset(y: 599)
                }
        }
        .padding(.top, -32)
    }
}

struct ProgressBarTrack: View {
    let value: Double
    var tint: Color = DSColor.accent

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(DSColor.surfaceSunken)
                Capsule()
                    .fill(tint)
                    .frame(width: proxy.size.width * (min(100, max(0, value)) / 100))
            }
        }
    }
}
