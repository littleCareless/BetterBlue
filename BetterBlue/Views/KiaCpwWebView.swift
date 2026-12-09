//
//  KiaCpwWebView.swift
//  用户设定（只读）
//
//  说明：官方 App 的「用户设定」写入通道是 BLE（UserProfileActivity.sendBleUserProfile），
//  属于数字钥匙范畴，本 App 不实现。此处只读展示云端已保存的设定：
//    GET /api/v1/cpw/vehicles/{id}/profile → presentSetupList[0].setupFile (base64 JSON)
//  键名与取值语义取自 APK：
//    UserProfile.java / UserProfileActivity.java / res/values/strings.xml
//

import BetterBlueKit
import SwiftUI
import WebKit

struct KiaCpwWebView: View {
    let vehicle: BBVehicle

    @State private var setup: [String: Any] = [:]
    @State private var draft: [String: Int] = [:]
    @State private var pendingKeys: Set<String> = []
    @State private var version = "1.0.0"
    @State private var fileName = "vehicleSetup.json"
    @State private var loading = true
    @State private var saving = false
    @State private var errorText: String?
    @State private var toast: String?
    @State private var toastIsError = false
    @State private var showOfficialWeb = false

    private var changed: Bool { draft != setup.compactMapValues { ($0 as? NSNumber)?.intValue } }

    // MARK: - 定义（键 → 中文名 + 取值解释）

    private struct Item {
        let key: String
        let title: String
        let options: [Int: String]?   // nil = 布尔开关
    }
    private struct SectionDef {
        let title: String
        let items: [Item]
    }

    /// 官方 App 对本车已开放的项
    private let sections: [SectionDef] = [
        SectionDef(title: "车门/行李箱 (智能钥匙)", items: [
            Item(key: "setting.usm.doorTrunk.autoLock", title: "车门自动落锁",
                 options: [1: "行驶时", 2: "R/N/D档时"]),
            Item(key: "setting.usm.doorTrunk.autoUnlock", title: "车门自动解锁",
                 options: [1: "关闭电源", 2: "P档时"]),
            Item(key: "setting.usm.doorTrunk.smartTrunkTailgate", title: "智能行李箱", options: nil),
        ]),
        SectionDef(title: "便利功能-迎宾后视镜 (智能钥匙)", items: [
            Item(key: "setting.usm.welcomeMirrorLight.enableonDoorUnlock", title: "车门解锁时启用", options: nil),
            Item(key: "setting.usm.welcomeMirrorLight.enableonDriverApproach", title: "驾驶员靠近时启用", options: nil),
        ]),
    ]

    /// 官方 App 未对本车显示、但设定文件里存在的项（高级控制）
    private let advancedSections: [SectionDef] = [
        SectionDef(title: "车门/行李箱 · 高级", items: [
            Item(key: "setting.usm.doorTrunk.walkAwayLock", title: "走开锁", options: nil),
            Item(key: "setting.usm.doorTrunk.hornFeedback", title: "示警反馈", options: nil),
        ]),
        SectionDef(title: "座椅/方向盘 · 高级", items: [
            Item(key: "setting.usm.seatSteeringWheel", title: "座椅（向前/向后）轻松迎宾功能",
                 options: [1: "幅度小", 2: "幅度大"]),
        ]),
        SectionDef(title: "驾驶员辅助 · 高级", items: [
            Item(key: "setting.usm.driverAssistance.SCCResponsiveness", title: "智能巡航反应速度", options: nil),
            Item(key: "setting.usm.driverAssistance.drivingAssist.laneFollowingAssist", title: "车道保持辅助", options: nil),
            Item(key: "setting.usm.driverAssistance.forwardSafety", title: "前向安全",
                 options: [0: "碰撞警告", 1: "防碰辅助"]),
            Item(key: "setting.usm.driverAssistance.blindSpotSafety", title: "盲点安全",
                 options: [0: "碰撞警告", 1: "防碰辅助"]),
        ]),
    ]

