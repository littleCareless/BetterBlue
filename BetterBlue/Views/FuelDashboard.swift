import BetterBlueKit
import MapKit
import SwiftUI
import VisionKit
import AVFoundation

@Observable @MainActor
final class NearbyFuelStations: NSObject, CLLocationManagerDelegate {
    @ObservationIgnored private lazy var manager = CLLocationManager()
    private var waitingForPermission = false
    var items: [MKMapItem] = []
    var origin: CLLocation?
    var message = "使用手机位置，按直线距离排序"
    var busy = false
    var count: Int? { origin == nil ? nil : items.count }

    func locate() {
        guard !BetterBlueApp.offlineReview, !busy else { return }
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
            guard !BetterBlueApp.offlineReview, busy, let phone = locations.last, phone.horizontalAccuracy >= 0, CLLocationCoordinate2DIsValid(phone.coordinate),
                  abs(phone.timestamp.timeIntervalSinceNow) < 120 else { fail("没有近期定位，请重试"); return }
            message = "正在查找附近油站…"
            let request = MKLocalPointsOfInterestRequest(center: phone.coordinate, radius: 5000)
            request.pointOfInterestFilter = .init(including: [.gasStation])
            do {
                let response = try await MKLocalSearch(request: request).start()
                items = response.mapItems.filter { CLLocationCoordinate2DIsValid($0.location.coordinate) && (0...5000).contains(phone.distance(from: $0.location)) }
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

/// Vehicle readings only. Manual fill-up estimates stay separate.
struct FuelReadings: View {
    let percent: Double?
    let range: Distance?
    let updated: Date?

    private var level: Double? {
        guard let percent, (0...100).contains(percent) else { return nil }
        return percent
    }

    private var distance: String {
        guard let range else { return "—" }
        let km = range.units.convert(range.length, to: .kilometers)
        guard km.isFinite, km >= 0 else { return "—" }
        return range.units.format(range.length, to: .kilometers)
    }

    var body: some View {
        let low = level.map { $0 <= 15 } ?? false
        VStack(alignment: .leading, spacing: DSSpacing.sm) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .lastTextBaseline, spacing: DSSpacing.lg) {
                    readings.fixedSize(horizontal: true, vertical: false)
                }
                VStack(alignment: .leading, spacing: DSSpacing.sm) { readings }
            }
            if let level {
                ProgressView(value: level, total: 100)
                    .tint(low ? DSColor.warning : DSColor.accent)
                    .accessibilityHidden(true)
            }
            if low {
                Label("油量偏低，建议就近加油", systemImage: "exclamationmark.triangle")
                    .font(.subheadline).foregroundStyle(DSColor.warning)
            } else if level == nil || distance == "—" {
                Text("缺失或异常的读数显示为 —").font(.footnote).foregroundStyle(DSColor.textSecondary)
            }
            if let updated {
                Text("车辆状态更新于 " + ChinaDisplayTime.record(updated))
                    .font(.caption).foregroundStyle(DSColor.textSecondary)
            }
        }
    }

    @ViewBuilder private var readings: some View {
        reading("剩余油量", level.map { $0.formatted(.number.precision(.fractionLength(0...1))) + "%" } ?? "—")
        reading("预估续航", distance)
    }

    private func reading(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(DSColor.textSecondary)
            Text(value).font(.system(.title, design: .rounded, weight: .semibold)).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(value == "—" ? "暂无数据" : value))
    }
}

struct FuelDashboard: View {
    let vehicle: BBVehicle
    let percent: Double?
    let range: Distance?
    let stations: NearbyFuelStations
    @Environment(\.dismiss) private var dismiss
    @State private var records: [FillUp] = []
    @State private var editing = false
    @State private var pendingDeletion: FillUp?
    @State private var recordsUnavailable = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var selected: MKMapItem?
    @State private var camera: MapCameraPosition = .automatic
    @State private var km: Double?
    @State private var liters: Double?
    @State private var cost: Double?
    @State private var date = Date()
    @State private var capacity: Double?
    private var key: String { "fillUps.v1." + vehicle.vin }
    private func consumption(for fill: FillUp, after previous: FillUp) -> Double? {
        let distance = fill.km - previous.km
        guard fill.date > previous.date, previous.km >= 0, distance.isFinite, distance > 0, fill.liters > 0 else { return nil }
        let value = fill.liters * 100 / distance
        return value.isFinite ? value : nil
    }

