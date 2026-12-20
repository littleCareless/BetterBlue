import BetterBlueKit
import MapKit
import SwiftUI
import VisionKit
import AVFoundation

@Observable @MainActor
final class NearbyFuelStations: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var waitingForPermission = false
    var items: [MKMapItem] = []
    var origin: CLLocation?
    var message = "使用手机位置，按直线距离排序"
    var busy = false
    var count: Int? { origin == nil ? nil : items.count }

    func locate() {
        guard !busy else { return }
        busy = true
        origin = nil
        items = []
        message = "正在获取手机位置…"
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        if manager.authorizationStatus == .notDetermined { waitingForPermission = true; manager.requestWhenInUseAuthorization() }
        else { requestFix() }
    }

    private func requestFix() {
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse: manager.requestLocation()
        case .notDetermined: break
        default: fail("请在系统设置中允许使用位置")
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            guard waitingForPermission, self.manager.authorizationStatus != .notDetermined else { return }
            waitingForPermission = false
            requestFix()
        }
    }

    private func fail(_ text: String) { busy = false; message = text }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in fail("定位失败，请重试") }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        Task { @MainActor in
            guard busy, let phone = locations.last, phone.horizontalAccuracy >= 0,
                  abs(phone.timestamp.timeIntervalSinceNow) < 120 else { fail("没有近期定位，请重试"); return }
            message = "正在查找附近油站…"
            let request = MKLocalPointsOfInterestRequest(center: phone.coordinate, radius: 5000)
            request.pointOfInterestFilter = .init(including: [.gasStation])
            do {
                let response = try await MKLocalSearch(request: request).start()
                items = response.mapItems.filter { phone.distance(from: $0.location) <= 5000 }
                    .sorted { phone.distance(from: $0.location) < phone.distance(from: $1.location) }
                origin = phone
                message = items.isEmpty ? "附近未找到油站" : "地图返回 \(items.count) 站 · 按直线距离排序"
                busy = false
            } catch { fail("地图未返回结果，请稍后重试") }
        }
    }
}

private struct FillUp: Codable, Identifiable {
    var id = UUID()
    var date: Date
    var km: Double
    var liters: Double
    var cost: Double?
}

struct FuelDashboard: View {
    let vehicle: BBVehicle
    let percent: Double?
    let range: Distance?
    let stations: NearbyFuelStations
    @Environment(\.dismiss) private var dismiss
    @State private var records: [FillUp] = []
    @State private var editing = false
    @State private var selected: MKMapItem?
    @State private var camera: MapCameraPosition = .automatic
    @State private var km: Double?
    @State private var liters: Double?
    @State private var cost: Double?
    @State private var date = Date()
    @State private var capacity: Double?
    private var key: String { "fillUps.v1." + vehicle.vin }
    private var consumption: Double? {
        guard records.count >= 2 else { return nil }
        let distance = records[0].km - records[1].km
        return distance > 0 ? records[0].liters * 100 / distance : nil
    }

