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
    @State private var sending = false
    @State private var signal: String?
    @State private var feedback: String?
    @State private var loading = false
    @State private var failed = false
    @State private var showingAdvanced = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var mapRegion: MKCoordinateRegion
    @State private var recentering = MapRecentering()

    init(vehicle: BBVehicle) {
        self.vehicle = vehicle
        let center = vehicle.coordinate
            ?? CLLocationCoordinate2D(latitude: 31.2304, longitude: 121.4737)
        _mapRegion = State(initialValue: MKCoordinateRegion(
            center: center,
            span: MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.01)
        ))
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
                mapRegion: $mapRegion,
                recentering: recentering
            )
            .ignoresSafeArea(edges: .bottom)

            if let coordinate = vehicle.coordinate {
                Button {
                    let item = MKMapItem(location: CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude), address: nil)
                    item.name = vehicle.displayName
                    item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeWalking])
                } label: {
                    Image(systemName: "location.fill").font(.title2).frame(width: 48, height: 48)
                }.buttonStyle(.glassProminent).buttonBorderShape(.circle).tint(.blue)
                    .accessibilityLabel("步行导航到车辆").padding(.trailing, DSSpacing.lg).padding(.bottom, 100)
            }
            if recentering.isOffCenter {
                RecenterButton(recentering: recentering, isCovered: .constant(false))
                    .padding(.trailing, DSSpacing.lg)
                    .padding(.bottom, DSSpacing.xl)
            }
        }
        .overlay(alignment: .topLeading) {
            GeometryReader { proxy in
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        if vehicle.isChinaKia {
                            Button {
                                withAnimation(reduceMotion ? nil : .snappy(duration: 0.24)) {
                                    showingAdvanced.toggle()
                                }
                            } label: {
                                Label(showingAdvanced ? "收起" : "高级",
                                      systemImage: showingAdvanced ? "xmark" : "slider.horizontal.3")
                                    .font(.subheadline.weight(.medium))
                                    .frame(minHeight: 32)
                            }
                            .buttonStyle(.glass)
                            .fixedSize(horizontal: true, vertical: false)
                            .accessibilityLabel(showingAdvanced ? "收起高级定位信息" : "显示高级定位信息")
                        }
                        Text(loading ? "正在请求车辆位置…" : vehicle.locationFetchedAt.map { "位置获取于 " + ChinaDisplayTime.record($0) }
                             ?? vehicle.syncDate.map { "状态更新于 " + ChinaDisplayTime.record($0) } ?? "暂无更新时间")
                            .font(.caption).lineLimit(2).padding(.horizontal, 12).padding(.vertical, 8)
                            .glassEffect(.regular, in: Capsule())
                            .allowsHitTesting(false)
                    }
                    if showingAdvanced && vehicle.isChinaKia {
                        ViewThatFits(in: .vertical) {
                            advancedPanel.fixedSize(horizontal: false, vertical: true)
                            ScrollView { advancedPanel }.scrollBounceBehavior(.basedOnSize)
                        }
                        .frame(maxWidth: min(300, max(0, proxy.size.width - 92)), alignment: .leading)
                        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .topLeading)))
                        .accessibilityAction(.escape) { showingAdvanced = false }
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 8)
                .frame(maxHeight: proxy.size.height, alignment: .top)
            }
        }
        .onChange(of: vehicle.regId) { showingAdvanced = false }
        #if DEBUG
        .onAppear {
            if ProcessInfo.processInfo.arguments.contains("-InspectAdvancedLocation") { showingAdvanced = true }
        }
        #endif
        .navigationTitle("车辆位置")
        .toolbar {
            if vehicle.isChinaKia {
                Menu("找车与导航", systemImage: "ellipsis.circle") {
                    Button("闪灯") { signal = "闪灯" }
                    Button("鸣笛并闪灯") { signal = "鸣笛并闪灯" }
                    NavigationLink("收藏地址") { FavoritePlacesView(vehicle: vehicle) }
                    NavigationLink("目的地步行导航") { ChinaServiceView(vehicle: vehicle, service: .destination) }
                }
                .disabled(loading || sending)
            }
            Button("刷新位置", systemImage: "arrow.clockwise") {
                loading = true
                Task {
                    defer { loading = false }
                    do {
                        if vehicle.isChinaKia {
                            guard let account = vehicle.account else { failed = true; return }
                            let point = try await account.fetchChinaMapLocation(for: vehicle, context: context)
                            guard vehicle.isLive, point.hasCoordinates else { failed = true; return }
                            vehicle.location = point
                            vehicle.locationFetchedAt = .now
                            try context.save()
                            VehiclePlaceCache.shared.resolve(vehicle)
                        } else {
                            _ = try await VehicleRefreshCoordinator.shared.refresh(
                                vehicle, context: context, reason: .manualRefresh, cached: false
                            )
                        }
                    } catch is CancellationError {
                        return
                    } catch { failed = true }
                }
            }.disabled(loading)
        }
        .confirmationDialog("确认向本车发送指令？", isPresented: Binding(
            get: { signal != nil }, set: { if !$0 { signal = nil } }), titleVisibility: .visible,
            presenting: signal) { action in
            Button(action) {
                sending = true
                Task {
                    defer { sending = false }
                    guard let account = vehicle.account else { feedback = "账号未就绪"; return }
                    do {
                        let result: VehicleCommandOutcome
                        if action == "闪灯" {
                            result = try await account.flashLights(vehicle, modelContext: context)
                        } else {
                            result = try await account.hornAndFlash(vehicle, modelContext: context)
                        }
                        feedback = result == .confirmed ? "车辆已确认执行" : "指令已受理，等待车辆确认"
                    } catch { feedback = error.localizedDescription }
                }
            }
        }
        .alert("找车", isPresented: Binding(get: { feedback != nil }, set: { if !$0 { feedback = nil } })) {
            Button("知道了") {}
        } message: { Text(feedback ?? "") }
        .alert("刷新失败，地图可能显示上次位置", isPresented: $failed) { Button("知道了") {} }
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct FavoritePlacesView: View {
    let vehicle: BBVehicle
    @State private var address = ""
    @State private var places: [String] = []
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
                let value = address.trimmingCharacters(in: .whitespacesAndNewlines)
                Button("收藏地址") {
                    places.append(value)
                    UserDefaults.standard.set(places, forKey: key)
                    address = ""
                }
                .disabled(places.count >= 5 || value.isEmpty || places.contains(value))
            }
            ForEach(places, id: \.self) { place in
                DSCardSection(title: place) {
                    if vehicle.isChinaKia, vehicle.account?.cachedChinaProfile(for: vehicle)?.ccs2Supported != true {
                        NavigationLink("发送到车机") { ChinaDestinationView(vehicle: vehicle, name: place) }
                    }
                    HStack {
                        if let link = mapLink(place, baidu: true) { Link("百度地图", destination: link) }
                        Spacer()
                        if let link = mapLink(place, baidu: false) { Link("高德地图", destination: link) }
                        Spacer()
                        Button("移除", role: .destructive) {
                            places.removeAll { $0 == place }
                            UserDefaults.standard.set(places, forKey: key)
                        }
                    }
                }
            }
        }
        .navigationTitle("收藏地址")
        .onAppear { places = UserDefaults.standard.stringArray(forKey: key) ?? [] }
    }
}
