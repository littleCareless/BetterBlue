//
//  VehicleMapSheet.swift
//  车辆位置：整页地图。
//
//  The vehicle page is not built on a map any more, so the map lives
//  here: the selected vehicle's marker, centered, with the same
//  pan/zoom and recenter behavior the map layer had.
//

import BetterBlueKit
import MapKit
import SwiftUI

struct VehicleMapSheet: View {
    let vehicle: BBVehicle
    @Environment(\.modelContext) private var context

    var body: some View {
        Group {
            if !vehicle.isLive || vehicle.isHidden {
                ContentUnavailableView("车辆已不可用", systemImage: "car.side",
                                       description: Text("请返回控车页重新选车。"))
            } else if BetterBlueApp.offlineReview {
                ContentUnavailableView {
                    Label(vehicle.displayName, systemImage: "location.slash")
                } description: {
                    Text("隔离模拟不加载地图，也不会请求车辆位置或发送找车指令。")
                }
            } else if let selection = BBVehicle.BindingIdentity(vehicle, in: context) {
                if vehicle.account?.isSimulatedAccount == true {
                    simulatedLocation.id(selection)
                } else {
                    VehiclePositionMap(vehicle: vehicle, selection: selection)
                        .id(selection)
                }
            } else {
                ContentUnavailableView("车辆与账号不匹配", systemImage: "person.crop.circle.badge.exclamationmark",
                                       description: Text("请返回控车页重新选车。"))
            }
        }
        .navigationTitle("车辆位置")
        .navigationBarTitleDisplayMode(.inline)
    }

    // SimpleMapView's marker also opens navigation to the vehicle.
    private var simulatedLocation: some View {
        Group {
            if let point = vehicle.mapCoordinate {
                Map(initialPosition: .region(.init(
                    center: point, span: .init(latitudeDelta: 0.01, longitudeDelta: 0.01)
                )), interactionModes: [.pan, .zoom]) {
                    Marker(vehicle.displayName, systemImage: "car.fill", coordinate: point)
                }
                .id([point.latitude, point.longitude])
                .mapControls {}
                .privacySensitive()
                .overlay(alignment: .top) {
                    Label("模拟车辆 · 本地示例位置", systemImage: "mappin.circle")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .dsGlass(.regular, in: .rounded(DSRadius.inset))
                        .padding()
                        .allowsHitTesting(false)
                }
            } else {
                ContentUnavailableView("暂无有效的模拟位置", systemImage: "location.slash",
                                       description: Text(vehicle.account?.brandEnum == .fake
                                           ? "点「编辑模拟位置」，在「模拟位置」中填写示例经纬度。"
                                           : "模拟车辆没有位置记录。"))
            }
        }
        .toolbar {
            if vehicle.account?.brandEnum == .fake {
                NavigationLink("编辑模拟位置") {
                    FakeVehicleDetailView(vehicle: vehicle)
                }
            }
        }
    }
}

private struct VehiclePositionMap: View {
    let vehicle: BBVehicle
    let selection: BBVehicle.BindingIdentity
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var phase
    @State private var sending = false
    @State private var signal: String?
    @State private var feedback: String?
    @State private var loading = false
    @State private var failed = false
    @State private var showingAdvanced = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var recentering = MapRecentering()

    private var canAct: Bool {
        !BetterBlueApp.offlineReview && phase == .active && !loading && !sending &&
            selection.matches(vehicle, in: context)
    }

    // The home position must follow fresh fixes even while the user has
    // panned away. SimpleMapView decides whether to move the camera.
    private var mapRegion: MKCoordinateRegion {
        if let point = vehicle.mapCoordinate {
            return MKCoordinateRegion(center: point, span: .init(latitudeDelta: 0.01, longitudeDelta: 0.01))
        }
        return MKCoordinateRegion(center: .init(latitude: 35, longitude: 105),
                                  span: .init(latitudeDelta: 45, longitudeDelta: 65))
    }

    private var locationStatus: String {
        if loading { return "正在请求车辆位置…" }
        if sending { return "正在发送找车指令…" }
        guard vehicle.mapCoordinate != nil else { return "暂无有效位置，点右上角刷新。" }
        if let date = vehicle.locationFetchedAt { return "位置获取于 " + ChinaDisplayTime.record(date) }
        if let date = vehicle.syncDate { return "定位时间未知 · 状态更新于 " + ChinaDisplayTime.record(date) }
        return "暂无定位时间"
    }

