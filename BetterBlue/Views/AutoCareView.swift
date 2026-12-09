//
//  AutoCareView.swift
//  车辆诊断（Vehicle Diagnostics）—— 仅诊断能力，与驾驶洞察分离
//
//  数据源：GET /api/v2/spa/vehicles/{id}/status → resMsg.status.dtcAutocare（17 项）
//  三态：加载中 / 不可用（含原因）/ 已获取（正常 或 异常）
//

import BetterBlueKit
import SwiftData
import SwiftUI

struct AutoCareView: View {
    let vehicle: BBVehicle
    @Environment(\.modelContext) private var modelContext

    private enum DiagState {
        case loading
        case unavailable(String)
        case loaded([DtcItem])
    }

    struct DtcItem: Identifiable {
        let id: String
        let name: String
        let value: Int
    }

    @State private var state: DiagState = .loading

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
        items.allSatisfy { $0.value == 0 }
    }

    var body: some View {
        DSPage {
            statusCard

            if case .loaded = state, !items.isEmpty {
                DSCardSection(title: "系统状态") {
                    VStack(spacing: 0) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            DSRow(
                                title: item.name,
                                showsSeparator: index < items.count - 1
                            ) {
                                Text(item.value == 0 ? "正常" : "异常(\(item.value))")
                                    .dsText(
                                        DSTypography.numeric,
                                        color: item.value == 0 ? DSColor.textSecondary : DSColor.danger
                                    )
                            }
                        }
                    }
                }

                DSCard(variant: .inset) {
                    Text("诊断与驾驶评分为两项独立能力：诊断来自车辆 DTC 实时数据；驾驶评分由官方云端服务计算，当前接口不可用。")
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
        .task { await load() }
    }

    // MARK: - Sections

    @ViewBuilder
    private var statusCard: some View {
        switch state {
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
                        Text(allNormal ? "诊断结果正常" : "发现异常")
                            .dsText(DSTypography.headline)
                        Text(allNormal ? "系统无异常" : "请到服务中心检查")
                            .dsText(DSTypography.caption, color: DSColor.textSecondary)
                    }
                    Spacer()
                }
            }
        }
    }

    // MARK: - Load

    private func load() async {
        if case .loaded = state {} else { state = .loading }
        guard let account = vehicle.account else {
            state = .unavailable("账号未就绪")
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
