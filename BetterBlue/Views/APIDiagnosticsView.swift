//
//  APIDiagnosticsView.swift
//  只读 API 诊断（仅 DEBUG 构建）
//
//  安全约束（硬性）：
//  · 只执行下方白名单内的只读探针，**不提供任意 URL 执行器**
//  · 不导出 token / cookie / 密码 / PIN / 完整 VIN
//  · 不触发任何车控、权限修改、配置写入
//  · Release 构建下整个文件为空
//

#if DEBUG
import BetterBlueKit
import SwiftUI

/// 白名单探针（唯一可执行集合）
private enum DiagnosticProbe: String, CaseIterable, Identifiable {
    case vehicles          = "车辆列表 /api/v1/vehicles"
    case vehicleProfile    = "车辆档案 /profile（只读）"
    case rawStatus         = "车辆状态（原始）"
    case tmuFeature        = "能力开关 /g2/tmu/feature"
    case svcAuthInfo       = "服务授权 getSvcAuthInfo"
    case noticeList        = "公告列表 /api/app/noticeList"
    case urgentNotice      = "紧急公告"
    case cpwSetup          = "CPW 用户设定（读）"
    case driveHistory      = "驾驶历史 drvhistory"
    case pushSettings      = "推送设置（读）"
    case sharedMembers     = "共享成员（读）"
    case weather           = "天气"

    var id: String { rawValue }
    var isWrite: Bool { false }
}

private struct ProbeResult: Identifiable {
    let id = UUID()
    let probe: DiagnosticProbe
    var ok: Bool
    var bytes: Int
    var keys: [String]
    var message: String?
    var redactedJSON: String
}

struct APIDiagnosticsView: View {
    let vehicle: BBVehicle

    @State private var results: [ProbeResult] = []
    @StateObject private var capability = VehicleCapabilityProvider()
    @State private var capabilitySummary: String = "—"
    @State private var cachedRaw: [DiagnosticProbe: [String: Any]] = [:]
    @State private var running = false
    @State private var exported: URL?
    @State private var handoffStatus: String?

