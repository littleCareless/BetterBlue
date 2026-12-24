//
//  HomePageComponents.swift
//  BetterBlue
//
//  首页按小米汽车 App 参考图重建的组件群（390×844 基准）。
//
//  设计约束（来自验收规格）：
//  - 水平边距 16pt；Header 64~76pt；车名 22~24pt；续航数字 32~36pt
//  - 3D 场景全宽、高 240~280pt，车辆投影宽约占屏幕 78~85%
//  - 快捷按钮 4 个，直径 52~56pt
//  - 双列卡片高 148~164pt，间距 8~12pt，圆角 16pt
//  - 功能列表行高 52~56pt
//
//  所有数据均来自真实车辆字段；缺失显示空态，不伪造。
//

import BetterBlueKit
import MapKit
import SwiftUI

// MARK: - ① 首页沉浸式车辆场景

struct HomeHeroStage: View {
    let vehicle: BBVehicle
    let primaryColor: Color
    let displayName: String
    let isLocked: Bool?
    let updatedText: String?
    let rangeText: String?
    let rangeUnit: String
    let rangeCaption: String
    let energyPercent: Double?
    let progressIsFuel: Bool
    let height: CGFloat
    let showsOverheadStatus: Bool
    @Binding var cameraFraming: VehicleCameraFraming
    var pull: CGFloat = 0
    var allowsManualCamera = true
    var reportsUnitySlot = true
    @Environment(\.vehicleUnityEnabled) private var unityEnabled
    @Environment(\.vehicleUnityPresenting) private var unityPresenting
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewBuilder
    private var expandedStatus: some View {
        if showsOverheadStatus && unityPresenting {
            HomeVehicleStatusOverlay(vehicle: vehicle)
        }
    }

    var body: some View {
        ZStack {
            if unityPresenting {
                if allowsManualCamera {
                    VehicleCameraTouchLayer(framing: $cameraFraming, enabled: pull == 0, resetFraming: .home)
                        .allowsHitTesting(pull == 0)
                } else {
                    Color.clear
                        .allowsHitTesting(false)
                }
            } else if unityEnabled {
                ProgressView("正在加载 3D 车模").allowsHitTesting(false)
            } else {
                Text("3D 车模暂不可用").foregroundStyle(.secondary)
            }

            expandedStatus
                .opacity(Double(min(1, max(0, (pull - 0.82) / 0.18))))
                .accessibilityHidden(pull < 1)
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .anchorPreference(key: UnityVehicleSlot.self, value: .bounds) { unityEnabled && reportsUnitySlot ? $0 : nil }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: unityPresenting)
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

    // 顶部：左车名+状态，右续航+能量条（严格左右排列）
    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text(displayName)
                    .font(.system(size: 23, weight: .semibold, design: .rounded))
                    .foregroundStyle(DSColor.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                HStack(spacing: 6) {
                    if let isLocked {
                        miniPill(
                            isLocked ? "已上锁" : "未上锁",
                            color: isLocked ? DSColor.success : DSColor.warning
                        )
                    }
                    if let updatedText {
                        Text(updatedText)
                            .font(.system(size: 11))
                            .foregroundStyle(DSColor.textTertiary)
                    }
                }
            }
            Spacer(minLength: 0)
            energy
        }
    }

    private func miniPill(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(color)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(color.opacity(0.13), in: Capsule())
    }

    private var energy: some View {
        VStack(alignment: .trailing, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(rangeText ?? "--")
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .foregroundStyle(DSColor.textPrimary)
                    .contentTransition(.numericText())
                Text(rangeUnit)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(DSColor.textSecondary)
            }
            Text(rangeCaption)
                .font(.system(size: 10))
                .foregroundStyle(DSColor.textTertiary)
            if let p = energyPercent {
                ProgressBarTrack(
                    value: max(0, min(100, p)),
                    tint: p <= (progressIsFuel ? 15 : 20) ? DSColor.warning : DSColor.accent
                )
                .frame(width: 92, height: 5)
            }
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
        let doors = vehicle.doorOpen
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
                .glassEffect(.regular, in: .rect(cornerRadius: 11))
                .accessibilityElement(children: .combine)
            }
        }
        .allowsHitTesting(false)
    }
}

