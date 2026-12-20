//
//  MainView.swift
//  BetterBlue
//
//  Created by Mark Schmidt on 7/14/25.
//

import BetterBlueKit
import MapKit
import SwiftData
import SwiftUI
import WidgetKit

struct ConsoleProgressKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

@MainActor
@Observable
final class VehicleMirrorPreferences {
    static let shared = VehicleMirrorPreferences()
    private var disabled = Set<String>()

    func observe(_ settings: KiaCPWSettings, vehicleID: String) {
        guard !vehicleID.isEmpty, settings.syncState == .synced,
              let row = settings.rows.first(where: { $0.key == KiaCPWSettings.mirrorUnlock }),
              !row.pending, row.matchesDefinition else { return }
        if row.rawValue == "0" { disabled.insert(vehicleID) }
        if row.rawValue == "1" { disabled.remove(vehicleID) }
    }

    func state(for vehicle: BBVehicle?) -> VehicleRenderBridge.MirrorState {
        guard let vehicle else { return .init() }
        let key = ObjectIdentifier(vehicle)
        guard !disabled.contains(vehicle.regId) else { return .init(owner: key, pose: .open) }
        switch vehicle.lockStatus {
        case .locked: return .init(owner: key, pose: .folded)
        case .unlocked: return .init(owner: key, pose: .open)
        case .unknown, nil: return .init(owner: key)
        }
    }
}

struct MainView: View {
    @State private var consoleProgress: CGFloat = 0
    @State private var collapsedBottomInset: CGFloat = 0
    private enum MainTab: Hashable {
        case status, vehicle, profile
    }

    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Query private var accounts: [BBAccount]
    @Query(
        filter: #Predicate<BBVehicle> { vehicle in !vehicle.isHidden },
        sort: \BBVehicle.sortOrder,
    ) private var displayedVehicles: [BBVehicle]

    private let vehicleRefresh = VehicleRefreshCoordinator.shared
    private let weatherManager = WeatherManager.shared
    @AppStorage("vehicleChinaClockLighting") private var chinaClockLighting = false
    @AppStorage("profileAppearance") private var sceneAppearance = "system"

    private var useChinaClock: Bool {
        guard chinaClockLighting, sceneAppearance == "system", let vehicle = currentVehicle,
              vehicle.account?.brandEnum == .kia, vehicle.account?.regionEnum == .china,
              let location = vehicle.location else { return false }
        return (18.0...54.0).contains(location.latitude) && (73.0...135.0).contains(location.longitude)
    }
    @State private var selectedTab: MainTab = .vehicle
    /// Debug launch option for opening the add-account sheet.
    @State private var showingAddAccount = false
    /// Tag printed on first init + on key events so we can tell if
    /// MainView itself is being reinstantiated (which would reset
    /// `@State`). Random per-instance, stable for the lifetime of
    /// the struct.
    private let instanceTag = String(UUID().uuidString.prefix(6))

    @State private var selectedVehicleIndex = 0
    /// Owned here (not in `PersistentVehicleSheet`) so the MFA verify
    /// sheet survives the `scenePhase != .active` view-tree swap in
    /// `stateContent` below. If this lived on the per-vehicle sheet,
    /// backgrounding the app during MFA would tear the sheet down
    /// and the user would be stuck in a re-auth loop on return.
    @State private var mfaState = MFAFlowState()
    /// Same hoisting rationale as `mfaState` — owns the presentation
    /// state for every per-vehicle informational sheet (vehicle info,
    /// account info, HTTP logs, climate/charge settings, error
    /// details, etc.). All 8 are driven by `presentation.active` and
    /// rendered by a single `.sheet(item:)` on `mainContent`.
    @AppStorage("pendingReservationNotification") private var pendingReservation = ""
    @State private var sheetPresentation = VehicleSheetPresentation()
    @State private var mapCameraPosition: MapCameraPosition?
    @State private var markerMenuPosition = CGPoint.zero
    @State private var isLoading = false
    @State private var unboundAccounts = Set<UUID>()
    @State private var showBindingHelp = false
    @State private var bindingUnavailable = false
    @Environment(\.openURL) private var openBindingURL
    @State var lastError: APIError?

