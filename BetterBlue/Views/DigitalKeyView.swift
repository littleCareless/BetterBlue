import BetterBlueKit
import SwiftUI

struct BLEKeyManagementView: View {
    typealias Query = KiaBLEKeys.Query
    typealias Row = KiaBLEKeys.Row
    let vehicle: BBVehicle
    @Environment(\.modelContext) private var context
    @State private var results: [Query: KiaBLEKeys.Payload] = [:]
    @State private var failed: Set<Query> = []
    @State private var busy = false
    @State private var message: String?
    @State private var alias = ""
    @State private var editing: String?
    @State private var pending: KiaBLEKeys.Change?

    var body: some View {
        DSList {
            if vehicle.bleFunc == "1" {
                Section("钥匙概览 · 当前账号") {
                    if case let .counts(c) = results[.count] {
                        DSInfoRow("已分享钥匙", value: String(c.ownerShareKeyCnt))
                        DSInfoRow("待处理请求", value: String(c.ownerRequestKeyAcceptCnt))
                        DSInfoRow("我发出的请求", value: String(c.userRequestKeyCnt))
                        DSInfoRow("已接受的分享", value: String(c.userShareKeyAcceptCnt))
                    } else { placeholder(.count) }
                }
                records(.keys, "我的钥匙", "暂无蓝牙钥匙")
                records(.incoming, "收到的请求", "暂无收到的请求")
                records(.outgoing, "我发出的请求", "暂无发出的请求")
                records(.devices, "钥匙设备 · " + vehicle.displayName, "暂无绑定设备")
                records(.shared, "车主分享 · " + vehicle.displayName, "暂无分享记录")
                Section(vehicle.displayName) {
                    DSNavigationLink("车辆详情", systemImage: "car.side") { VehicleInfoView(bbVehicle: vehicle) }
                    DSNavigationLink("车辆状态", systemImage: "gauge") { VehicleStatusDetailView(vehicle: vehicle) }
                    DSNavigationLink("车辆位置", systemImage: "location") { VehicleMapSheet(vehicle: vehicle) }
                    if case let .rows(rows) = results[.status], let status = rows.first {
                        DisclosureGroup("蓝牙钥匙车况") {
                            let rows = KiaVehicleReading.status(status)
                            VehicleReadingRows(rows: rows.filter { $0.warningIcon != nil } +
                                rows.filter { $0.warningIcon == nil })
                        }
                    } else if busy || failed.contains(.status) { placeholder(.status) }
                    else { Button("刷新蓝牙钥匙车况") { Task { await load() } } }
                }
                Section("原厂 App") {
                    Button("绑定新钥匙", action: official)
                    Button("申请或分享钥匙", action: official)
                    Button("使用蓝牙钥匙解锁或启动车辆", action: official)
                }
            }
        }
        .navigationTitle("蓝牙钥匙管理")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load(includeStatus: false) }
        .toolbar {
            Button("刷新钥匙列表", systemImage: "arrow.clockwise") {
                Task { await load(includeStatus: false) }
            }.disabled(busy)
        }
        .alert("修改钥匙别名", isPresented: shown($editing)) {
            TextField("钥匙别名", text: $alias)
            Button("保存") {
                if let editing { submit(.rename(asset: editing, alias: alias)) }
            }.disabled(alias.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("取消", role: .cancel) {}
        }
        .alert("确认处理这条请求？", isPresented: shown($pending)) {
            Button("确认", role: .destructive) { if let pending { submit(pending) } }
            Button("返回", role: .cancel) {}
        } message: {
            if case .refuse = pending { Text("将拒绝对方的钥匙请求。") }
            else { Text("将撤回你发出的钥匙请求。") }
        }
        .alert("蓝牙钥匙", isPresented: shown($message)) {
            Button("知道了", role: .cancel) {}
        } message: { Text(message ?? "") }
    }

