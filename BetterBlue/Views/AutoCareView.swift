//
//  AutoCareView.swift
//  车辆诊断（Vehicle Diagnostics）—— 仅诊断能力，与驾驶洞察分离
//
//  数据源：中国区起亚车辆关怀诊断；其他车辆使用状态响应中的 DTC 信息。
//  三态：加载中 / 不可用（含原因）/ 已获取（正常 或 异常）
//

import BetterBlueKit
import SwiftData
import SwiftUI

struct AutoCareView: View {
    let vehicle: BBVehicle
    @Environment(\.modelContext) private var modelContext

    private enum DiagState {
        case localOnly
        case loading
        case unavailable(String)
        case loaded([DtcItem])
    }

    struct DtcItem: Identifiable, Codable {
        let id: String
        let name: String
        let value: Int?
    }

    @State private var lastDiagnosis: Date?
    @State private var diagnosisError: String?
    @State private var state: DiagState = .localOnly

    /// DTC 字段 → 中文系统名（0 = 正常）
    private let dtcMap: [(key: String, name: String)] = [
        ("dtcECU", "发动机系统"),
        ("dtcAT", "自动变速器系统"),
        ("dtcABSESC", "防抱死制动 / 电子稳定系统"),
        ("dtcEPS", "电动助力转向系统"),
        ("dtcEPB", "电子手刹"),
        ("dtcACU", "安全气囊"),
        ("dtcLDWS", "车道偏离预警系统"),
        ("dtcBMS", "电池管理系统"),
        ("dtcMCU", "电机控制器"),
        ("dtcMOTOR", "驱动电机"),
        ("dtcHCU", "混动控制器"),
        ("dtcLDC", "低压 DC-DC"),
        ("dtcECS", "电子控制悬架"),
        ("dtcAAF", "主动空气动力学"),
        ("dtcSCC", "智能巡航控制系统"),
        ("dtcTPMS", "胎压监测系统"),
        ("dtcVMCU", "整车控制器"),
    ]

    private var items: [DtcItem] {
        if case let .loaded(list) = state { return list }
        return []
    }

    private var allNormal: Bool {
        !items.isEmpty && items.allSatisfy { $0.value == 0 }
    }

    var body: some View {
        DSPage {
            if vehicle.isChinaKia {
                if let faults = vehicle.cabinStatus?.kiaFaults, !faults.isEmpty {
                    DSCardSection(title: "最近车况上报的故障") {
                        ForEach(faults) { fault in
                            Label(fault.title, systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(DSColor.warning)
                        }
                    }
                }
                KiaPageReadings(vehicle, .diagnosis)
                NavigationLink("月度故障排查") { ChinaServiceView(vehicle: vehicle, service: .monthly) }
            }
            if let lastDiagnosis { Text("上次诊断查询 · " + ChinaDisplayTime.record(lastDiagnosis)).font(.caption).foregroundStyle(.secondary) }
            if let diagnosisError { Text(diagnosisError).foregroundStyle(.secondary) }
            statusCard

            if case .loaded = state, !items.isEmpty {
                DSCardSection(title: "系统状态") {
                    VStack(spacing: 0) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            DSRow(
                                title: item.name,
                                showsSeparator: index < items.count - 1
                            ) {
                                Text(item.value.map { $0 == 0 ? "正常" : "异常" } ?? "未知")
                                    .dsText(
                                        DSTypography.numeric,
                                        color: item.value == 0 ? DSColor.textSecondary : DSColor.danger
                                    )
                            }
                        }
                    }
                }

                DSCard(variant: .inset) {
                    Text("诊断显示车机最近上报的系统状态。")
                        .dsText(DSTypography.caption, color: DSColor.textTertiary)
                }
            }

            NavigationLink {
                SafetyScoreView(vehicle: vehicle)
            } label: {
                DSCard(variant: .floating) {
                    HStack(spacing: DSSpacing.sm) {
                        Image(systemName: "chart.bar.doc.horizontal")
                            .font(.system(size: 18, weight: .medium))
                            .foregroundStyle(DSColor.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("驾驶洞察")
                                .dsText(DSTypography.rowLabel)
                            Text("安全驾驶评分")
                                .dsText(DSTypography.caption, color: DSColor.textSecondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(DSColor.textTertiary)
                    }
                }
            }
            .buttonStyle(.plain)
        }
        .navigationTitle("车辆诊断")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .onAppear {
            guard case .localOnly = state,
                  let saved = vehicle.offlinePages.load("diagnosis", as: [DtcItem].self),
                  !saved.value.isEmpty else { return }
            state = .loaded(saved.value)
            lastDiagnosis = saved.date
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("刷新诊断", systemImage: "arrow.clockwise") { Task { await load() } }
                    .disabled(refreshing)
            }
        }
    }

