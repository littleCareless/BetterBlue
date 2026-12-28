//
//  AutoCareView.swift
//  车辆诊断（Vehicle Diagnostics）—— 仅诊断能力，与驾驶洞察分离
//
//  数据源：中国区起亚车辆关怀诊断；其他车辆使用状态响应中的 DTC 信息。
//  诊断报告和最近车况可能来自不同时间，分别展示。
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
        case loaded([DtcItem], ReportSource)
    }

    private enum ReportSource: String {
        case local = "本地诊断报告"
        case care = "起亚车辆关怀"
        case status = "车辆状态报告"
    }

    struct DtcItem: Identifiable, Codable {
        enum Status: String {
            case normal = "正常"
            case abnormal = "异常"
            case unknown = "未知"
        }

        let id: String
        let name: String
        let value: Int?

        var status: Status {
            switch value {
            case 0: .normal
            case 1: .abnormal
            default: .unknown
            }
        }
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

    var body: some View {
        if vehicle.account?.brandEnum == .fake {
            DSPage {
                DSCardSection(title: "模拟车辆") {
                    Text("模拟账号没有实车故障报告。你可以查看模拟车况，或在蓄电池页面导入本地车机报告。")
                        .font(.subheadline).foregroundStyle(DSColor.textSecondary)
                }
                K5BatteryCard(vehicle: vehicle)
                DSCard(padding: 0) {
                    NavigationLink {
                        VehicleStatusDetailView(vehicle: vehicle)
                    } label: {
                        VehicleMenuRow("模拟车况", icon: "gauge.with.dots.needle.67percent", detail: "车门、车窗与胎压提醒")
                    }
                    .buttonStyle(DSPressStyle())
                }
            }
            .navigationTitle("车辆诊断")
            .navigationBarTitleDisplayMode(.inline)
        } else {
            connectedDiagnosis
        }
    }

    private var connectedDiagnosis: some View {
        DSPage {
            if vehicle.isChinaKia, let faults = vehicle.cabinStatus?.kiaFaults, !faults.isEmpty {
                DSInfoGroup("最近车况上报的故障") {
                    ForEach(faults) { fault in
                        DSInfoRow(fault.title, value: "报告故障", symbol: "exclamationmark.triangle.fill", warning: true)
                    }
                    if let date = vehicle.syncDate {
                        DSInfoRow("最近车况时间", value: ChinaDisplayTime.record(date), symbol: "clock")
                    }
                }
            }
            statusCard

            if vehicle.isChinaKia {
                KiaPageReadings(vehicle, .diagnosis)
            }

            DSCard(variant: .floating) {
                VStack(spacing: 0) {
                    if vehicle.isChinaKia {
                        NavigationLink {
                            ChinaServiceView(vehicle: vehicle, service: .monthly)
                        } label: {
                            DSInfoRow("月度故障排查", isLink: true, value: "", symbol: "calendar")
                        }
                        Divider()
                    }
                    NavigationLink {
                        SafetyScoreView(vehicle: vehicle)
                    } label: {
                        DSInfoRow("驾驶洞察", isLink: true, value: "安全驾驶评分", symbol: "chart.bar.doc.horizontal")
                    }
                }
            }
            .buttonStyle(DSPressStyle())
        }
        .navigationTitle("车辆诊断")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .onAppear {
            guard case .localOnly = state,
                  let saved = vehicle.offlinePages.load("diagnosis", as: [DtcItem].self),
                  !saved.value.isEmpty else { return }
            state = .loaded(saved.value, .local)
            lastDiagnosis = saved.date
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if refreshing {
                    ProgressView().accessibilityLabel("正在刷新诊断")
                } else {
                    Button("刷新诊断", systemImage: "arrow.clockwise") { Task { await load() } }
                }
            }
        }
    }

    // MARK: - Sections

    @ViewBuilder
    private var statusCard: some View {
        switch state {
        case .localOnly:
            DSEmptyStateView(
                icon: "stethoscope", title: "本机暂无诊断报告",
                message: "点右上角刷新或下拉，查看\(vehicle.displayName)已上报的诊断结果。"
            )
        case .loading:
            DSLoadingView(label: "正在读取车辆诊断…")
        case .unavailable(let reason):
            DSErrorView(
                title: "诊断数据不可用",
                message: reason,
                retry: { Task { await load() } }
            )
        case .loaded(let items, _) where items.isEmpty:
            DSEmptyStateView(icon: "stethoscope", title: "暂无可识别的诊断项目", message: "本次车况未包含可用的系统诊断数据。")
        case .loaded(let items, let source):
            reportSummary(items, source: source)
            DSInfoGroup("诊断项目") {
                ForEach(items) { item in
                    DSInfoRow(item.name, value: item.status.rawValue,
                              symbol: item.status == .abnormal ? "exclamationmark.triangle" : nil,
                              tint: item.status == .abnormal ? DSColor.danger : DSColor.textSecondary)
                }
            }
        }
    }

    private func reportSummary(_ items: [DtcItem], source: ReportSource) -> some View {
        let normal = items.filter { $0.status == .normal }.count
        let abnormal = items.filter { $0.status == .abnormal }.count
        let unknown = items.count - normal - abnormal
        let summary: (title: String, icon: String, tint: Color)
        if abnormal > 0 {
            summary = ("报告中有 \(abnormal) 项异常", "exclamationmark.triangle.fill", DSColor.danger)
        } else if unknown > 0 {
            summary = ("有 \(unknown) 项状态未知", "questionmark.circle", DSColor.textSecondary)
        } else {
            summary = ("报告中的项目均正常", "checkmark.seal.fill", DSColor.success)
        }
        return DSCard {
            VStack(alignment: .leading, spacing: DSSpacing.sm) {
                if let diagnosisError, !refreshing {
                    Label(diagnosisError, systemImage: "exclamationmark.triangle")
                        .dsText(DSTypography.caption, color: DSColor.warning)
                }
                Label {
                    Text(summary.title).dsText(DSTypography.title)
                } icon: {
                    Image(systemName: summary.icon)
                        .font(.title2)
                        .foregroundStyle(summary.tint)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: DSSpacing.md) {
                        reportCounts(normal: normal, abnormal: abnormal, unknown: unknown)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: DSSpacing.xxs) {
                        reportCounts(normal: normal, abnormal: abnormal, unknown: unknown)
                    }
                }
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(DSColor.textSecondary)
                Divider()
                VStack(alignment: .leading, spacing: DSSpacing.xxs) {
                    Text("\(vehicle.displayName) · \(source.rawValue)")
                    if let lastDiagnosis {
                        Text((source == .local ? "保存时间 · " : "查询时间 · ") + ChinaDisplayTime.record(lastDiagnosis))
                    }
                    Text("仅反映报告所列项目，车况上报时间可能不同。")
                }
                .dsText(DSTypography.caption, color: DSColor.textSecondary)
            }
        }
    }

    @ViewBuilder
    private func reportCounts(normal: Int, abnormal: Int, unknown: Int) -> some View {
        Text("正常 \(normal) 项")
        Text("异常 \(abnormal) 项")
        Text("未知 \(unknown) 项")
    }

    // MARK: - Load

    @State private var refreshing = false

    private func reportFailure(_ reason: String) {
        if case let .loaded(items, _) = state, !items.isEmpty {
            diagnosisError = reason + "\n仍显示上次报告。"
        } else {
            state = .unavailable(reason)
        }
    }

    private func load() async {
        guard !refreshing else { return }
        refreshing = true
        defer {
            refreshing = false
            if case .loading = state { state = .localOnly }
        }
        if case .loaded = state {} else { state = .loading }
        guard let account = vehicle.account else {
            reportFailure("账号未就绪，请检查登录状态。")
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
                    reportFailure("本次查询未返回诊断结果。")
                    return
                }
                state = .loaded(items, .care)
                diagnosisError = nil
                lastDiagnosis = .now
                vehicle.offlinePages.save(items, as: "diagnosis")
            } catch is CancellationError {
                return
            } catch let error as KiaNccwService.Failure {
                reportFailure(error.localizedDescription)
            } catch let error as URLError where error.code == .timedOut {
                reportFailure("诊断查询超时，请稍后重试。")
            } catch {
                reportFailure("未能获取诊断报告，请检查网络和登录状态。")
            }
            return
        }
        guard let raw = await account.fetchChinaRawStatus(vin: vehicle.vin, modelContext: modelContext) else {
            reportFailure("未能读取车辆状态，请检查网络和登录状态。")
            return
        }
        guard let dtc = raw["dtcAutocare"] as? [String: Any] else {
            reportFailure("本次车况中没有诊断数据，请稍后重试。")
            return
        }
        var out: [DtcItem] = []
        for entry in dtcMap {
            guard let number = dtc[entry.key] as? NSNumber else { continue }
            // 小数无法作为诊断标记，避免截断后将未知状态显示为正常。
            out.append(DtcItem(id: entry.key, name: entry.name, value: Int(number.stringValue)))
        }
        state = .loaded(out, .status)
        diagnosisError = nil
        lastDiagnosis = .now
    }
}