    var body: some View {
        List {
            if loading {
                Section { HStack { Spacer(); ProgressView(); Spacer() } }
            } else if let errorText {
                Section {
                    VStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Text(errorText).font(.caption).multilineTextAlignment(.center)
                    }
                }
            } else if setup.isEmpty {
                Section {
                    Text("未读取到已保存的车辆设定。").font(.caption).foregroundStyle(.secondary)
                }
            } else {
                ForEach(sections, id: \.title) { sec in
                    let rows = sec.items.filter { setup[$0.key] != nil }
                    if !rows.isEmpty {
                        Section(sec.title) {
                            ForEach(rows, id: \.key) { item in
                                editorRow(item)
                            }
                        }
                    }
                }
            }

            ForEach(advancedSections, id: \.title) { sec in
                let rows = sec.items.filter { setup[$0.key] != nil }
                if !rows.isEmpty {
                    Section(sec.title) {
                        ForEach(rows, id: \.key) { item in editorRow(item) }
                    }
                }
            }
            if setup.values.contains(where: { _ in true }) {
                Section {
                } footer: {
                    Text("「高级」分组的项官方 App 未对本车显示，但设定文件里存在。写入同样走云端队列；若车机不支持，可能被忽略。")
                }
            }

            Section {
                Button {
                    showOfficialWeb = true
                } label: {
                    Label("打开官方网页版设定", systemImage: "safari")
                }
            } footer: {
                Text("当前车辆设定文件版本 \(version)。官方网页版需要 2.0 元数据，若本车为 1.0 会显示空白，属正常。")
            }
        }
        .safeAreaInset(edge: .bottom) {
            if changed {
                VStack(spacing: 6) {
                    Button {
                        Task { await save() }
                    } label: {
                        HStack {
                            if saving { ProgressView().padding(.trailing, 6) }
                            Text(saving ? "正在下发…" : "保存并下发到车机")
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(saving)
                    Text("写入云端待应用变更，车机下次同步时生效")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 4)
                .background(.regularMaterial)
            }
        }
        .overlay(alignment: .bottom) {
            if let toast {
                HStack(spacing: 6) {
                    Image(systemName: toastIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(toastIsError ? .orange : .green)
                    Text(toast)
                        .font(.caption)
                        .multilineTextAlignment(.leading)
                }
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14))
                    .padding(.bottom, 20)
                    .onAppear {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self.toast = nil }
                    }
            }
        }
        .navigationTitle("用户设定")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
        .sheet(isPresented: $showOfficialWeb) {
            NavigationView {
                OfficialCpwPage(vehicle: vehicle)
                    .toolbar { ToolbarItem(placement: .navigationBarLeading) { Button("完成") { showOfficialWeb = false } } }
            }
            .presentationDetents([.large])
        }
    }

    /// 一行设定：官方 UI = 总开关；带档位的项 = 总开关 + 开启后选择档位
    @ViewBuilder
    private func editorRow(_ item: Item) -> some View {
        let v = draft[item.key] ?? -1
        let isPending = pendingKeys.contains(item.key)

        if let options = item.options {
            let on = v == 1 || v == 2
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Toggle(isOn: Binding(
                        get: { on },
                        // 关闭 → 0；开启 → 保持原档位，未设过则用第一个档位
                        set: { newOn in
                            if newOn {
                                draft[item.key] = (v == 2 || v == 1) ? v : 1
                            } else {
                                draft[item.key] = 0
                            }
                        }
                    )) {
                        HStack(spacing: 6) {
                            Text(item.title)
                            pendingBadge(isPending)
                        }
                    }
                }
                if on {
                    Picker("档位", selection: Binding(
                        get: { draft[item.key] ?? 1 },
                        set: { draft[item.key] = $0 }
                    )) {
                        ForEach(options.keys.sorted(), id: \.self) { k in
                            Text(options[k] ?? "\(k)").tag(k)
                        }
                    }
                    .pickerStyle(.segmented)
                    .padding(.leading, 2)
                }
                if v != 0 && v != 1 && v != 2 {
                    Text("当前值 \(v)（未设置/不支持）").font(.caption2).foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 2)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Toggle(isOn: Binding(
                    get: { v == 1 },
                    set: { draft[item.key] = $0 ? 1 : 0 }
                )) {
                    HStack(spacing: 6) {
                        Text(item.title)
                        pendingBadge(isPending)
                    }
                }
                if v != 0 && v != 1 {
                    Text("当前值 \(v)（非开/关两态，保持原值直到你修改）")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 2)
        }
    }

    @ViewBuilder
    private func pendingBadge(_ show: Bool) -> some View {
        if show {
            Text("待应用")
                .font(.caption2)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(.orange.opacity(0.15), in: Capsule())
                .foregroundStyle(.orange)
        }
    }

    private func describe(_ item: Item) -> String {
        guard let v = (setup[item.key] as? NSNumber)?.intValue else { return "—" }
        if let options = item.options {
            return options[v] ?? "未设置(\(v))"
        }
        switch v {
        case 0: return "关闭"
        case 1: return "开启"
        default: return "未设置(\(v))"
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        guard let account = vehicle.account else { errorText = "账号未就绪"; return }
        if let entry = await account.fetchChinaUserSetupEntry(vehicleId: vehicle.regId) {
            // 待应用变更叠加在已应用值之上：审计上 present 是旧值，pending 才是用户最新选择
            var merged = entry.values
            var pend = Set<String>()
            for (k, v) in entry.pending where k.hasPrefix("setting.") {
                merged[k] = v
                if (entry.values[k] as? NSNumber)?.intValue != (v as? NSNumber)?.intValue {
                    pend.insert(k)
                }
            }
            NSLog("%@", "[UserSetup] present=\(entry.values.count) pending=\(entry.pending.count) diff=\(pend.count) version=\(entry.version)")
            setup = merged
            version = entry.version
            fileName = entry.fileName
            pendingKeys = pend
            draft = merged.compactMapValues { ($0 as? NSNumber)?.intValue }
            errorText = nil
        } else if setup.isEmpty {
            errorText = "无法读取车辆设定（登录凭证或服务暂不可用），下拉可重试。"
        }
    }

    private func save() async {
        guard let account = vehicle.account else { return }
        saving = true
        toastIsError = false
        defer { saving = false }
        // 关键：draft 是「present 叠加 pending 后」的完整 12 项，直接整体回写。
        // 之前从 setup（已被合并覆盖）派生，会把 pending 里用户刚改的值又写回旧的 present 值。
        var values: [String: Any] = [:]
        for (k, v) in draft { values[k] = v }
        // 补上本轮未参与编辑但存在于设定文件里的键（防御性）
        for (k, v) in setup where values[k] == nil { values[k] = v }
        values["setting"] = [String: Any]()   // 清理历史残留的嵌套键
        NSLog("%@", "[UserSetup] save values=\(values.compactMapValues { ($0 as? NSNumber)?.intValue }.sorted { $0.key < $1.key })")
        let (ok, msg) = await account.saveChinaUserSetup(
            vehicleId: vehicle.regId, values: values,
            metaDataVersion: version, fileName: fileName)
        NSLog("%@", "[UserSetup] save ok=\(ok) msg=\(msg)")

        guard ok else {
            toastIsError = true
            toast = msg
            return
        }

        // 回读校验：服务端可能返回 S 但丢弃提交值（实测存在该行为），
        // 只有云端实际存下的值与提交值一致，才能说"已下发"。
        var mismatch: [String] = []
        if let entry = await account.fetchChinaUserSetupEntry(vehicleId: vehicle.regId) {
            for (k, v) in values where k.hasPrefix("setting.") {
                let sent = (v as? NSNumber)?.intValue
                let stored = (entry.pending[k] as? NSNumber)?.intValue
                    ?? (entry.values[k] as? NSNumber)?.intValue
                if let sent, let stored, sent != stored {
                    mismatch.append("\(k.split(separator: ".").last ?? "") \(stored)")
                }
            }
            var merged = entry.values
            for (k, v) in entry.pending where k.hasPrefix("setting.") { merged[k] = v }
            setup = merged
            draft = merged.compactMapValues { ($0 as? NSNumber)?.intValue }
            pendingKeys = Set(entry.pending.keys.filter { $0.hasPrefix("setting.") })
        }

        if mismatch.isEmpty {
            toastIsError = false
            toast = "已下发，待车机应用"
        } else {
            toastIsError = true
            toast = "云端未接受本次修改（仍为 \(mismatch.prefix(3).joined(separator: "、"))）。该通道当前无法写入，请使用官方 App 修改。"
            NSLog("%@", "[UserSetup] server ignored submitted values: \(mismatch)")
        }
    }
}

