//
//  SafetyScoreView.swift
//  驾驶洞察（Driving Insights）—— 与车辆诊断（Auto Care）分离
//
//  事实基线（见 07-docs/AUTOCARE_VERIFICATION.md / AUTOCARE_AUTH_RESEARCH.md）：
//  · 官方「安全驾驶评分」由云端服务计算，当前会话接口不可达（nccw getSafeDrivingPoint → 5001）
//  · drvhistory / monthlyreport 在本车 2.0 会话返回空数据
//  → 因此本页不生成任何分数，只展示接口真实返回；无数据即显示不可用。
//

import BetterBlueKit
import SwiftUI

struct SafetyScoreView: View {
    let vehicle: BBVehicle
    @State private var raw: [String: Any] = [:]
    @State private var loading = true

    private var info: [[String: Any]] { (raw["drivingInfo"] as? [[String: Any]]) ?? [] }
    private var detail: [[String: Any]] { (raw["drivingInfoDetail"] as? [[String: Any]]) ?? [] }

    /// 只有真正带了统计字段才算有数据（drivingInfo 里可能只有 drivingPeriod）
    private var hasUsableData: Bool {
        info.contains { $0["calculativeOdo"] != nil || $0["totalPwrCsp"] != nil }
            || !detail.isEmpty
    }

    var body: some View {
        List {
            // 1) 评分：明确不可用，绝不编造
            Section {
                HStack(spacing: 12) {
                    Image(systemName: "lock.slash")
                        .font(.title2).foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("安全驾驶评分 暂不可用").font(.headline)
                        Text("该分数由官方云端服务计算，当前版本未获得可用接口。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("评分")
            } footer: {
                Text("本地不会根据急加速/急刹车等行为推算分数，以免与官方评分混淆。")
            }

            // 2) 官方页面入口（页面自身决定是否显示数据）
            Section {
                NavigationLink {
                    KiaNccwWebView(vehicle: vehicle)
                } label: {
                    Label("打开官方车辆关怀页面", systemImage: "safari")
                }
            } footer: {
                Text("官方 H5 页面；若该车未开通评分服务，页面只显示评分规则说明。")
            }

            // 3) 驾驶统计：仅展示接口真实返回
            if loading {
                Section { HStack { Spacer(); ProgressView(); Spacer() } }
            } else if hasUsableData {
                if !info.isEmpty {
                    Section("周期汇总") {
                        ForEach(Array(info.enumerated()), id: \.offset) { _, i in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(periodName(i["drivingPeriod"])).font(.headline)
                                    Spacer()
                                    Text(km(i["calculativeOdo"])).monospacedDigit()
                                }
                                HStack(spacing: 12) {
                                    Text("能耗 \(num(i["totalPwrCsp"]))")
                                    Text("回收 \(num(i["regenPwr"]))")
                                }.font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                if !detail.isEmpty {
                    Section("历史明细") {
                        ForEach(Array(detail.enumerated()), id: \.offset) { _, d in
                            HStack {
                                Text(shortDate(d["drivingDate"]))
                                Spacer()
                                Text(km(d["calculativeOdo"])).monospacedDigit()
                            }
                        }
                    }
                }
            } else {
                Section("驾驶统计") {
                    Text("本车当前周期无驾驶统计（接口返回空）。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("驾驶洞察")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        guard let account = vehicle.account else { return }
        raw = await account.fetchChinaDriveHistoryFor(vin: vehicle.vin, periodTarget: 1)
    }

    private func periodName(_ v: Any?) -> String {
        switch (v as? NSNumber)?.intValue {
        case 0: return "日"
        case 1: return "月"
        case 2: return "累计"
        default: return "周期"
        }
    }

    private func km(_ v: Any?) -> String {
        guard let d = (v as? NSNumber)?.doubleValue else { return "—" }
        return String(format: "%.1f km", d)
    }

    private func num(_ v: Any?) -> String {
        guard let d = (v as? NSNumber)?.doubleValue else { return "—" }
        return String(format: "%.1f", d)
    }

    private func shortDate(_ v: Any?) -> String {
        guard let s = v as? String, s.count >= 8 else { return "—" }
        let y = s.prefix(4), m = s.dropFirst(4).prefix(2), d = s.dropFirst(6).prefix(2)
        return "\(y)-\(m)-\(d)"
    }
}