    private func shown<T>(_ value: Binding<T?>) -> Binding<Bool> {
        Binding(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
    }

    private func official() {
        message = "绑定、申请、分享、接受或使用蓝牙钥匙需要原厂安全组件，请在 Kia Connect 原厂 App 中操作。"
    }

    @ViewBuilder private func placeholder(_ query: Query) -> some View {
        if failed.contains(query) {
            Button("读取失败，点此重试") { Task { await load(includeStatus: query == .status) } }.disabled(busy)
        } else if busy { ProgressView() }
        else { Text("下拉刷新钥匙列表").foregroundStyle(.secondary) }
    }

    private func records(_ query: Query, _ title: String, _ empty: String) -> some View {
        Section(title) {
            if case let .rows(rows) = results[query] {
                if rows.isEmpty { Text(empty).foregroundStyle(.secondary) }
                ForEach(rows.indices, id: \.self) { index in
                    let row = rows[index]
                    DisclosureGroup(label(row, index)) {
                        fields(row)
                        actions(row, query)
                            .buttonStyle(.borderless)
                            .disabled(busy)
                    }
                }
            } else { placeholder(query) }
        }
    }

    private func label(_ row: Row, _ index: Int) -> String {
        let person = row["requestUserInfo"]?.objectValue ?? row["ownerUserInfo"]?.objectValue
        let names = [row["vehicleAlias"], row["modelName"], person?["userName"],
                     row["plateNo"], row["vehicleModelNm"]]
        return names.compactMap { $0?.stringValue }.first { !$0.isEmpty }
            ?? row["requestDate"]?.stringValue.flatMap(KiaPageDetails.date)
            ?? "记录 \(index + 1)"
    }

    @ViewBuilder private func actions(_ row: Row, _ query: Query) -> some View {
        if query == .keys {
            if let asset = row["virtualKeyAssetId"]?.stringValue, !asset.isEmpty {
                Button("修改别名") { alias = row["vehicleAlias"]?.stringValue ?? ""; editing = asset }
            } else { Text("缺少钥匙标识，请在原厂 App 中修改别名。") }
        }
        if query == .incoming { Button("接受请求", action: official) }
        if let id = row["requestId"]?.stringValue, !id.isEmpty {
            if query == .incoming { Button("拒绝请求", role: .destructive) { pending = .refuse(request: id) } }
            if query == .outgoing { Button("取消请求", role: .destructive) { pending = .cancel(request: id) } }
        }
    }

    private func fields(_ row: Row) -> some View {
        let items = Self.flatten(row)
        return ForEach(items.indices, id: \.self) { i in
            DSInfoRow(items[i].0, value: items[i].1).font(.subheadline)
        }
    }

    private static func flatten(_ row: Row, prefix: String = "") -> [(String, String)] {
        let titles = ["vehicleAlias":"别名","vehicleModelNm":"车型","plateNo":"车牌","modelName":"设备",
                      "osName":"系统","requestDate":"申请时间","requestMsg":"留言","status":"状态",
                      "ownerUserInfo":"车主","requestUserInfo":"申请人","userName":"姓名","userPhoneNum":"手机号",
                      "period":"有效期","startDate":"开始","endDate":"结束","permission":"权限","actionName":"名称"]
        var result: [(String, String)] = []
        for key in row.keys.sorted() {
            guard let value = row[key], !["carImageUrl","virtualKeyAssetId","virtualKey","userId"].contains(key),
                  !["requestId","asset","user","device","assetPayload","userPayload","parameter","privateKey"].contains(key),
                  !key.lowercased().contains("token") else { continue }
            let name = prefix + (titles[key] ?? key)
            if let object = value.objectValue { result += flatten(object, prefix: name + " · ") }
            else if let array = value.arrayValue {
                for (i, item) in array.enumerated() {
                    result += flatten([String(i + 1): item], prefix: name + " ")
                }
            } else if let text = value.stringValue, !text.isEmpty {
                let display: String
                switch key {
                case "startDate", "endDate", "requestDate": display = KiaPageDetails.date(text) ?? "时间待确认"
                case "userPhoneNum": display = UserCenterIdentity.maskedUsername(text)
                case "status" where Int(text) != nil: display = "状态待确认"
                case "actionName":
                    display = ["ACTION_ACTIVE_DOOR_LOCK":"锁车","ACTION_ACTIVE_DOOR_UNLOCK":"解锁",
                               "ACTION_ACTIVE_ENGINE_START":"启动发动机","ACTION_ACTIVE_HORN_AND_LIGHT":"闪灯鸣笛"][text] ?? "未识别的权限"
                default: display = text
                }
                result.append((name, display))
            }
        }
        return result
    }

    private func load(includeStatus: Bool = true) async {
        guard !busy, vehicle.bleFunc == "1" else { return }
        busy = true
        defer { busy = false }
        await refresh(includeStatus: includeStatus)
    }

    private func refresh(includeStatus: Bool = false) async {
        failed = []
        results = [:]
        guard let api = try? await vehicle.account?.bleKeys(vehicle, context: context) else {
            failed = Set(Query.allCases)
            return
        }
        await withTaskGroup(of: (Query, KiaBLEKeys.Payload?).self) { group in
            for query in Query.allCases where includeStatus || query != .status {
                group.addTask {
                    do {
                        let payload = try await api.read(query)
                        #if DEBUG
                        if ProcessInfo.processInfo.arguments.contains("-BLEKeyReadCheck") {
                            switch payload {
                            case let .counts(c):
                                print("[DKC] count HTTP 200 parsed", c.ownerShareKeyCnt, c.ownerRequestKeyAcceptCnt,
                                      c.userRequestKeyCnt, c.userShareKeyAcceptCnt)
                            case let .rows(rows): print("[DKC] \(query) HTTP 200 parsed", rows.count)
                            }
                        }
                        #endif
                        return (query, payload)
                    } catch {
                        #if DEBUG
                        if ProcessInfo.processInfo.arguments.contains("-BLEKeyReadCheck") {
                            print("[DKC] \(query) failed", (error as? APIError)?.message ?? "transport or decoding")
                        }
                        #endif
                        return (query, nil)
                    }
                }
            }
            for await (query, payload) in group {
                if let payload { results[query] = payload } else { failed.insert(query) }
            }
            if Task.isCancelled {
                results = [:]
                failed = []
            }
        }
    }

    private func submit(_ change: KiaBLEKeys.Change) {
        guard !busy, let account = vehicle.account else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let api = try await account.bleKeys(vehicle, context: context)
                try await api.submit(change)
                message = "已提交，请下拉刷新钥匙列表核对结果。"
            } catch { message = "未能确认操作结果，请刷新后核对，避免重复提交。" }
        }
    }

}