    // MARK: - Sections

    @ViewBuilder
    private var statusCard: some View {
        switch state {
        case .localOnly:
            DSCardSection(title: "车辆关怀诊断") {
                Label("暂无本地诊断报告，点右上角刷新获取。", systemImage: "stethoscope")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        case .loading:
            DSLoadingView(label: "正在读取车辆诊断…")
        case .unavailable(let reason):
            DSErrorView(
                title: "诊断数据不可用",
                message: reason,
                retry: { Task { await load() } }
            )
        case .loaded:
            DSCard(outline: allNormal ? nil : DSColor.warning.opacity(0.6)) {
                HStack(spacing: DSSpacing.sm) {
                    Image(systemName: allNormal ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(allNormal ? DSColor.success : DSColor.warning)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(allNormal ? "上次诊断项目正常" : (items.contains { ($0.value ?? 0) != 0 } ? "发现异常" : "部分系统状态未知"))
                            .dsText(DSTypography.headline)
                        let normal = items.filter { $0.value == 0 }.count
                        let unknown = items.filter { $0.value == nil }.count
                        Text("正常 \(normal) · 异常 \(items.count - normal - unknown) · 未知 \(unknown)")
                            .dsText(DSTypography.caption, color: DSColor.textSecondary)
                    }
                    Spacer()
                }
            }
        }
    }

    // MARK: - Load

    @State private var refreshing = false

    private func load() async {
        guard !refreshing else { return }
        refreshing = true
        defer {
            refreshing = false
            if case .loading = state { state = .localOnly }
        }
        if case .loaded = state {} else { state = .loading }
        guard let account = vehicle.account else {
            state = .unavailable("账号未就绪")
            return
        }
        if account.brandEnum == .kia, account.regionEnum == .china {
            do {
                let systems = try await account.nccwDiagnosis(vin: vehicle.vin)
                let labels = ["a/t": "自动变速器", "tpms": "胎压监测", "abs/esc": "防抱死制动 / 电子稳定系统",
                              "eps": "电动助力转向", "engine": "发动机", "epb": "电子手刹",
                              "airbag": "安全气囊", "scc": "智能巡航", "ldws": "车道偏离预警"]
                let items = systems.enumerated().map { index, system in
                    DtcItem(id: String(index), name: labels[system.name.lowercased()] ?? system.name,
                            value: system.stable.map { $0 ? 0 : 1 })
                }
                guard !items.isEmpty else {
                    if lastDiagnosis != nil { diagnosisError = "未返回新结果，显示上次诊断。" }
                    else { state = .unavailable("本车暂无已上报的诊断结果") }
                    return
                }
                state = .loaded(items)
                diagnosisError = nil
                lastDiagnosis = .now
                vehicle.offlinePages.save(items, as: "diagnosis")
            } catch is CancellationError {
                return
            } catch {
                if lastDiagnosis != nil { diagnosisError = "更新失败，显示上次诊断。" }
                else { state = .unavailable(error.localizedDescription) }
            }
            return
        }
        guard let raw = await account.fetchChinaRawStatus(vin: vehicle.vin, modelContext: modelContext) else {
            state = .unavailable("无法读取车辆状态（网络或登录会话异常），下拉可重试")
            return
        }
        guard let dtc = raw["dtcAutocare"] as? [String: Any] else {
            state = .unavailable("车辆未上报诊断数据；若已安装控制 PIN 仍无数据，请稍后重试")
            return
        }
        var out: [DtcItem] = []
        for entry in dtcMap {
            guard let v = (dtc[entry.key] as? NSNumber)?.intValue else { continue }
            out.append(DtcItem(id: entry.key, name: entry.name, value: v))
        }
        state = .loaded(out)
    }
}
