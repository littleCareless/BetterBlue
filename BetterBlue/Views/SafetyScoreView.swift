import BetterBlueKit
import SwiftUI

struct SafetyScoreView: View {
    let vehicle: BBVehicle
    @State private var scoreDate: Date?
    @State private var historyDate: Date?
    @State private var restored = false
    @State private var score: KiaNccwService.DrivingScore?
    @State private var history: [KiaNccwService.Month] = []
    @State private var scoreError: String?
    @State private var historyError: String?
    @State private var loading = false
    @State private var metric: Metric = .distance
    @Environment(\.dynamicTypeSize) private var typeSize

    private enum Metric: String, CaseIterable {
        case distance = "行驶里程"
        case hours = "行驶时长"
        case braking = "急刹车"
        case acceleration = "急加速"
        case cornering = "急转弯"
        case risky = "危险驾驶"

        var unit: String {
            switch self {
            case .distance: "km"
            case .hours: "小时"
            default: ""
            }
        }

        func value(in month: KiaNccwService.Month) -> Double? {
            switch self {
            case .distance: month.distance
            case .hours: month.hours
            case .braking: month.hardBraking
            case .acceleration: month.hardAcceleration
            case .cornering: month.hardCornering
            case .risky: month.riskyDriving
            }
        }
    }

    private var samples: [DSComparisonChart.Sample] {
        history.compactMap { month in
            guard let value = metric.value(in: month), value.isFinite, value >= 0 else { return nil }
            return .init(id: month.id, label: ChinaDisplayTime.month(month.label), value: value)
        }
    }