struct KiaMiniProgramButton<Label: View>: View {
    @ViewBuilder let label: () -> Label
    @State private var presented = false

    var body: some View {
        Button { presented = true } label: { label() }
            .kiaMiniProgramPrompt(isPresented: $presented)
    }
}

extension View {
    func kiaMiniProgramPrompt(isPresented: Binding<Bool>) -> some View {
        modifier(KiaMiniProgramPrompt(isPresented: isPresented))
    }
}

private struct KiaMiniProgramPrompt: ViewModifier {
    @Binding var isPresented: Bool
    @Environment(\.openURL) private var openURL
    @State private var failed = false

    func body(content: Content) -> some View {
        content
            .alert("在微信中打开 KiaConnect", isPresented: $isPresented) {
                Button("复制口令并打开微信") {
                    guard let url = URL(string: "weixin://") else { return }
                    UIPasteboard.general.string = "#小程序://KiaConnect/GqI8QaONAedhBKr"
                    openURL(url) { accepted in
                        if !accepted { failed = true }
                    }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("在微信中将口令粘贴到「文件传输助手」并发送，再点消息里的小程序链接。")
            }
            .alert("无法打开微信", isPresented: $failed) {
                Button("知道了", role: .cancel) {}
            } message: {
                Text("口令已复制。请确认已安装微信，或手动打开微信搜索「KiaConnect」。")
            }
    }
}