private struct VehicleStatusMarkers: View {
    let vehicle: BBVehicle

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let height = proxy.size.height
            let doors = vehicle.doorOpen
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
        .background(Color.black.opacity(0.76), in: RoundedRectangle(cornerRadius: 11))
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 11))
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

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                if showsFuelCard {
                    Button(action: onFuel) { fuelCard }
                        .buttonStyle(.plain)
                        .overlay(alignment: .topTrailing) {
                            Button { scannerPresented = true } label: {
                                Image(systemName: "qrcode.viewfinder").frame(width: 44, height: 44)
                            }.accessibilityLabel("扫描加油二维码")
                        }
                        .sheet(isPresented: $scannerPresented) { FuelScanner() }
                } else {
                    HomeLocationCard(location: location, locationFetchedAt: locationFetchedAt, placeName: placeName, onOpen: onLocation)
                }
                if usesScenes {
                    HomeLocationCard(location: location, locationFetchedAt: locationFetchedAt, placeName: placeName, onOpen: onLocation)
                        .frame(maxWidth: .infinity)
                } else {
                    climateCard
                }
            }
            .frame(height: 148)

            if showsFuelCard && !usesScenes {
                HomeLocationCard(location: location, locationFetchedAt: locationFetchedAt, placeName: placeName, onOpen: onLocation)
                    .frame(height: 110)
            }
        }
    }

    private var fuelCard: some View {
        // An old low reading must not trigger a low-fuel warning.
        let tint = presence == .offline ? DSColor.textTertiary
            : ((fuelPercent ?? 100) <= 15 ? DSColor.warning : DSColor.accent)
        return metricCard(
            title: stations?.count.map { "附近 \($0) 站 · 油量" } ?? "油量 · 附近油站", value: fuelPercent.map { "\(Int($0.rounded()))" } ?? "—", unit: "%",
            footer: presence == .offline ? "多日未更新" : (presence == .stale ? "数据可能已过期" : "燃油续航"),
            footerValue: fuelRangeText ?? "—"
        ) {
            if let fuelPercent {
                ProgressBarTrack(value: fuelPercent, tint: tint)
                    .frame(height: 5)
            }
        }
    }

    private var climateCard: some View {
        VStack(spacing: DSSpacing.xxs) {
            Button { onClimate(nil) } label: {
                VStack(alignment: .leading, spacing: DSSpacing.xxs) {
                    HStack {
                        Text("空调设定温度")
                        Spacer()
                        Image(systemName: "chevron.right")
                    }
                    .dsText(DSTypography.label, color: DSColor.textSecondary)
                    Text(presence == .live ? (setPoint ?? (climateOn == false ? "已关闭" : "—")) : "状态未知")
                        .dsText(DSTypography.metricSmall)
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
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
        }
        .padding(DSSpacing.sm)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: DSRadius.card))
    }

    private func metricCard<Detail: View>(
        title: String, value: String, unit: String?, footer: String, footerValue: String,
        @ViewBuilder detail: () -> Detail
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(DSColor.textSecondary)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .contentTransition(.numericText())
                if let unit {
                    Text(unit)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(DSColor.textSecondary)
                }
            }
            .foregroundStyle(DSColor.textPrimary)
            .lineLimit(1)
            .minimumScaleFactor(0.75)

            detail()
                .frame(maxWidth: .infinity, minHeight: 14, alignment: .leading)
            Spacer(minLength: 2)
            HStack(spacing: 4) {
                Text(footer)
                Spacer(minLength: 2)
                Text(footerValue).fontWeight(.semibold)
            }
            .font(.system(size: 10))
            .foregroundStyle(DSColor.textSecondary)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 18))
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
        guard let location, location.hasCoordinates else { return nil }
        let point = CLLocationCoordinate2D(latitude: location.latitude, longitude: location.longitude)
        return CLLocationCoordinate2DIsValid(point) ? point : nil
    }

    private var locationKey: String? {
        coordinate.map {
            "\(Int(($0.latitude * 100000).rounded())):\(Int(($0.longitude * 100000).rounded())):\(locale.identifier)"
        }
    }

    private var locationLabel: String {
        guard coordinate != nil else { return "暂未获取定位" }
        return placeName ?? "查看车辆定位"
    }

    var body: some View {
        Button(action: onOpen) {
            ZStack(alignment: .topLeading) {
                if let coordinate {
                    Map(initialPosition: .region(MKCoordinateRegion(
                        center: coordinate, latitudinalMeters: 850, longitudinalMeters: 850
                    )), interactionModes: []) {
                        Annotation("车辆位置", coordinate: coordinate) {
                            Image(systemName: "location.fill")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(DSColor.accent)
                                .padding(6)
                                .glassEffect(.regular, in: Circle())
                        }
                    }
                    .mapStyle(.standard(pointsOfInterest: .excludingAll))
                    .environment(\.locale, locale)
                    .id(locationKey)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                } else {
                    MapBackground(hasLocation: false)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(locationFetchedAt.map { "车辆位置 · " + ChinaDisplayTime.compact($0) } ?? "车辆位置")
                        .font(.system(size: 10))
                        .foregroundStyle(DSColor.textSecondary)
                    Text(locationLabel)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(DSColor.textPrimary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 11))
                .padding(8)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .contentShape(RoundedRectangle(cornerRadius: 18))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("车辆位置，\(locationLabel)")
    }
}

// MARK: - 抽象地图背景（空状态保留地图结构，不伪造位置）

struct MapBackground: View {
    let hasLocation: Bool
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            let isDark = colorScheme == .dark
            // Match the current appearance for the map placeholder.
            context.fill(Path(CGRect(origin: .zero, size: size)),
                         with: .color(Color(hex: isDark ? 0x171F2A : 0xEDF1EA)))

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
                             with: .color(Color(hex: isDark ? 0x242F3D : 0xDCE6D9)))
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
                           with: .color(Color(hex: isDark ? 0x465469 : 0xFFFFFF)),
                           lineWidth: 2.5)

            // 定位有效时，地图略微提亮强调（不画假坐标点）
            if !hasLocation {
                context.fill(Path(CGRect(origin: .zero, size: size)),
                             with: .color((isDark ? Color.black : Color.white).opacity(0.12)))
            }
        }
    }
}