    var body: some View {
        NavigationStack {
            DSList {
                Section {
                    VStack(alignment: .leading, spacing: 14) {
                        Label(vehicle.displayName, systemImage: "fuelpump.fill").font(.headline)
                        HStack(alignment: .firstTextBaseline) {
                            Text(percent.map { "\(Int($0.rounded()))%" } ?? "—").font(.system(size: 44, weight: .bold, design: .rounded))
                            Spacer()
                            Text(range.map { $0.units.format($0.length, to: .kilometers) } ?? "续航未知").font(.title2.bold())
                        }
                        if let percent { ProgressView(value: min(100, max(0, percent)), total: 100).tint(.white) }
                        Text((percent ?? 100) <= 15 ? "油量偏低，建议就近加油" : "续航为车辆估值，请为路况和空调预留余量").font(.footnote)
                    }.foregroundStyle(.white).padding(20).listRowInsets(EdgeInsets())
                        .listRowBackground(LinearGradient(colors: [Color(red: 0.03, green: 0.18, blue: 0.34), .teal], startPoint: .topLeading, endPoint: .bottomTrailing))
                }
                Section {
                    if let last = records.first {
                        Text(ChinaDisplayTime.day(last.date)).foregroundStyle(.secondary)
                        DSInfoRow("加满", value: "\(last.liters.formatted()) L · \(last.km.formatted()) km")
                        if let cost = last.cost { DSInfoRow("金额", value: cost.formatted(.currency(code: "CNY"))) }
                        if let consumption {
                            DSInfoRow("本段平均油耗", value: consumption.formatted(.number.precision(.fractionLength(1))) + " L/100 km")
                        }
                    }
                    Button("记录加满", systemImage: "plus.circle.fill") {
                        let current = vehicle.odometer.units.convert(vehicle.odometer.length, to: .kilometers)
                        km = current > 0 ? current : nil
                        liters = nil; cost = nil; date = .now; editing = true
                    }
                    if !records.isEmpty {
                        DisclosureGroup("加油记录") {
                            ForEach(records) { record in
                                DSInfoRow(ChinaDisplayTime.day(record.date), value: "\(record.km.formatted()) km · \(record.liters.formatted()) L")
                            }.onDelete { records.remove(atOffsets: $0) }
                        }
                    }
                } header: { Text("上次加油 · 手动记录") } footer: { Text("连续两次加满后，按本次升数和里程差估算。中途漏记或部分加油会影响结果。") }
                Section {
                    HStack {
                        Text("油箱容量（L）")
                        TextField("按车型填写", value: $capacity, format: .number).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                    }
                    if let capacity, capacity > 0, let percent, (0...100).contains(percent) {
                        let volume = capacity * (100 - percent) / 100
                        DSInfoRow("预计补满", value: volume.formatted(.number.precision(.fractionLength(1))) + " L")
                        if let last = records.first, let cost = last.cost, last.liters > 0 {
                            DSInfoRow("按上次单价估算", value: (volume * cost / last.liters).formatted(.currency(code: "CNY")))
                        }
                    }
                } header: { Text("补油计划 · \(vehicle.model)") } footer: { Text("请按本车手册填写，估算仅供预算参考，以实际跳枪为准。") }
                stationSection
            }
            .scrollDismissesKeyboard(.immediately)
            .navigationTitle("燃油与续航")
            .toolbar { Button("完成") { dismiss() } }
            .onAppear {
                capacity = UserDefaults.standard.object(forKey: key + ".capacity") as? Double
                records = (try? JSONDecoder().decode([FillUp].self, from: UserDefaults.standard.data(forKey: key) ?? Data())) ?? []
            }
            .onChange(of: capacity) { UserDefaults.standard.set(capacity, forKey: key + ".capacity") }
            .onChange(of: records.map(\.id)) { UserDefaults.standard.set(try? JSONEncoder().encode(records), forKey: key) }
            .sheet(isPresented: $editing) { editor }
        }
    }