    private var comparison: some View {
        let valid = samples
        return VStack(alignment: .leading, spacing: DSSpacing.sm) {
            Picker("统计指标", selection: $metric) {
                ForEach(Metric.allCases, id: \.self) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            .pickerStyle(.menu)
            .frame(minHeight: 44)
            .tint(DSColor.accent)
            if valid.count >= 2 {
                DSComparisonChart(samples: valid, unit: metric.unit.isEmpty ? metric.rawValue : metric.unit)
                    .id(metric)
            } else {
                Label("至少需要两个月的有效数据才能对比", systemImage: "chart.bar")
                    .font(.subheadline).foregroundStyle(DSColor.textSecondary)
            }
            if valid.count < history.count {
                Text("有 \(history.count - valid.count) 个月的\(metric.rawValue)缺失或异常，未计入对比。")
                    .font(.footnote).foregroundStyle(DSColor.textSecondary)
            }
        }
        .padding(.vertical, DSSpacing.xs)
    }

    private func scoreHeader(_ report: KiaNccwService.DrivingScore) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            Label(report.reportMonth.map(ChinaDisplayTime.month) ?? "评分", systemImage: "shield.checkered")
                .font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let score = report.score, score.isFinite, score >= 0 {
                Text(format(score))
                    .font(.system(.largeTitle, design: .rounded, weight: .bold))
                    .monospacedDigit().foregroundStyle(DSColor.accent)
            } else {
                Text("暂无评分").font(.subheadline).foregroundStyle(DSColor.textSecondary)
            }
        }
        .padding(.vertical, DSSpacing.xs)
        .accessibilityElement(children: .combine)
    }

    var body: some View {
        DSList {
            Section("安全驾驶评分") {
                queryStatus(date: scoreDate, error: scoreError)
                if let score {
                    scoreHeader(score)
                    DSInfoRow("用户百分位", value: format(score.userPercentile, suffix: "%"))
                    DSInfoRow("车辆百分位", value: format(score.vehiclePercentile, suffix: "%"))
                    DSInfoRow("参与统计人数", value: format(score.driverCount))
                    DSInfoRow("行驶时间", value: format(score.drivingHours, suffix: " 小时"))
                    DSInfoRow("行驶距离", value: format(score.distance, suffix: " km"))
                } else {
                    Label(scoreDate == nil ? "暂无本地评分，点右上角刷新获取。" : "上次查询未返回评分", systemImage: "shield.checkered")
                        .foregroundStyle(.secondary)
                }
            }
            Section("月度对比") {
                if history.count > 1 {
                    comparison
                } else {
                    Label("至少需要两个月的记录才能对比", systemImage: "chart.bar")
                        .foregroundStyle(DSColor.textSecondary)
                }
            }
            KiaPageReadings(vehicle, .score)
            Section("安全驾驶历史") {
                queryStatus(date: historyDate, error: historyError)
                if history.isEmpty {
                    Label(historyDate == nil ? "暂无本地驾驶记录" : "上次查询未返回驾驶记录", systemImage: "calendar")
                        .foregroundStyle(.secondary)
                }
                ForEach(history) { month in
                    DisclosureGroup {
                        DSInfoRow("行驶时间", value: format(month.hours, suffix: " 小时"))
                        DSInfoRow("行驶距离", value: format(month.distance, suffix: " km"))
                        DSInfoRow("急刹车", value: format(month.hardBraking))
                        DSInfoRow("急加速", value: format(month.hardAcceleration))
                        DSInfoRow("急转弯", value: format(month.hardCornering))
                        DSInfoRow("危险驾驶", value: format(month.riskyDriving))
                    } label: {
                        DSInfoRow(ChinaDisplayTime.month(month.label),
                                  value: metric.rawValue + " " + format(metric.value(in: month), suffix: metric.unit.isEmpty ? "" : " " + metric.unit),
                                  symbol: "calendar")
                    }
                }
            }
        }
        .navigationTitle("驾驶洞察")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if loading {
                    ProgressView().accessibilityLabel("正在查询驾驶洞察")
                } else {
                    Button("刷新驾驶洞察", systemImage: "arrow.clockwise") { Task { await load() } }
                }
            }
        }
        .onAppear {
            guard !restored else { return }
            restored = true
            let saved = vehicle.offlinePages.load("score", as: KiaNccwService.DrivingScore.self)
            let months = vehicle.offlinePages.load("history", as: [KiaNccwService.Month].self)
            score = saved?.value
            history = months?.value ?? []
            scoreDate = saved?.date
            historyDate = months?.date
        }
    }

    @ViewBuilder
    private func queryStatus(date: Date?, error: String?) -> some View {
        if let date {
            Text("查询时间 · " + ChinaDisplayTime.record(date)).font(.caption).foregroundStyle(.secondary)
        }
        if let error {
            Label(error, systemImage: "exclamationmark.triangle")
                .font(.footnote).foregroundStyle(DSColor.warning)
        }
    }

    private func format(_ value: Double?, suffix: String = "") -> String {
        guard let value, value.isFinite, value >= 0, suffix != "%" || value <= 100 else { return "—" }
        return value.formatted(.number.precision(.fractionLength(0...2))) + suffix
    }

    private func load() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        guard let account = vehicle.account else {
            scoreError = "账号未就绪"
            historyError = scoreError
            return
        }
        scoreError = nil
        historyError = nil
        do {
            if let result = try await account.nccwScore(vin: vehicle.vin) {
                score = result
                vehicle.offlinePages.save(result, as: "score")
                scoreDate = .now
            } else if score != nil {
                scoreError = "未返回新评分，已保留上次结果。"
            } else {
                scoreDate = .now
            }
        } catch is CancellationError {
            return
        } catch {
            scoreError = error.localizedDescription
        }
        do {
            try Task.checkCancellation()
            let months = try await account.nccwHistory(vin: vehicle.vin)
            guard !months.isEmpty || history.isEmpty else {
                historyError = "未返回新记录，已保留上次结果。"
                return
            }
            history = months
            vehicle.offlinePages.save(months, as: "history")
            historyDate = .now
        } catch is CancellationError {
            return
        } catch {
            historyError = error.localizedDescription
        }
    }
}