    /// The part of the map the vehicle sheet covers, reported by
    /// `VehicleHomeContainer`: the selected vehicle's collapsed card
    /// height while the marker rides above the card, the card's width
    /// where it goes beside the card instead (iPhone landscape), and
    /// nothing once the window is wide enough that the card sits
    /// beside open map. Fed to `SimpleMapView` as safe-area insets so
    /// the marker is centered in whatever map area is unobstructed.
    @State private var mapSheetInsets = MapSheetInsets()
    /// Whether the vehicle sheet covers the map's recenter button.
    @State private var sheetCoversRecenterButton = false
    /// Whether the user has moved the map off the selected vehicle, and
    /// the way back (see `RecenterButton`).
    @State private var mapRecentering = MapRecentering()
    /// Whether a vehicle sheet can rise over the toolbar's trailing item
    /// at all in this window, reported by `VehicleHomeContainer` — the
    /// common case, an iPhone in portrait, until it says otherwise.
    @State private var sheetCanCoverToolbar = true
    @State private var mapRegion = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 25.0, longitude: -100.0),
        span: MKCoordinateSpan(latitudeDelta: 50.0, longitudeDelta: 60.0),
    )
    /// Country-level region for the device's locale, geocoded once and
    /// cached — the map falls back to this when the selected vehicle has
    /// no usable location (no GPS fix / null island).
    @State private var localeFallbackRegion: MKCoordinateRegion?
    /// Guards against kicking off a second geocode while one is running.
    @State private var isGeocodingLocaleRegion = false

    var currentVehicle: BBVehicle? {
        guard selectedVehicleIndex < displayedVehicles.count else {
            return nil
        }
        return displayedVehicles[selectedVehicleIndex]
    }

    // MARK: - Map Centering Logic

    /// 调试：创建假账号与一台电动车，供模拟器冒烟测试使用。
    /// 只在 `-SeedFakeAccount` 启动参数下调用，且已有账号时不做任何事。
    @MainActor
    private func seedFakeAccountForDebug() async {
        let existing = (try? modelContext.fetch(FetchDescriptor<BBAccount>())) ?? []
        NSLog("%@", "[SeedFakeAccount] start existing=\(existing.count)")
        guard existing.isEmpty else { return }
        let account = BBAccount(
            username: "testaccount@betterblue.com",
            password: "betterblue",
            refreshToken: "",
            pin: "",
            brand: .fake,
            region: .usa
        )
        modelContext.insert(account)
        let vehicle = BBVehicle(from: Vehicle(
            vin: "KNAFAKE0000000001",
            regId: "FAKE001",
            model: "起亚 K5 凯酷",
            accountId: account.id,
            fuelType: .gas,
            generation: 3,
            odometer: Distance(length: 21_000, units: .kilometers)
        ))
        // 预置一份合理的车况，让 -OpenPage 冒烟测试能看到真实数值
        // （假客户端读取车辆自身保存的状态，而不是凭空生成）。
        vehicle.gasRange = VehicleStatus.FuelRange(range: Distance(length: 412, units: .kilometers), percentage: 78)
        vehicle.lockStatus = .locked
        vehicle.climateStatus = VehicleStatus.ClimateStatus(
            defrostOn: false,
            airControlOn: true,
            steeringWheelHeatingOn: false,
            temperature: Temperature(value: 22, units: .celsius)
        )
        vehicle.doorOpen = VehicleStatus.DoorStatus(
            frontLeft: false, frontRight: false, backLeft: false, backRight: false
        )
        vehicle.windowOpen = VehicleStatus.WindowStatus(
            frontLeft: false, frontRight: false, backLeft: false, backRight: false
        )
        vehicle.trunkOpen = false
        vehicle.hoodOpen = false
        vehicle.sunroofOpen = false
        vehicle.tirePressureWarning = VehicleStatus.TirePressureWarning(
            frontLeft: false, frontRight: false, rearLeft: false, rearRight: false, all: false
        )
        vehicle.location = VehicleStatus.Location(latitude: 31.2304, longitude: 121.4737)
        vehicle.battery12V = 82
        vehicle.syncDate = Date()
        vehicle.lastUpdated = Date()
        modelContext.insert(vehicle)
        vehicle.account = account
        try? modelContext.save()
        try? await account.initialize(modelContext: modelContext)
        try? await account.loadVehicles(modelContext: modelContext)
        try? await account.fetchAndUpdateVehicleStatus(for: vehicle, modelContext: modelContext)
        NSLog("%@", "[SeedFakeAccount] seeded \(account.username) / \(vehicle.vin) exists=\((try? modelContext.fetchCount(FetchDescriptor<BBAccount>())) ?? -1)")
    }

    /// Centralized map centering configuration
    private enum MapCenteringConfig {
        static let defaultSpan = MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.01)
        static let animationDuration: Double = 0.8
        static let minimumSignificantChange: Double = 0.0001 // ~11 meters
    }

    /// Determine the map center for a vehicle. This is simply the
    /// vehicle's own coordinate: the offset that keeps the
    /// marker clear of the sheet is handled by the map's
    /// safe-area insets (`mapSheetInsets`) rather than by
    /// shifting the region's center — a pixel-to-degree conversion
    /// that only held for one screen aspect ratio.
    private func calculateMapCenter(
        for vehicle: BBVehicle,
    ) -> CLLocationCoordinate2D {
        vehicle.coordinate ?? CLLocationCoordinate2D()
    }

    /// Check if the current map region is significantly different from the target
    private func shouldUpdateMapRegion(
        to newCenter: CLLocationCoordinate2D,
    ) -> Bool {
        let latDiff = abs(mapRegion.center.latitude - newCenter.latitude)
        let lonDiff = abs(mapRegion.center.longitude - newCenter.longitude)
        let shouldUpdate = latDiff > MapCenteringConfig.minimumSignificantChange ||
            lonDiff > MapCenteringConfig.minimumSignificantChange

        return shouldUpdate
    }

    private var widgetSummaries: [WidgetVehicleSummary] {
        guard !accounts.isEmpty else { return [] }
        return displayedVehicles.map {
            WidgetVehicleSummary($0, controls: QuickCommandSlots.widgetControls(vin: $0.vin))
        }
    }

    var body: some View {
        mainContent
            .onChange(of: scenePhase, initial: true) { old, new in
                vehicleRefresh.lifecycle(active: new == .active, background: new == .background,
                                         vehicle: currentVehicle, homeVisible: selectedTab == .vehicle || selectedTab == .status, context: modelContext)
                BBLogger.info(.app, "[SVI-\(instanceTag)] scenePhase \(old) → \(new) (idx=\(selectedVehicleIndex), count=\(displayedVehicles.count))")
                if new == .background {
                    weatherManager.cancel()
                    finishStoreWorkBeforeSuspension()
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: QuickCommandSlots.changed)) { _ in
                WidgetVehicleSummary.publish(widgetSummaries)
            }
            .onChange(of: widgetSummaries, initial: true) { _, summaries in
                WidgetVehicleSummary.publish(summaries)
            }
            .onAppear {
            if ProcessInfo.processInfo.arguments.contains("-AutoOpenAddAccount") { showingAddAccount = true }
            // 调试：-SeedFakeAccount 在没有账号时写入一个假账号与车辆，
            // 用于 -OpenPage 冒烟测试（与 -OpenPage 一样属于调试启动参数）。
            if ProcessInfo.processInfo.arguments.contains("-SeedFakeAccount") {
                NSLog("%@", "[SeedFakeAccount] requested, args=\(ProcessInfo.processInfo.arguments)")
                Task { await seedFakeAccountForDebug() }
            }
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-BLEKeyReadCheck") {
                Task { @MainActor in
                    guard let car = currentVehicle, let account = car.account else {
                        print("[DKC] no selected vehicle")
                        return
                    }
                    do {
                        try await account.checkBLECapability(car, context: modelContext)
                    } catch {
                        print("[DKC] vehicle lookup failed", String(describing: type(of: error)), (error as? APIError)?.code ?? 0)
                        return
                    }
                    guard car.bleFunc == "1" else {
                        print("[DKC] capability unavailable")
                        return
                    }
                    print("[DKC] supported")
                    // Avoid racing the initial account and vehicle refresh.
                    try? await Task.sleep(for: .seconds(4))
                    do {
                        let profile = try await account.fetchChinaVehicleProfile(vin: car.vin, modelContext: modelContext)
                        func report(_ fields: [String: KiaJSONValue], path: String) {
                            for (key, value) in fields {
                                if ["protocolType", "vehicleType", "ccuCCS2ProtocolSupport"].contains(key) {
                                    print("[DKC]", path + "." + key, value.intValue as Any)
                                }
                                if let nested = value.objectValue { report(nested, path: path + "." + key) }
                            }
                        }
                        report(profile.raw, path: "profile")
                        print("[DKC] profile sections", profile.raw.count, "window control", profile.supportsWindowOpenClose as Any,
                              "excluded settings", profile.excludedCPWKeys.count)
                    } catch {
                        print("[DKC] profile unavailable", type(of: error), (error as? APIError)?.code ?? 0)
                    }
                    sheetPresentation.show(.digitalKey(vehicle: car))
                }
            }
            #endif
            // 调试：-OpenPage status|autocare|userset|noti|reservation|more 直接打开页面做静态验证
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            if let idx = ProcessInfo.processInfo.arguments.firstIndex(of: "-OpenPage"),
               idx + 1 < ProcessInfo.processInfo.arguments.count,
               let acct = (try? modelContext.fetch(FetchDescriptor<BBAccount>()))?.first,
               let veh = acct.safeVehicles.first {
                NSLog("%@", "[OpenPage] page=\(ProcessInfo.processInfo.arguments[idx + 1])")
                switch ProcessInfo.processInfo.arguments[idx + 1] {
                case "status": sheetPresentation.show(.vehicleStatus(vehicle: veh))
                case "autocare": sheetPresentation.show(.autoCare(vehicle: veh))
                case "trips": sheetPresentation.show(.tripDetails(vehicle: veh))
                case "vehicleinfo": sheetPresentation.show(.vehicleInfo(vehicle: veh))
                case "nccw": sheetPresentation.show(.nccwTest(vehicle: veh))
                case "userset": sheetPresentation.show(.userSettings(vehicle: veh))
                case "noti": sheetPresentation.show(.more(vehicle: veh))
                case "reservation": sheetPresentation.show(.engineReservation(vehicle: veh))
                case "more": sheetPresentation.show(.more(vehicle: veh))
                case "map": sheetPresentation.show(.vehicleMap(vehicle: veh))
                case "settings": sheetPresentation.show(.settings)
                case "security": sheetPresentation.show(.accountInfo(account: acct))
                case "scene": selectedTab = .vehicle
                case "profile": selectedTab = .profile
                default: break
                }
            }
            }
            // 中国区账号：确保公制单位（公里/摄氏度）
            if let accounts = try? modelContext.fetch(FetchDescriptor<BBAccount>()),
               accounts.contains(where: { $0.brand == "kia" && $0.region == "CN" }) {
                AppSettings.shared.preferredDistanceUnit = .kilometers
                if AppSettings.shared.preferredTemperatureUnit == .fahrenheit {
                    AppSettings.shared.preferredTemperatureUnit = .celsius
                }
            }
                BBLogger.info(.app, "[SVI-\(instanceTag)] MainView .onAppear (idx=\(selectedVehicleIndex), count=\(displayedVehicles.count))")
                applyMinimumWindowSize()
                // Center the map on the current vehicle. Pure
                // map operation — does NOT touch
                // `selectedVehicleIndex` (that was the bug
                // `centerOnFirstAvailableVehicle` introduced on
                // every return-from-background). On cold launch
                // with cached SwiftData, currentVehicle is
                // already populated here, so the map renders
                // zoomed in on the right vehicle from the start
                // instead of showing a continent-scale view
                // until the user swipes. updateMapRegion falls
                // back to the locale-region view when the vehicle
                // has no usable coordinate.
                if currentVehicle != nil {
                    updateMapRegion(reason: "initial view appearance")
                }
                if displayedVehicles.isEmpty, !accounts.isEmpty, !isLoading, !accounts.contains(where: { $0.regionEnum == .china && $0.brandEnum == .kia }) {
                    Task { await loadVehiclesForAllAccounts() }
                }
            }
            .onChange(of: currentVehicle?.location, initial: true) { _, _ in
                // `initial: true` catches the cold-launch case
                // where displayedVehicles populates asynchronously
                // — the .onAppear above runs before
                // currentVehicle is valid, so we'd otherwise be
                // stuck on the continent-scale default region
                // until the user swiped. Runs for nil/(0,0)
                // locations too: updateMapRegion then applies the
                // missing-location fallback region instead.
                if currentVehicle != nil {
                    updateMapRegion(reason: "vehicle location updated")
                }
            }
            .onChange(of: displayedVehicles.count) { oldCount, newCount in
                BBLogger.info(.app, "[SVI] count: \(oldCount) → \(newCount), idx=\(selectedVehicleIndex)")
                // If vehicles were removed/hidden, ensure selectedVehicleIndex is valid
                if selectedVehicleIndex >= displayedVehicles.count,
                   !displayedVehicles.isEmpty {
                    let clamped = min(selectedVehicleIndex, displayedVehicles.count - 1)
                    BBLogger.info(.app, "[SVI] clamping \(selectedVehicleIndex) → \(clamped) (count=\(displayedVehicles.count))")
                    selectedVehicleIndex = clamped
                }

                // Only update map region if this is a meaningful change after startup
                if currentVehicle != nil, oldCount > 0 {
                    // Only recenter if we're removing vehicles,
                    // not adding them during startup
                    if newCount < oldCount {
                        updateMapRegion(
                            reason: "vehicles removed, recentering (onChange)",
                        )
                    } else {
                        BBLogger.debug(.app, "MapCentering: Vehicles added, but keeping current position")
                    }
                }
            }
            .onChange(of: currentVehicle?.id) { _, _ in
                vehicleRefresh.show(currentVehicle, homeVisible: selectedTab == .vehicle || selectedTab == .status, context: modelContext, reason: .vehicleChanged)
            }
            .onChange(of: selectedTab) { _, _ in
                vehicleRefresh.show(currentVehicle, homeVisible: selectedTab == .vehicle || selectedTab == .status, context: modelContext, reason: .homePageVisible)
            }
            .onChange(of: pendingReservation, initial: true) { _, identifier in
                guard !identifier.isEmpty else { return }
                pendingReservation = ""
                for (index, car) in displayedVehicles.enumerated() where car.isChinaKia {
                    guard let saved = car.offlinePages.load(ReservationNotice.key, as: KiaReservationReceipt.self)?.value,
                          !saved.cancelled, ReservationNotice.identifiers(saved).contains(identifier) else { continue }
                    selectedVehicleIndex = index
                    selectedTab = .vehicle
                    sheetPresentation.show(.engineReservation(vehicle: car))
                    break
                }
            }
            .onReceive(
                NotificationCenter.default.publisher(for: .selectVehicle),
            ) { notification in
                guard let vin = notification.object as? String else { return }
                if let index = displayedVehicles.firstIndex(where: {
                    $0.vin == vin
                }) {
                    BBLogger.info(.app, "[SVI] selectVehicle notification → \(index) (vin=\(vin))")
                    selectedTab = .vehicle
                    selectedVehicleIndex = index
                    WidgetControlRoute.shared.pending = nil
                    if let id = notification.userInfo?["control"] as? String,
                       QuickCommandSlots.load(vin: vin).prefix(4).contains(id) {
                        WidgetControlRoute.shared.pending = .init(vin: vin, command: id)
                    }
                    updateMapRegion(reason: "deep link to vehicle")
                    // Asked for by name, the vehicle gets the map back
                    // even if it was already the one selected.
                    mapRecentering.recenter()
                    vehicleRefresh.show(currentVehicle, homeVisible: selectedTab == .vehicle, context: modelContext, reason: .homePageVisible)
                }
            }
    }

    /// Leaving the app: save now rather than let autosave fire after the
    /// app is suspended, and stay awake while CloudKit exports the save
    /// (and finishes anything else under way) — a write to the App Group
    /// store still in progress at suspension gets the app killed
    /// (0xdead10cc).
    private func finishStoreWorkBeforeSuspension() {
        let backgroundTask = BackgroundTask(name: "BetterBlue.enterBackground")
        try? modelContext.save()
        Task {
            await CloudKitSyncMonitor.shared.waitUntilIdle(deadline: .now + .seconds(20))
            backgroundTask.end()
        }
    }

    /// True when there are vehicles to show: the map fills the
    /// navigation stack and the vehicle sheet rides on top of it.
    private var showsVehicles: Bool {
        !accounts.isEmpty && !displayedVehicles.isEmpty && lastError == nil
    }

    /// The page behind the vehicle sheet. The vehicle screen is no
    /// longer a map with a panel floating over it: it is a dark page with
    /// the car at the top and its controls below. The map still exists —
    /// 车辆位置, opened from the sheet's 导航 action — but it is a place
    /// the user goes to, not the surface they live on.
    @ViewBuilder
    private var pageBackground: some View {
        ZStack(alignment: .top) {
            DSColor.canvas
            RadialGradient(
                colors: [DSColor.accent.opacity(0.12), DSColor.canvas.opacity(0)],
                center: .top,
                startRadius: 0,
                endRadius: 520
            )
            .frame(height: 560)
        }
        .ignoresSafeArea()
        .modifier(VehicleFallbackBackdrop())
    }

    /// The map under the vehicle sheet (the sheet itself is layered
    /// on in `mainContent`).
    @ViewBuilder
    private var vehicleMap: some View {
        mapLayer
            .overlay(alignment: .top) {
                // Explains the marker-less, zoomed-out map when the API
                // returned no GPS fix for the selected vehicle.
                if let vehicle = currentVehicle, vehicle.coordinate == nil {
                    missingLocationBanner(for: vehicle)
                }
            }
    }

    /// The map, sized so that interactive window resizes never change
    /// MapKit's drawable size. On iPad (windowing, split view, Stage
    /// Manager) MapKit takes on the order of seconds to re-render a
    /// resized view in the simulator, during which the system shows a
    /// stretched snapshot of the whole app — the sheet appeared to
    /// wobble and lag the window edge. Rendering into a fixed canvas
    /// the size of the screen's larger dimension, anchored top-leading,
    /// means a resize only reveals more or less of an already-rendered
    /// map. Safe-area insets tell MapKit where the window's visible
    /// region is (the canvas overhang plus the sheet), so the camera
    /// still centers the marker in the visible area. iPhone windows
    /// don't resize interactively, so they keep the live-sized map.
    @ViewBuilder
    private var mapLayer: some View {
        if let canvas = MapCanvas.size {
            GeometryReader { geo in
                Color.clear
                    .background(alignment: .topLeading) {
                        SimpleMapView(
                            currentVehicle: currentVehicle,
                            mapRegion: $mapRegion,
                            recentering: mapRecentering,
                            sheetInsets: mapSheetInsets,
                            canvasSlack: (
                                trailing: max(0, canvas.width - geo.size.width),
                                bottom: max(0, canvas.height - geo.size.height)
                            )
                        )
                        .frame(width: canvas.width, height: canvas.height)
                    }
            }
            .ignoresSafeArea()
        } else {
            SimpleMapView(
                currentVehicle: currentVehicle,
                mapRegion: $mapRegion,
                recentering: mapRecentering,
                sheetInsets: mapSheetInsets,
            )
        }
    }

    /// Glass chip pinned to the top of the map when the selected
    /// vehicle has no usable location.
    @ViewBuilder
    private func missingLocationBanner(for vehicle: BBVehicle) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "location.slash.fill")
                .foregroundStyle(.orange)
            Text("未收到 \(vehicle.displayName) 的位置")
                .font(.footnote)
                .fontWeight(.medium)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background {
            Color.clear.glassEffect(.regular, in: Capsule())
        }
        .padding(.top, 8)
        .transition(.move(edge: .top).combined(with: .opacity))
        .animation(.easeInOut(duration: 0.25), value: vehicle.coordinate == nil)
    }

    /// How far in from the side of the window the navigation bar keeps
    /// its items.
    private static let navigationBarMargin: CGFloat = 16

    /// Float the recenter button where the card can cover the toolbar.
    private var recenterButtonFloats: Bool {
        showsVehicles && sheetCanCoverToolbar
    }

    private var mainContent: some View {
        GeometryReader { window in
            TabView(selection: $selectedTab) {
                Tab("车况", systemImage: "gauge.with.dots.needle.33percent", value: MainTab.status) {
                    statusTab
                }
                Tab("控车", systemImage: "car.side.fill", value: MainTab.vehicle) {
                    vehicleTab(systemBottom: window.safeAreaInsets.bottom)
                        .onPreferenceChange(ConsoleProgressKey.self) { consoleProgress = $0 }
                        .toolbarVisibility(consoleProgress > 0 ? .hidden : .visible, for: .tabBar)
                }
                Tab("我的", systemImage: "person.crop.circle", value: MainTab.profile) {
                    profileTab
                }
            }
            .tabBarMinimizeBehavior(.never)
            #if DEBUG
            .task {
                if ProcessInfo.processInfo.arguments.contains("-RestoreCachedPlace"), let car = currentVehicle {
                    VehiclePlaceCache.shared.resolve(car)
                }
                guard ProcessInfo.processInfo.arguments.contains("-CheckNativeTabs") else { return }
                await checkNativeTabs()
            }
            #endif
            .tint(DSColor.accent)
        }
    }

    #if DEBUG
    private func checkNativeTabs() async {
        func tabBar(in view: UIView) -> UITabBar? {
            if let bar = view as? UITabBar { return bar }
            for child in view.subviews {
                if let bar = tabBar(in: child) { return bar }
            }
            return nil
        }
        for tab in [MainTab.vehicle, .profile, .status, .vehicle] {
            guard !Task.isCancelled else { return }
            selectedTab = tab
            do { try await Task.sleep(for: .seconds(tab == .vehicle ? 3 : 1.5)) } catch { return }
            for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
                for window in scene.windows {
                    guard let bar = tabBar(in: window) else { continue }
                    if tab == .vehicle {
                        if let car = currentVehicle {
                            let name = VehiclePlaceCache.shared.name(for: car)
                            NSLog("[NativeTabs] coordinates=%@ ChineseAddress=%@", String(car.location?.hasCoordinates == true),
                                  String(name?.unicodeScalars.contains { $0.properties.isIdeographic } == true))
                        }
                        // Sample the native overlay only. The separate Unity window
                        // must be visible through the middle of the vehicle stage.
                        let size = window.bounds.size
                        let rect = CGRect(x: size.width * 0.25, y: size.height * 0.24,
                                          width: size.width * 0.5, height: size.height * 0.1)
                        let format = UIGraphicsImageRendererFormat()
                        format.scale = 1
                        format.opaque = false
                        let image = UIGraphicsImageRenderer(bounds: rect, format: format).image { ctx in
                            window.layer.render(in: ctx.cgContext)
                        }
                        if let cg = image.cgImage {
                            let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8,
                                                    bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
                            context?.interpolationQuality = .high
                            context?.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                            NSLog("[NativeTabs] native overlay alpha=%d/255 unity=%@",
                                  Int(context?.data?.load(fromByteOffset: 3, as: UInt8.self) ?? 255), String(UnityRuntimeManager.shared.isPresenting(in: ObjectIdentifier(window))))
                        }
                    }
                    NSLog("[NativeTabs] %@ selected=%@ items=%d hidden=%@ bottom=%.1f",
                          String(describing: tab), bar.selectedItem?.title ?? "-", bar.items?.count ?? 0,
                          String(bar.isHidden), collapsedBottomInset)
                }
            }
        }
    }
    #endif

    private func vehicleTab(systemBottom: CGFloat) -> some View {
        vehicleContent(systemBottom: systemBottom)
            .background { DSColor.canvas.ignoresSafeArea().modifier(VehicleFallbackBackdrop()) }
            .modifier(VehicleUnityPresentation(
                active: selectedTab == .vehicle && !showingAddAccount,
                engineRunning: showsVehicles && currentVehicle?.engineOn == true,
                mirrors: VehicleMirrorPreferences.shared.state(for: showsVehicles ? currentVehicle : nil),
                weather: weatherManager.renderWeather,
                chinaClock: useChinaClock
            ))
    }

    private var statusTab: some View {
        NavigationStack {
            if showsVehicles, let vehicle = currentVehicle {
                VehicleStatusDetailView(vehicle: vehicle)
            } else {
                DSPage {
                    DSEmptyStateView(
                        icon: "gauge.with.dots.needle.33percent",
                        title: "暂无车辆状态",
                        message: "请先在「我的」中登录账号并绑定车辆",
                        actionTitle: "前往登录",
                        action: { selectedTab = .profile }
                    )
                }
                .navigationTitle("车况")
                .navigationBarTitleDisplayMode(.large)
            }
        }
        .tint(DSColor.accent)
    }

    private var profileTab: some View {
        ProfileView(
            accounts: accounts,
            vehicles: accounts.isEmpty ? [] : displayedVehicles,
            currentVehicle: accounts.isEmpty ? nil : currentVehicle,
            onLoginComplete: {
                lastError = nil
                selectedTab = .vehicle
                if displayedVehicles.isEmpty {
                    Task { await loadVehiclesForAllAccounts() }
                }
            }
        )
    }

    private func vehicleContent(systemBottom: CGFloat) -> some View {
        ZStack {
            navigationContent
            if recenterButtonFloats {
                RecenterButton(recentering: mapRecentering, isCovered: $sheetCoversRecenterButton)
                    .padding(.trailing, Self.navigationBarMargin)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            }
            // Full-page vehicle home. It renders one selected vehicle
            // directly; the vehicle page's vertical ScrollView is the
            // only scroll container in this interaction path.
            if showsVehicles {
                // The home host lays itself out through the safe areas
                // and is handed their insets as a value.
                GeometryReader { geo in
                    // Keep the camera reference stable while the native bar hides.
                    let bottom = consoleProgress > 0 ? max(systemBottom, collapsedBottomInset) : geo.safeAreaInsets.bottom
                    VehicleHomeContainer(
                        bbVehicles: displayedVehicles,
                        selectedVehicleIndex: $selectedVehicleIndex,
                        onSuccessfulRefresh: { lastError = nil },
                        mfaState: mfaState,
                        sheetPresentation: sheetPresentation,
                        safeAreaInsets: EdgeInsets(top: geo.safeAreaInsets.top, leading: geo.safeAreaInsets.leading,
                                                   bottom: bottom, trailing: geo.safeAreaInsets.trailing),
                        systemBottomInset: systemBottom,
                        mapInsets: $mapSheetInsets,
                        coversRecenterButton: $sheetCoversRecenterButton,
                        canCoverToolbar: $sheetCanCoverToolbar
                    )
                    .onChange(of: bottom, initial: true) { _, inset in
                        if consoleProgress == 0 { collapsedBottomInset = inset }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var navigationContent: some View {
        NavigationStack {
            stateContent
                .containerBackground(.clear, for: .navigation)
                .toolbar {
                    if !recenterButtonFloats, showsVehicles, mapRecentering.isOffCenter {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button {
                                mapRecentering.recenter()
                            } label: {
                                Image(systemName: RecenterButton.systemImage)
                                    .foregroundStyle(.primary)
                            }
                            .accessibilityLabel(RecenterButton.label)
                        }
                    }
                }
            .sheet(isPresented: $showingAddAccount) {
                NavigationView {
                    AddAccountView(defaultBrand: .fake)
                        .toolbar {
                            ToolbarItem(placement: .topBarLeading) {
                                Button("取消") { showingAddAccount = false }
                            }
                        }
                }
            }
            // MFA verify sheet attached at this layer (alongside the
            // other hoisted sheets) so it stays presented across the
            // scenePhase view-tree swap. Triggered from individual
            // `PersistentVehicleSheet`s when the user taps a
            // `.requiresMFA` error banner — they share the same
            // `mfaState` instance owned by MainView.
            .mfaFlow(state: mfaState)
            // Single dispatcher for every per-vehicle sheet. Same
            // hoisting reason as `.mfaFlow` above. Bindable wrapping
            // gives us the `Binding<Sheet?>` that `.sheet(item:)`
            // requires from an @Observable.
            .sheet(item: Bindable(sheetPresentation).active) { sheet in
                vehicleSheetContent(for: sheet)
            }
        }
    }

    /// Resolves a `VehicleSheetPresentation.Sheet` case into its
    /// actual view. Lives here (not in `PersistentVehicleSheet`)
    /// because the `.sheet(item:)` modifier is hosted at MainView.
    @ViewBuilder
    private func vehicleSheetContent(for sheet: VehicleSheetPresentation.Sheet) -> some View {
        switch sheet {
        case .errorDetails(let error, let onClear):
            ErrorDetailsSheet(
                error: error,
                onDismiss: { sheetPresentation.dismiss() },
                onClearError: {
                    onClear()
                    sheetPresentation.dismiss()
                }
            )
            .presentationDetents([.medium, .large])
        case .vehicleInfo(let vehicle):
            NavigationView {
                VehicleInfoView(bbVehicle: vehicle)
                    .toolbar {
                        ToolbarItem(placement: .navigationBarLeading) {
                            Button("完成") { sheetPresentation.dismiss() }
                        }
                    }
            }
        case .accountInfo(let account):
            NavigationView {
                AccountInfoView(account: account)
                    .toolbar {
                        ToolbarItem(placement: .navigationBarLeading) {
                            Button("完成") { sheetPresentation.dismiss() }
                        }
                    }
            }
        case .httpLogs(let account):
            NavigationView {
                HTTPLogView(accountId: account.id, transition: nil)
                    .toolbar {
                        ToolbarItem(placement: .navigationBarLeading) {
                            Button("完成") { sheetPresentation.dismiss() }
                        }
                    }
            }
        case .vehicleConfiguration(let vehicle):
            NavigationView {
                FakeVehicleDetailView(vehicle: vehicle)
                    .navigationTitle("配置车辆")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .navigationBarLeading) {
                            Button("完成") { sheetPresentation.dismiss() }
                        }
                    }
            }
        case .tripDetails(let vehicle):
            NavigationView {
                Group {
                    ChinaTripView(vehicle: vehicle)
                }
                    .toolbar {
                        ToolbarItem(placement: .navigationBarLeading) {
                            Button("完成") { sheetPresentation.dismiss() }
                        }
                    }
            }
        case .surroundView(let vehicle):
            NavigationView {
                SurroundViewMonitorView(bbVehicle: vehicle)
                    .toolbar {
                        ToolbarItem(placement: .navigationBarLeading) {
                            Button("完成") { sheetPresentation.dismiss() }
                        }
                    }
            }
        case .climateSettings(let vehicle, let extreme):
            ClimateSettingsSheet(vehicle: vehicle, extreme: extreme)
        case .vehicleStatus(let vehicle):
            NavigationView {
                VehicleStatusDetailView(vehicle: vehicle)
                    .toolbar {
                        ToolbarItem(placement: .navigationBarLeading) {
                            Button("完成") { sheetPresentation.dismiss() }
                        }
                    }
            }
        case .nccwTest(let vehicle):
            NavigationView {
                SafetyScoreView(vehicle: vehicle)
                    .toolbar {
                        ToolbarItem(placement: .navigationBarLeading) {
                            Button("完成") { sheetPresentation.dismiss() }
                        }
                    }
            }
            .presentationDetents([.large])
        case .autoCare(let vehicle):
            NavigationView {
                AutoCareView(vehicle: vehicle)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .toolbar {
                        ToolbarItem(placement: .navigationBarLeading) {
                            Button("完成") { sheetPresentation.dismiss() }
                        }
                    }
            }
            .presentationDetents([.large])
        case .engineReservation(let vehicle):
            NavigationView {
                EngineReservationView(vehicle: vehicle)
                    .toolbar {
                        ToolbarItem(placement: .navigationBarLeading) {
                            Button("完成") { sheetPresentation.dismiss() }
                        }
                    }
            }
        case .more(let vehicle):
            NavigationView {
                MoreView(vehicle: vehicle)
                    .toolbar {
                        ToolbarItem(placement: .navigationBarLeading) {
                            Button("完成") { sheetPresentation.dismiss() }
                        }
                    }
            }
        case .vehicleMap(let vehicle):
            NavigationView {
                VehicleMapSheet(vehicle: vehicle)
                    .toolbar {
                        ToolbarItem(placement: .navigationBarLeading) {
                            Button("完成") { sheetPresentation.dismiss() }
                        }
                    }
            }
            .presentationDetents([.large])
        case .digitalKey(let vehicle):
            NavigationView {
                BLEKeyManagementView(vehicle: vehicle)
                    .toolbar {
                        ToolbarItem(placement: .navigationBarLeading) {
                            Button("完成") { sheetPresentation.dismiss() }
                        }
                    }
            }
        case .settings:
            // SettingsView 自带导航容器与"完成"按钮，这里不再包一层。
            SettingsView()
        case .userSettings(let vehicle):
            NavigationView {
                KiaCpwSettingsView(vehicle: vehicle)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .toolbar {
                        ToolbarItem(placement: .navigationBarLeading) {
                            Button("完成") { sheetPresentation.dismiss() }
                        }
                    }
            }
            .presentationDetents([.large])
        }
    }

    private var needsBinding: Bool {
        displayedVehicles.isEmpty && !accounts.isEmpty && accounts.allSatisfy {
            $0.safeVehicles.isEmpty && unboundAccounts.contains($0.id)
        }
    }

    @ViewBuilder
    private var stateContent: some View {
        if accounts.isEmpty {
            GuestVehicleHome { selectedTab = .profile }
        } else if needsBinding, !isLoading, lastError == nil {
            ContentUnavailableView {
                Label("尚未绑定车辆", systemImage: "car.badge.plus")
            } description: {
                Text("请在起亚官方网页核对账号并完成绑定，返回后请点击“重新检查”。")
            } actions: {
                Button("绑定爱车") { showBindingHelp = true }
                    .buttonStyle(.glassProminent)
                Button("重新检查") { Task { await loadVehiclesForAllAccounts() } }
            }
            .alert("打开起亚绑定网页？", isPresented: $showBindingHelp) {
                Button("继续") {
                    guard let url = accounts.lazy.compactMap({ $0.vehicleBindingURL }).first else {
                        bindingUnavailable = true
                        return
                    }
                    openBindingURL(url) { accepted in
                        if !accepted { bindingUnavailable = true }
                    }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("链接含当前登录凭证，浏览器可能保留访问记录。请勿分享链接。也可在起亚官方 App 中绑定后返回。")
            }
            .alert("无法打开绑定网页", isPresented: $bindingUnavailable) {
                Button("知道了", role: .cancel) {}
            } message: {
                Text("请重新登录后再试，或使用同一账号在起亚官方 App 中绑定爱车，完成后返回这里。")
            }
        } else if displayedVehicles.isEmpty || lastError != nil {
            EmptyVehiclesView(
                isLoading: $isLoading,
                lastError: $lastError,
                onRetry: { await loadVehiclesForAllAccounts() }
            )
        } else {
            pageBackground
        }
    }
}

/// Puts the map back on the selected vehicle after it has been moved.
struct RecenterButton: View {
    static let systemImage = "scope"
    static let label: LocalizedStringKey = "Center on Vehicle"

    let recentering: MapRecentering
    @Binding var isCovered: Bool

    var body: some View {
        let isShown = recentering.isOffCenter && !isCovered
        Button {
            recentering.recenter()
        } label: {
            Image(systemName: Self.systemImage)
                .imageScale(.large)
                .foregroundStyle(.primary)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
                .glassEffect(.regular.interactive(), in: .circle)
        }
        .buttonStyle(.plain)
        .opacity(isShown ? 1 : 0)
        .scaleEffect(isShown ? 1 : 0.7)
        .allowsHitTesting(isShown)
        .animation(.snappy(duration: 0.25), value: isShown)
        .accessibilityLabel(Self.label)
        .accessibilityHidden(!isShown)
    }
}

// MARK: - Window sizing

extension MainView {
    /// Smallest window iPadOS / Mac may resize us to. Tall enough
    /// that the collapsed card plus a strip of map stay usable; the
    /// card's content scrolls in place (see
    /// `VehicleHomeContainer.cardLayout(for:geo:)`) if the window is
    /// still too short for it. No-op on iPhone, where scenes aren't
    /// resizable (`sizeRestrictions` is nil).
    private static let minimumWindowSize = CGSize(width: 375, height: 480)

    private func applyMinimumWindowSize() {
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            scene.sizeRestrictions?.minimumSize = Self.minimumWindowSize
        }
    }
}

// MARK: - Map Centering

extension MainView {
    /// Centralized method to update map region with proper centering
    private func updateMapRegion(
        reason: String = "unknown",
    ) {
        BBLogger.debug(.app, "MapCentering: updateMapRegion called - \(reason)")

        guard let vehicle = currentVehicle else {
            BBLogger.error(.app, "MapCentering: No current vehicle selected")
            return
        }

        guard vehicle.coordinate != nil else {
            BBLogger.error(.app, "MapCentering: Vehicle \(vehicle.displayName) has no coordinate")
            if !vehicle.isChinaKia { applyMissingLocationFallback() }
            return
        }

        let newCenter = calculateMapCenter(for: vehicle)

        // Only update if the change is significant
        guard shouldUpdateMapRegion(to: newCenter) else {
            return
        }

        let newRegion = MKCoordinateRegion(
            center: newCenter,
            span: MapCenteringConfig.defaultSpan,
        )

        BBLogger.debug(.app, "MapCentering: Updating map region for \(vehicle.displayName)")

        withAnimation(
            .easeInOut(duration: MapCenteringConfig.animationDuration),
        ) {
            mapRegion = newRegion
        }
    }

    /// Zoomed-out fallback when the selected vehicle has no usable
    /// location: show the user's own region (the device locale's
    /// country, geocoded once — no location permission required)
    /// instead of the hardcoded North-America default or null island.
    /// The "no location received" banner over the map explains why.
    private func applyMissingLocationFallback() {
        if let cached = localeFallbackRegion {
            if shouldUpdateMapRegion(to: cached.center) {
                withAnimation(.easeInOut(duration: MapCenteringConfig.animationDuration)) {
                    mapRegion = cached
                }
            }
            return
        }
        guard !isGeocodingLocaleRegion,
              let regionCode = Locale.current.region?.identifier,
              let countryName = Locale.current.localizedString(forRegionCode: regionCode) else {
            return
        }
        isGeocodingLocaleRegion = true
        Task { @MainActor in
            defer { isGeocodingLocaleRegion = false }
            // MKLocalSearch instead of CLGeocoder (deprecated in iOS 26);
            // its response's boundingRegion already frames the match, so
            // no radius-to-degrees math is needed.
            let request = MKLocalSearch.Request()
            request.naturalLanguageQuery = countryName
            guard let response = try? await MKLocalSearch(request: request).start() else {
                BBLogger.warning(.app, "MapCentering: locale-region search failed for \(countryName)")
                return
            }
            var region = response.boundingRegion
            // Clamp to country-scale zoom: a stray point match shouldn't
            // zoom to street level, a huge match shouldn't show the globe.
            let degrees = min(40.0, max(3.0, region.span.latitudeDelta))
            region.span = MKCoordinateSpan(latitudeDelta: degrees, longitudeDelta: degrees)
            localeFallbackRegion = region
            // Only apply if the vehicle still has no coordinate — a status
            // refresh may have delivered a real location mid-geocode.
            if currentVehicle != nil, currentVehicle?.coordinate == nil {
                withAnimation(.easeInOut(duration: MapCenteringConfig.animationDuration)) {
                    mapRegion = region
                }
            }
        }
    }

    /// Center map on first available vehicle. ALSO reassigns
    /// `selectedVehicleIndex` only when there isn't already a valid
    /// selection — otherwise this function ran on `.onAppear` and
    /// every return-from-background, snapping the user back to
    /// vehicle 0 (or the first one with a location) regardless of
    /// what they were actually viewing.
    private func centerOnFirstAvailableVehicle(
        reason: String = "initial load",
    ) {
        BBLogger.debug(.app, "MapCentering: centerOnFirstAvailableVehicle called - \(reason)")

        // If the current selection already has a location, just
        // re-center the map on it. Don't touch selectedVehicleIndex.
        if currentVehicle?.coordinate != nil {
            updateMapRegion(reason: "re-centering on current vehicle (\(reason))")
            return
        }

        // Otherwise (no current selection, or it has no location)
        // pick the first vehicle that does have one.
        if let firstVehicleWithLocation = displayedVehicles.first(where: {
            $0.coordinate != nil
        }),
            let index = displayedVehicles.firstIndex(of: firstVehicleWithLocation) {
            BBLogger.info(.app, "[SVI] centerOnFirstAvailableVehicle setting \(selectedVehicleIndex) → \(index) (reason=\(reason))")
            selectedVehicleIndex = index
            updateMapRegion(
                reason: "centering on \(firstVehicleWithLocation.displayName)",
            )
        } else {
            BBLogger.error(.app, "MapCentering: No vehicles with location data found")
        }
    }
}

// MARK: - Vehicle Loading

extension MainView {
    /// Initialize the view from SwiftData (no separate cache needed)
    private func initializeFromSwiftData() {
        BBLogger.debug(.app, "MapCentering: Available vehicles: \(displayedVehicles.count)")
        for (index, vehicle) in displayedVehicles.enumerated() {
            let hasCoord = vehicle.coordinate != nil
            BBLogger.debug(.app, "MapCentering: Vehicle \(index): \(vehicle.displayName) - has coordinate: \(hasCoord)")
        }
        if let firstVehicleWithLocation = displayedVehicles.first(where: {
            $0.coordinate != nil
        }),
            let index = displayedVehicles.firstIndex(of: firstVehicleWithLocation) {
            BBLogger.info(.app, "[SVI] initializeFromSwiftData setting \(selectedVehicleIndex) → \(index)")
            selectedVehicleIndex = index
            let center = calculateMapCenter(
                for: firstVehicleWithLocation,
            )
            mapRegion = MKCoordinateRegion(
                center: center,
                span: MapCenteringConfig.defaultSpan,
            )
        }
    }

    @MainActor
    private func loadVehiclesForAllAccounts() async {
        guard !isLoading else { return }
        unboundAccounts.removeAll()
        let wasEmpty = await MainActor.run {
            isLoading = true
            lastError = nil
            return displayedVehicles.isEmpty
        }

        var hasSuccessfulAccount = false
        var latestError: APIError?

        for account in accounts {
            do {
                try await account.initialize(modelContext: modelContext)
                try await account.loadVehicles(modelContext: modelContext)
                if account.brandEnum == .kia, account.regionEnum == .china, account.safeVehicles.isEmpty {
                    unboundAccounts.insert(account.id)
                }
                hasSuccessfulAccount = true
            } catch {
                let user = account.username
                if let apiError = error as? APIError {
                    BBLogger.warning(.app, "MainView: Failed to load vehicles for '\(user)': \(apiError.message)")
                    latestError = apiError
                } else {
                    BBLogger.error(.app, "MainView: Failed to load vehicles for '\(user)': \(error.localizedDescription)")
                    latestError = APIError(
                        message: error.localizedDescription,
                    )
                }
            }
        }

        await MainActor.run {
            isLoading = false
            if (hasSuccessfulAccount && latestError == nil) || !displayedVehicles.isEmpty {
                lastError = nil
            } else {
                lastError = latestError
            }
        }

        await MainActor.run {
            if wasEmpty {
                centerOnFirstAvailableVehicle(
                    reason: "vehicles loaded (previously empty)",
                )
            }
        }
    }


}

#Preview {
    MainView()
}


/// Fixed render canvas for the map on resizable-window platforms.
/// `nil` on iPhone, where the map should simply fill the window.
@MainActor
enum MapCanvas {
    static let size: CGSize? = {
        guard UIDevice.current.userInterfaceIdiom != .phone else { return nil }
        let screen = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first?
            .screen
        let bounds = screen?.bounds.size ?? CGSize(width: 1400, height: 1400)
        // Square on the larger dimension so rotation never needs a
        // bigger canvas either.
        let side = max(bounds.width, bounds.height)
        return CGSize(width: side, height: side)
    }()
}