    private var statusPanel: some View {
        HStack(spacing: DSSpacing.sm) {
            if vehicle.isChinaKia {
                Button {
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.24)) {
                        showingAdvanced.toggle()
                    }
                } label: {
                    Image(systemName: showingAdvanced ? "xmark" : "slider.horizontal.3")
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .accessibilityLabel(showingAdvanced ? "收起高级定位信息" : "显示高级定位信息")
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(vehicle.displayName).font(.subheadline.weight(.semibold))
                Text(locationStatus).font(.caption)
            }
            .accessibilityElement(children: .combine)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .dsGlass(.regular, in: .rounded(DSRadius.inset))
            .allowsHitTesting(false)
        }
    }

    private var advancedPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("定位信息").font(.headline)
            KiaPageReadings(vehicle, .location)
        }
        .padding(14)
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            SimpleMapView(
                currentVehicle: vehicle,
                mapRegion: .constant(mapRegion),
                recentering: recentering
            )
            .ignoresSafeArea(edges: .bottom)
            .privacySensitive()

            VStack(spacing: DSSpacing.md) {
                if recentering.isOffCenter {
                    RecenterButton(recentering: recentering, isCovered: .constant(false))
                        .accessibilityLabel(vehicle.mapCoordinate == nil ? "返回地图全景" : "回到车辆位置")
                }
                if let coordinate = vehicle.mapCoordinate {
                    Button {
                        guard selection.matches(vehicle, in: context) else { return }
                        let item = MKMapItem(location: CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude), address: nil)
                        item.name = vehicle.displayName
                        item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeWalking])
                    } label: {
                        Image(systemName: "figure.walk").font(.title2).frame(minWidth: 44, minHeight: 44)
                    }
                    .buttonStyle(.glassProminent).buttonBorderShape(.circle).tint(DSColor.accent)
                    .accessibilityLabel("步行导航到车辆")
                    .accessibilityHint("在地图中打开上次获取的车辆位置")
                }
            }
            .dsGlassGroup()
            .padding(.trailing, DSSpacing.lg)
            .padding(.bottom, DSSpacing.xl)
        }
        .overlay(alignment: .topLeading) {
            GeometryReader { proxy in
                VStack(alignment: .leading, spacing: 8) {
                    ViewThatFits(in: .vertical) {
                        statusPanel.fixedSize(horizontal: false, vertical: true)
                        ScrollView { statusPanel }
                    }
                    .frame(maxHeight: proxy.size.height * (showingAdvanced ? 0.35 : 0.5), alignment: .top)
                    if showingAdvanced && vehicle.isChinaKia {
                        ViewThatFits(in: .vertical) {
                            advancedPanel.fixedSize(horizontal: false, vertical: true)
                            ScrollView { advancedPanel }.scrollBounceBehavior(.basedOnSize)
                        }
                        .frame(maxWidth: min(300, max(0, proxy.size.width - 92)), alignment: .leading)
                        .dsGlass(.regular, in: .rounded(DSRadius.xl2))
                        .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .topLeading)))
                        .accessibilityAction(.escape) { showingAdvanced = false }
                    }
                }
                .dsGlassGroup(spacing: DSSpacing.xs)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .frame(maxHeight: proxy.size.height, alignment: .top)
            }
        }
        #if DEBUG
        .onAppear {
            if ProcessInfo.processInfo.arguments.contains("-InspectAdvancedLocation") { showingAdvanced = true }
        }
        #endif
        .toolbar {
            if vehicle.account?.canUseChinaServices == true {
                Menu("找车与导航", systemImage: "ellipsis.circle") {
                    Section("远程找车") {
                        Button("闪灯", systemImage: "lightbulb") { signal = "闪灯" }
                        Button("鸣笛并闪灯", systemImage: "speaker.wave.2") { signal = "鸣笛并闪灯" }
                    }
                    NavigationLink("收藏地址") { FavoritePlacesView(vehicle: vehicle) }
                    NavigationLink("目的地步行导航") { ChinaServiceView(vehicle: vehicle, service: .destination) }
                }
                .disabled(!canAct)
            }
            Button("刷新位置", systemImage: "arrow.clockwise") {
                guard canAct else { return }
                loading = true
                let started = Date()
                Task {
                    defer { loading = false }
                    do {
                        guard phase == .active, selection.matches(vehicle, in: context) else { return }
                        if vehicle.isChinaKia {
                            guard let account = vehicle.account else { failed = true; return }
                            let point = try await account.fetchChinaMapLocation(for: vehicle, context: context)
                            guard selection.matches(vehicle, in: context), !Task.isCancelled,
                                  (vehicle.locationFetchedAt ?? .distantPast) <= started else { return }
                            guard point.hasCoordinates,
                                  CLLocationCoordinate2DIsValid(.init(latitude: point.latitude, longitude: point.longitude))
                            else { failed = true; return }
                            let previous = vehicle.location
                            let previousDate = vehicle.locationFetchedAt
                            vehicle.location = point
                            vehicle.locationFetchedAt = .now
                            do { try context.save() } catch {
                                vehicle.location = previous
                                vehicle.locationFetchedAt = previousDate
                                throw error
                            }
                            VehiclePlaceCache.shared.resolve(vehicle)
                        } else {
                            _ = try await VehicleRefreshCoordinator.shared.refresh(
                                vehicle, context: context, reason: .manualRefresh, cached: false
                            )
                        }
                    } catch is CancellationError {
                        return
                    } catch {
                        guard selection.matches(vehicle, in: context), !Task.isCancelled,
                              (error as? URLError)?.code != .cancelled else { return }
                        failed = true
                    }
                }
            }.disabled(!canAct)
        }
        .confirmationDialog("确认对 \(vehicle.displayName) 执行「\(signal ?? "")」？", isPresented: Binding(
            get: { signal != nil }, set: { if !$0 { signal = nil } }), titleVisibility: .visible,
            presenting: signal) { action in
            Button("取消", role: .cancel) {}
            Button(action) {
                guard canAct else { return }
                sending = true
                Task {
                    defer { sending = false }
                    guard phase == .active, selection.matches(vehicle, in: context),
                          let account = vehicle.account, account.canUseChinaServices else { return }
                    do {
                        let result: VehicleCommandOutcome
                        if action == "闪灯" {
                            result = try await account.flashLights(vehicle, modelContext: context)
                        } else {
                            result = try await account.hornAndFlash(vehicle, modelContext: context)
                        }
                        guard selection.matches(vehicle, in: context) else { return }
                        feedback = result == .confirmed ? "车辆已确认执行" : "指令已受理，等待车辆确认"
                    } catch is CancellationError {
                        return
                    } catch {
                        guard selection.matches(vehicle, in: context), !Task.isCancelled,
                              (error as? URLError)?.code != .cancelled else { return }
                        feedback = error.localizedDescription
                    }
                }
            }
        }
        .alert("找车", isPresented: Binding(get: { feedback != nil }, set: { if !$0 { feedback = nil } })) {
            Button("知道了") {}
        } message: { Text(feedback ?? "") }
        .alert("刷新失败，地图可能显示上次位置", isPresented: $failed) { Button("知道了") {} }
    }
}