    var body: some View {
        DSList {
            Section {
                Text("只读诊断：仅执行白名单探针，不含任何车控/写入。")
                    .font(.footnote)
                    .foregroundStyle(DSColor.textSecondary)
            }

            Section("DSH 真车接口验证") {
                Button("运行 Phase A 只读测试") {
                    Task { await runHandoffReads() }
                }
                .disabled(running || vehicle.account == nil)
                if let handoffStatus { Text(handoffStatus) }
            }

            Section("探针") {
                ForEach(DiagnosticProbe.allCases) { p in
                    HStack {
                        Text(p.rawValue).font(.system(size: 13))
                        Spacer()
                        if let r = results.first(where: { $0.probe == p }) {
                            if r.ok {
                                Text("\(r.bytes) B").font(.caption2).foregroundStyle(DSColor.success)
                            } else {
                                Text("失败").font(.caption2).foregroundStyle(DSColor.warning)
                            }
                        } else {
                            Text("—").font(.caption2).foregroundStyle(DSColor.textTertiary)
                        }
                    }
                }
            }

            Section("能力层（raw → semantic）") {
                Text(capabilitySummary).font(.system(size: 11, design: .monospaced))
                if capability.hasRealData(for: vehicle.vin) {
                    ForEach(VehicleCapabilityKey.allCases, id: \.rawValue) { k in
                        let st = capability.capability(for: vehicle.vin).state(k)
                        if !st.isUnknown {
                            HStack {
                                Text(k.rawValue).font(.system(size: 11))
                                Spacer()
                                Text(describe(st)).font(.system(size: 10))
                                    .foregroundStyle(st.isSupported ? DSColor.success : DSColor.warning)
                            }
                        }
                    }
                } else {
                    Text("尚无真实能力数据（需成功取得 status 或 /g2/tmu/feature）")
                        .font(.caption2).foregroundStyle(DSColor.textTertiary)
                }
            }

            Section("结果") {
                ForEach(results) { r in
                    DisclosureGroup {
                        Text(r.redactedJSON)
                            .font(.system(size: 10, design: .monospaced))
                            .textSelection(.enabled)
                        if let m = r.message {
                            Text(m).font(.caption2).foregroundStyle(DSColor.warning)
                        }
                    } label: {
                        HStack {
                            Image(systemName: r.ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .foregroundStyle(r.ok ? DSColor.success : DSColor.warning)
                            Text(r.probe.rawValue).font(.system(size: 12))
                        }
                    }
                }
            }

            Section {
                if let exported {
                    ShareLink(item: exported) { Text("导出脱敏报告") }
                }
            }
        }
        .navigationTitle("API 诊断（只读）")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(running ? "运行中…" : "运行") { Task { await run() } }
                    .disabled(running || vehicle.account == nil)
            }
        }
        .overlay { if running { ProgressView() } }
    }

    // MARK: - 执行

    private func runHandoffReads() async {
        guard !running, let account = vehicle.account else { return }
        running = true
        exported = nil
        handoffStatus = "正在读取车辆档案、状态、授权、CPW、NCCW 和账号会话"
        defer { running = false }
        let rows = await account.runK5HandoffReads(vin: vehicle.vin)
        do {
            exported = try Self.writeHandoffReport(rows)
            handoffStatus = "已记录 \(rows.count) 项结果"
        } catch {
            handoffStatus = "报告保存失败"
        }
    }

    static func writeHandoffReport(_ rows: [[String: Any]]) throws -> URL {
        let data = try JSONSerialization.data(withJSONObject: [
            "capturedAt": ISO8601DateFormatter().string(from: Date()),
            "rows": rows
        ], options: [.sortedKeys, .prettyPrinted])
        let url = URL.documentsDirectory.appendingPathComponent("k5-phase-a-sanitized.json")
        try data.write(to: url, options: .atomic)
        return url
    }

    private func run() async {
        guard let account = vehicle.account else { return }
        running = true
        results = []
        defer { running = false }

        guard let context = vehicle.modelContext else { return }
        do { try await account.initialize(modelContext: context) }
        catch { handoffStatus = "登录会话不可用"; return }
        for p in DiagnosticProbe.allCases {
            guard !Task.isCancelled else { return }
            let raw = await call(p, account: account)
            cachedRaw[p] = raw
            let data = (try? JSONSerialization.data(withJSONObject: raw, options: [.sortedKeys])) ?? Data()
            let red = Redactor.redact(raw)
            let jsonText = (try? JSONSerialization.data(withJSONObject: red,
                            options: [.prettyPrinted, .sortedKeys]))
                            .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
            results.append(ProbeResult(
                probe: p,
                ok: !raw.isEmpty,
                bytes: data.count,
                keys: raw.keys.sorted(),
                message: raw.isEmpty ? "空响应或未认证" : nil,
                redactedJSON: String(jsonText.prefix(6000))
            ))
        }
        ingestCapability()
        writeExport()
    }

    private func call(_ p: DiagnosticProbe, account: BBAccount) async -> [String: Any] {
        switch p {
        case .vehicles:      return ["count": vehicle.account?.safeVehicles.count ?? 0]
        case .vehicleProfile: return await account.diagVehicleProfile(vin: vehicle.vin)
        case .rawStatus:     return await account.diagRawStatus(vin: vehicle.vin)
        case .tmuFeature:    return await account.diagTmuFeature(vin: vehicle.vin)
        case .svcAuthInfo:   return await account.diagSvcAuthInfo(vin: vehicle.vin)
        case .noticeList:    return await account.diagNoticeList(vin: vehicle.vin)
        case .urgentNotice:  return await account.diagUrgentNotice(vin: vehicle.vin)
        case .cpwSetup:      return await account.diagCPWSetup(vin: vehicle.vin)
        case .driveHistory:  return await account.diagDriveHistory(vin: vehicle.vin)
        case .pushSettings:  return await account.diagPushSettings(vin: vehicle.vin)
        case .sharedMembers: return await account.diagSharedMembers(vin: vehicle.vin)
        case .weather:       return await account.diagWeather(vin: vehicle.vin)
        }
    }

    private func ingestCapability() {
        let status = results.first { $0.probe == .rawStatus }
        let feature = results.first { $0.probe == .tmuFeature }
        if let f = feature, f.ok, let raw = cachedRaw[.tmuFeature] {
            capability.ingestTmuFeature(vehicleId: vehicle.vin, raw: raw)
        }
        if let s = status, s.ok, let raw = cachedRaw[.rawStatus] {
            capability.ingestStatus(vehicleId: vehicle.vin, raw: raw)
        }
        let c = capability.capability(for: vehicle.vin)
        let sup = c.states.values.filter { $0.isSupported }.count
        let uns = c.states.values.filter { if case .unsupported = $0 { return true }; return false }.count
        let unk = c.states.values.filter { $0.isUnknown }.count
        capabilitySummary = "supported=\(sup) unsupported=\(uns) unknown=\(unk) / \(c.states.count)"
    }

    private func describe(_ s: CapabilityState) -> String {
        switch s {
        case .supported: return "supported"
        case .unsupported(let r): return "unsupported(\(r.rawValue))"
        case .unavailable(let r): return "unavailable(\(r.rawValue))"
        case .unknown: return "unknown"
        }
    }

    private func writeExport() {
        let payload: [String: Any] = [
            "generatedAt": ISO8601DateFormatter().string(from: Date()),
            "vinMasked": Redactor.maskVIN(vehicle.vin),
            "readOnly": true,
            "probes": results.map { r in
                ["probe": r.probe.rawValue, "ok": r.ok, "bytes": r.bytes,
                 "keys": r.keys, "message": r.message ?? "", "json": r.redactedJSON]
            }
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload,
                        options: [.prettyPrinted, .sortedKeys]) else { return }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("kia-diag-\(Int(Date().timeIntervalSince1970)).json")
        try? data.write(to: url)
        exported = url
    }
}

// MARK: - 脱敏

enum Redactor {
    static let sensitiveKeys: Set<String> = [
        "accessToken", "access_token", "refreshToken", "refresh_token", "controlToken",
        "token", "ccspToken", "password", "pin", "secret", "cookie", "authorization",
        "x-access-token", "deviceId", "deviceUuid"
    ]

    static func redact(_ value: Any, depth: Int = 0) -> Any {
        guard depth < 8 else { return "…" }
        if let dict = value as? [String: Any] {
            var out: [String: Any] = [:]
            for (k, v) in dict {
                if sensitiveKeys.contains(k) || sensitiveKeys.contains(k.lowercased()) {
                    out[k] = "<redacted>"
                } else if k.lowercased() == "vin", let s = v as? String {
                    out[k] = maskVIN(s)
                } else if ["vehicleid", "carid"].contains(k.lowercased()), let s = v as? String {
                    out[k] = String(s.prefix(6)) + "…"
                } else {
                    out[k] = redact(v, depth: depth + 1)
                }
            }
            return out
        }
        if let arr = value as? [Any] {
            return arr.prefix(50).map { redact($0, depth: depth + 1) }
        }
        return value
    }

    /// 按交接要求保留 VIN 前 6 位和后 4 位。
    static func maskVIN(_ vin: String) -> String {
        guard vin.count > 10 else { return "***" }
        return vin.prefix(6) + "**" + vin.suffix(4)
    }
}
#endif