// MARK: - ⑤ 聚合功能入口（单一容器）

enum HomeFeatureID: String, CaseIterable {
    case digitalKey, userSettings, safety, diagnostics, trips, reservation, notifications, more

    var title: String {
        switch self {
        case .digitalKey: "蓝牙钥匙管理"
        case .userSettings: "用户设定"
        case .safety: "安全"
        case .diagnostics: "车辆诊断"
        case .trips: "行程与油耗"
        case .reservation: "预约启动"
        case .notifications: "提醒设置"
        case .more: "更多"
        }
    }
    var icon: String {
        switch self {
        case .digitalKey: "key.fill"
        case .userSettings: "slider.horizontal.3"
        case .safety: "shield.lefthalf.filled"
        case .diagnostics: "stethoscope"
        case .trips: "road.lanes"
        case .reservation: "clock.badge.checkmark"
        case .notifications: "bell.badge"
        case .more: "ellipsis.circle"
        }
    }
}

struct HomeFeatureList: View {
    let onSelect: (HomeFeatureID) -> Void

    private let entries: [HomeFeatureID] = [.reservation, .diagnostics, .trips, .userSettings]

    var body: some View {
        // 精简后台风：无图标、无分割线，只保留文字 + 箭头。
        VStack(spacing: 0) {
            ForEach(entries, id: \.self) { item in
                Button { onSelect(item) } label: {
                    HStack(spacing: 0) {
                        Text(item.title)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(DSColor.textPrimary)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(DSColor.textTertiary)
                    }
                    .frame(height: 50)
                    .padding(.horizontal, 16)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
    }
}

// MARK: - ⑥ 底部车辆信息

struct HomeVehicleFooter: View {
    let vehicle: BBVehicle
    let odometerText: String?
    let onMore: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            footerLine("车型号", value: vehicle.model, emphasized: true)
            footerLine("公里数", value: odometerText ?? "未记录")
            footerLine("车架号", value: vehicle.vin, truncates: true)

            Button(action: onMore) {
                HStack(spacing: 5) {
                    Text("更多车辆信息")
                    Image(systemName: "arrow.right")
                        .font(.system(size: 11, weight: .semibold))
                }
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(DSColor.accent)
                .padding(.horizontal, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.glass)
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
        .padding(.vertical, 18)
    }

    private func footerLine(_ title: String, value: String, emphasized: Bool = false, truncates: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("\(title)：")
                .foregroundStyle(DSColor.textTertiary)
            Text(value)
                .foregroundStyle(emphasized ? DSColor.textSecondary : DSColor.textTertiary)
                .lineLimit(1)
                .truncationMode(truncates ? .middle : .tail)
        }
        .font(.system(size: emphasized ? 13 : 11, weight: emphasized ? .semibold : .regular))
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