struct FavoritePlacesView: View {
    let vehicle: BBVehicle
    @State private var address = ""
    @State private var places: [String] = []
    @State private var pendingRemoval: String?
    @Environment(\.dynamicTypeSize) private var typeSize
    private var key: String { "china.favoritePlaces.\(vehicle.id)" }

    private func mapLink(_ place: String, baidu: Bool) -> URL? {
        var url = URLComponents()
        url.scheme = "https"
        url.host = baidu ? "api.map.baidu.com" : "uri.amap.com"
        url.path = baidu ? "/place/search" : "/search"
        url.queryItems = [URLQueryItem(name: baidu ? "query" : "keyword", value: place)]
        if baidu {
            url.queryItems?.append(URLQueryItem(name: "region", value: "全国"))
            url.queryItems?.append(URLQueryItem(name: "output", value: "html"))
            url.queryItems?.append(URLQueryItem(name: "src", value: "BetterBlue"))
        }
        return url.url
    }

    var body: some View {
        DSPage {
            DSCardSection(title: "本机收藏（\(places.count)/5）") {
                TextField("城市、街道或地点", text: $address)
                    .textFieldStyle(.roundedBorder).frame(minHeight: 44)
                let value = address.trimmingCharacters(in: .whitespacesAndNewlines)
                Button("收藏地址") {
                    places.append(value)
                    UserDefaults.standard.set(places, forKey: key)
                    address = ""
                }
                .buttonStyle(.glass).frame(minHeight: 44)
                .disabled(places.count >= 5 || value.isEmpty || places.contains(value))
                if places.count >= 5 || places.contains(value) {
                    Text(places.contains(value) ? "已收藏该地址" : "已收藏 5 个地址，移除后可继续添加。")
                        .font(.footnote).foregroundStyle(DSColor.textSecondary)
                }
            }
            ForEach(places, id: \.self) { place in
                DSCardSection(title: place) {
                    if vehicle.isChinaKia, vehicle.account?.cachedChinaProfile(for: vehicle)?.ccs2Supported != true {
                        NavigationLink("发送到车机") { ChinaDestinationView(vehicle: vehicle, name: place) }
                            .frame(minHeight: 44)
                    }
                    let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 16))
                    layout {
                        if let link = mapLink(place, baidu: true) { Link("百度地图", destination: link).frame(minHeight: 44) }
                        if let link = mapLink(place, baidu: false) { Link("高德地图", destination: link).frame(minHeight: 44) }
                        Button("移除", role: .destructive) { pendingRemoval = place }
                            .frame(minHeight: 44).accessibilityLabel(Text("移除收藏 " + place))
                    }
                }
                .privacySensitive()
            }
        }
        .alert("移除本机收藏？", isPresented: Binding(
            get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }
        ), presenting: pendingRemoval) { place in
            Button("取消", role: .cancel) {}
            Button("移除", role: .destructive) {
                places.removeAll { $0 == place }
                UserDefaults.standard.set(places, forKey: key)
            }
        } message: { Text($0) }
        .navigationTitle("收藏地址")
        .onAppear { places = UserDefaults.standard.stringArray(forKey: key) ?? [] }
    }
}