    private var editor: some View {
        NavigationStack {
            DSForm {
                DatePicker("加油时间", selection: $date, in: ...Date.now)
                    .environment(\.locale, ChinaDisplayTime.locale)
                    .environment(\.timeZone, ChinaDisplayTime.zone)
                Section {
                    TextField("总里程（km）", value: $km, format: .number)
                    TextField("加油量（L）", value: $liters, format: .number)
                    TextField("金额（元，选填）", value: $cost, format: .number)
                } footer: { Text("请核对仪表里程，时间与里程均须晚于上次记录。") }.keyboardType(.decimalPad)
            }.navigationTitle("记录加满").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { editing = false } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存") {
                            guard let km, let liters else { return }
                            records.insert(FillUp(date: date, km: km, liters: liters, cost: cost), at: 0)
                            editing = false
                        }.disabled((km ?? -1) <= (records.first?.km ?? -1) || (liters ?? 0) <= 0 || (cost ?? 0) < 0 || date <= (records.first?.date ?? .distantPast))
                    }
                }
        }
    }

    private var stationSection: some View {
        Section {
            Button { selected = nil; camera = .automatic; stations.locate() } label: {
                HStack { Label("查找手机附近 5 公里油站", systemImage: "location.fill"); Spacer(); if stations.busy { ProgressView() } }
            }.disabled(stations.busy)
            Text(stations.message).font(.caption).foregroundStyle(.secondary)
            if let phone = stations.origin, !stations.items.isEmpty {
                Map(position: $camera, selection: $selected) {
                    Annotation("手机", coordinate: phone.coordinate) { Image(systemName: "location.circle.fill").foregroundStyle(.blue).font(.title) }
                    ForEach(stations.items, id: \.self) { item in Marker(item: item).tag(item) }
                }.frame(height: 220).clipShape(.rect(cornerRadius: 16))
                if let selected {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(selected.name ?? "加油站").font(.headline)
                        Text(selected.address?.fullAddress ?? "地址未提供").font(.caption).foregroundStyle(.secondary)
                        stationActions(selected)
                    }
                }
                ForEach(stations.items, id: \.self) { item in
                    Button {
                        selected = item
                        camera = .region(.init(center: item.location.coordinate, latitudinalMeters: 1200, longitudinalMeters: 1200))
                    } label: {
                        DSInfoRow(item.name ?? "加油站", value: "\(Int(phone.distance(from: item.location))) m")
                    }
                    if selected == item { stationActions(item) }
                }
            }
        } header: { Text("附近加油站") }
    }

    private func stationActions(_ item: MKMapItem) -> some View {
        HStack {
            Button("导航", systemImage: "arrow.triangle.turn.up.right.diamond.fill") {
                item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDriving])
            }
            if let url = URL(string: "https://maps.apple.com/?ll=\(item.location.coordinate.latitude),\(item.location.coordinate.longitude)&q=\(item.name ?? "加油站")") {
                ShareLink(item: url) { Label("分享", systemImage: "square.and.arrow.up") }
            }
            if let phone = item.phoneNumber, let url = URL(string: "tel:" + phone.filter { $0.isNumber || $0 == "+" }) { Link("电话", destination: url) }
        }.buttonStyle(.borderless).font(.subheadline)
    }
}

struct FuelScanner: View {
    @Environment(\.dismiss) private var dismiss
    @State private var ready = false
    @State private var failure = false
    @State private var result: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                if let result {
                    if let url = URL(string: result), url.scheme == "https", let host = url.host(), url.user == nil, url.password == nil {
                        Text(host).font(.title2.bold())
                        Text("请核对是否为油站官方域名，勿向陌生网站付款。")
                        Link("打开加油网页", destination: url).buttonStyle(.glassProminent)
                    } else { Text("未识别到可打开的 HTTPS 网页") }
                    Button("重新扫描") { self.result = nil }
                } else if failure { ContentUnavailableView("无法扫描", systemImage: "camera", description: Text("请检查相机权限及设备支持情况")) }
                else if ready { QRView(result: $result, failure: $failure); Text("轻点识别出的二维码") }
                else { ProgressView() }
            }.padding().navigationTitle("扫码加油").toolbar { Button("关闭") { dismiss() } }
                .task {
                    guard DataScannerViewController.isSupported, await AVCaptureDevice.requestAccess(for: .video), DataScannerViewController.isAvailable else { failure = true; return }
                    ready = true
                }
        }
    }
}

private struct QRView: UIViewControllerRepresentable {
    @Binding var result: String?
    @Binding var failure: Bool
    class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let parent: QRView
        init(_ parent: QRView) { self.parent = parent }
        func dataScanner(_ dataScanner: DataScannerViewController, didTapOn item: RecognizedItem) {
            if case .barcode(let barcode) = item { parent.result = barcode.payloadStringValue }
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        Task { @MainActor in do { try scanner.startScanning() } catch { failure = true } }
        return scanner
    }
    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {}
    static func dismantleUIViewController(_ controller: DataScannerViewController, coordinator: Coordinator) { controller.stopScanning() }
}