    private var estimates: [DSComparisonChart.Sample] {
        let samples: [DSComparisonChart.Sample] = zip(records, records.dropFirst()).prefix(12).enumerated().compactMap { index, pair in
            guard let value = consumption(for: pair.0, after: pair.1) else { return nil }
            return .init(id: index, label: ChinaDisplayTime.compact(pair.0.date), value: value)
        }
        return Array(samples.reversed())
    }

    var body: some View {
        NavigationStack {
            DSList {
                Section {
                    VStack(alignment: .leading, spacing: DSSpacing.md) {
                        Label(vehicle.displayName, systemImage: "fuelpump.fill").font(.headline)
                        FuelReadings(percent: percent, range: range, updated: vehicle.syncDate)
                        Text("续航为车辆估值，请为路况和空调预留余量。")
                            .font(.footnote).foregroundStyle(DSColor.textSecondary)
                    }.padding(.vertical, DSSpacing.sm)
                }
                fillUpSection
                budgetSection
                if BetterBlueApp.offlineReview {
                    Section("附近油站") {
                        Label("隔离模拟不使用手机位置或查询附近油站。", systemImage: "location.slash")
                            .font(.footnote).foregroundStyle(DSColor.textSecondary)
                    }
                } else {
                    stationSection
                }
            }
            .scrollDismissesKeyboard(.immediately)
            .navigationTitle("燃油与续航")
            .toolbar { Button("完成") { dismiss() } }
            .onAppear {
                capacity = AppPreferences.local.object(forKey: key + ".capacity") as? Double
                if let data = AppPreferences.local.data(forKey: key) {
                    do {
                        records = try JSONDecoder().decode([FillUp].self, from: data)
                        recordsUnavailable = false
                    } catch {
                        recordsUnavailable = true
                    }
                }
            }
            .onChange(of: capacity) {
                if let capacity, !capacity.isFinite || capacity <= 0 { return }
                AppPreferences.local.set(capacity, forKey: key + ".capacity")
            }
            .onChange(of: records.map(\.id)) {
                guard !recordsUnavailable, let data = try? JSONEncoder().encode(records) else { return }
                AppPreferences.local.set(data, forKey: key)
            }
            .alert("删除加油记录？", isPresented: Binding(
                get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } }
            ), presenting: pendingDeletion) { record in
                Button("取消", role: .cancel) {}
                Button("删除", role: .destructive) { records.removeAll { $0.id == record.id } }
            } message: { record in
                Text("\(ChinaDisplayTime.record(record.date)) · \(record.liters.formatted()) L。删除后将按剩余记录重新估算油耗。")
            }
            .sheet(isPresented: $editing) { editor }
        }
    }

    private var fillUpSection: some View {
        Section {
            if recordsUnavailable {
                Label("无法读取本车的加油记录，已保留原始数据。", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(DSColor.warning)
            } else if let last = records.first {
                Text(ChinaDisplayTime.record(last.date)).foregroundStyle(DSColor.textSecondary)
                DSInfoRow("加满", value: "\(last.liters.formatted()) L · \(last.km.formatted()) km")
                if let cost = last.cost { DSInfoRow("金额", value: cost.formatted(.currency(code: "CNY"))) }
                if records.count > 1 {
                    if let value = consumption(for: last, after: records[1]) {
                        DSInfoRow("本段行驶", value: (last.km - records[1].km).formatted() + " km", symbol: "road.lanes")
                        DSInfoRow("本段估算油耗", value: value.formatted(.number.precision(.fractionLength(1))) + " L/100 km", active: true)
                    } else {
                        Text("记录时间、里程或加油量异常，无法估算本段油耗。").foregroundStyle(DSColor.warning)
                    }
                } else {
                    Text("下次加满并记录后，可查看本段油耗。").foregroundStyle(DSColor.textSecondary)
                }
                if records.count > 2 {
                    let values = estimates
                    VStack(alignment: .leading) {
                        Text("近 \(min(12, records.count - 1)) 段估算油耗").font(.headline)
                        DSComparisonChart(samples: values, unit: "L/100 km")
                            .id(records.prefix(13).map(\.id))
                        if values.count < min(12, records.count - 1) {
                            Text("时间、里程或加油量异常的区间已略过。")
                                .font(.footnote).foregroundStyle(DSColor.textSecondary)
                        }
                    }
                }
            } else {
                Text("第一次加满时，记下总里程和加油量。").foregroundStyle(DSColor.textSecondary)
            }
            Button("记录加满", systemImage: "plus.circle.fill") {
                let current = vehicle.odometer.units.convert(vehicle.odometer.length, to: .kilometers)
                km = current.isFinite && current > 0 ? current : nil
                liters = nil
                cost = nil
                date = .now
                editing = true
            }.disabled(recordsUnavailable)
            if !records.isEmpty {
                DisclosureGroup("加油记录（\(records.count)）") {
                    ForEach(records) { record in
                        DSInfoRow(ChinaDisplayTime.record(record.date), value: "\(record.km.formatted()) km · \(record.liters.formatted()) L", symbol: "fuelpump")
                            .swipeActions(allowsFullSwipe: false) {
                                Button("删除", systemImage: "trash", role: .destructive) { pendingDeletion = record }
                            }
                    }
                }
            }
        } header: { Text("上次加油 · 手动记录") } footer: {
            Text("连续两次加满后，按本次升数和里程差估算。中途漏记或部分加油会影响结果。")
        }
    }

    private var budgetSection: some View {
        Section {
            LabeledContent("油箱容量（L）") {
                TextField("按车型填写", value: $capacity, format: .number)
                    .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                    .accessibilityLabel("油箱容量，升")
            }
            if let capacity {
                if !capacity.isFinite || capacity <= 0 {
                    Text("请输入大于 0 的容量").foregroundStyle(DSColor.warning)
                } else if let percent, (0...100).contains(percent) {
                    let volume = capacity * ((100 - percent) / 100)
                    DSInfoRow("预计补满", value: volume.formatted(.number.precision(.fractionLength(1))) + " L")
                    if let last = records.first, let cost = last.cost, cost >= 0, last.liters > 0 {
                        let budget = volume * (cost / last.liters)
                        if budget.isFinite {
                            DSInfoRow("按上次单价估算", value: budget.formatted(.currency(code: "CNY")))
                        }
                    }
                } else {
                    Text("暂无有效油量，无法估算补油量。").foregroundStyle(DSColor.textSecondary)
                }
            }
        } header: { Text("补油计划 · \(vehicle.model)") } footer: {
            Text("请按本车手册填写，估算仅供预算参考，以实际跳枪为准。")
        }
    }

    private var validationMessage: String? {
        guard let km, km.isFinite, km >= 0 else { return "请填写非负的总里程。" }
        if let last = records.first {
            guard date > last.date else { return "加油时间须晚于 " + ChinaDisplayTime.record(last.date) }
            guard km > last.km else { return "总里程须大于上次的 \(last.km.formatted()) km。" }
        }
        guard let liters, liters.isFinite, liters > 0 else { return "加油量须大于 0 L。" }
        if let cost, !cost.isFinite || cost < 0 { return "金额不能为负数。" }
        return nil
    }

    private var editor: some View {
        NavigationStack {
            DSForm {
                DatePicker("加油时间", selection: $date, in: ...Date.now)
                    .environment(\.locale, ChinaDisplayTime.locale)
                    .environment(\.timeZone, ChinaDisplayTime.zone)
                Section {
                    LabeledContent("总里程（km）") {
                        TextField("仪表读数", value: $km, format: .number)
                            .multilineTextAlignment(.trailing).accessibilityLabel("总里程，公里")
                    }
                    LabeledContent("加油量（L）") {
                        TextField("实际升数", value: $liters, format: .number)
                            .multilineTextAlignment(.trailing).accessibilityLabel("加油量，升")
                    }
                    LabeledContent("金额（元）") {
                        TextField("选填", value: $cost, format: .number)
                            .multilineTextAlignment(.trailing).accessibilityLabel("金额，元，选填")
                    }
                } footer: {
                    Text(validationMessage ?? "请核对仪表里程，并确认本次已加满。")
                }.keyboardType(.decimalPad)
            }.navigationTitle("记录加满").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { editing = false } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存") {
                            guard validationMessage == nil, let km, let liters else { return }
                            records.insert(FillUp(date: date, km: km, liters: liters, cost: cost), at: 0)
                            editing = false
                        }.disabled(validationMessage != nil)
                    }
                }
        }
    }

    private var stationSection: some View {
        Section {
            Button { selected = nil; camera = .automatic; stations.locate() } label: {
                HStack { Label("查找手机附近 5 公里油站", systemImage: "location.fill"); Spacer(); if stations.busy { ProgressView() } }
            }.disabled(stations.busy)
            Text(stations.message).font(.caption).foregroundStyle(DSColor.textSecondary)
            if let phone = stations.origin, !stations.items.isEmpty {
                Map(position: $camera, selection: $selected) {
                    Annotation("手机", coordinate: phone.coordinate) { Image(systemName: "location.circle.fill").foregroundStyle(DSColor.accent).font(.title) }
                    ForEach(stations.items, id: \.self) { item in Marker(item: item).tag(item) }
                }.frame(height: 220).clipShape(.rect(cornerRadius: DSRadius.inset)).privacySensitive()
                if selected != nil {
                    Button("显示全部油站", systemImage: "map") { selected = nil; camera = .automatic }
                }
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
                        DSInfoRow(item.name ?? "加油站", value: "\(phone.distance(from: item.location).formatted(.number.precision(.fractionLength(0)))) m",
                                  symbol: selected == item ? "checkmark.circle.fill" : "fuelpump", active: selected == item)
                    }
                    .buttonStyle(DSPressStyle())
                    .accessibilityAddTraits(selected == item ? .isSelected : [])
                    .accessibilityHint("在地图上定位并显示导航、分享等操作")
                    if selected == item { stationActions(item) }
                }
            }
        } header: { Text("附近加油站") }
    }

    private func stationActions(_ item: MKMapItem) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            Button("导航", systemImage: "arrow.triangle.turn.up.right.diamond.fill") {
                item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDriving])
            }
            .frame(minHeight: 44)
            if let url = shareURL(item) {
                ShareLink(item: url) { Label("分享", systemImage: "square.and.arrow.up").frame(minHeight: 44) }
            }
            if let phone = item.phoneNumber, phone.contains(where: \.isNumber),
               let url = URL(string: "tel:" + phone.filter { $0.isNumber || $0 == "+" }) {
                Link("电话", destination: url).frame(minHeight: 44)
            }
        }.buttonStyle(.borderless).font(.subheadline)
    }

    private func shareURL(_ item: MKMapItem) -> URL? {
        var link = URLComponents()
        link.scheme = "https"
        link.host = "maps.apple.com"
        link.path = "/"
        let point = item.location.coordinate
        link.queryItems = [URLQueryItem(name: "ll", value: "\(point.latitude),\(point.longitude)"),
                           URLQueryItem(name: "q", value: item.name ?? "加油站")]
        return link.url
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
                        Text(host).font(.title2.bold()).fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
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