// MARK: - 官方网页版（该车可能因版本不兼容而空白）

private struct OfficialCpwPage: View {
    let vehicle: BBVehicle
    @State private var url: URL?
    @State private var loading = true

    var body: some View {
        Group {
            if let url {
                CpwRepresentable(url: url, onLoading: { loading = $0 })
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView("正在准备…")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea(edges: .bottom)
        .navigationTitle("官方设定页")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard let account = vehicle.account,
                  let token = await account.webTokenForCPW(vehicleId: vehicle.regId) else { return }
            var c = URLComponents(string: "https://prd.cn-ccapi.kia.com/web/v1/cpw/login")!
            c.queryItems = [
                URLQueryItem(name: "vehicleId", value: vehicle.regId),
                URLQueryItem(name: "token", value: token),
                URLQueryItem(name: "lang", value: "zh"),
            ]
            url = c.url
        }
    }
}

private struct CpwRepresentable: UIViewRepresentable {
    let url: URL
    let onLoading: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onLoading: onLoading) }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()
        let wv = WKWebView(frame: .zero, configuration: cfg)
        wv.navigationDelegate = context.coordinator
        wv.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        wv.translatesAutoresizingMaskIntoConstraints = true
        wv.scrollView.contentInsetAdjustmentBehavior = .never
        wv.load(URLRequest(url: url))
        return wv
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        uiView.frame = uiView.superview?.bounds ?? uiView.frame
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        let onLoading: (Bool) -> Void
        init(onLoading: @escaping (Bool) -> Void) { self.onLoading = onLoading }
        func webView(_ w: WKWebView, didStartProvisionalNavigation n: WKNavigation!) { onLoading(true) }
        func webView(_ w: WKWebView, didFinish n: WKNavigation!) { onLoading(false) }
        func webView(_ w: WKWebView, didFail n: WKNavigation!, withError e: Error) { onLoading(false) }
    }
}
