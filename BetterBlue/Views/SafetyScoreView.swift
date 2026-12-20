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
    @State private var showHours = false

    var body: some View {
        DSList {
            Section("安全驾驶评分") {
                queryStatus(date: scoreDate, error: scoreError)
                if let score {
                    HStack {
                        Label(score.reportMonth.map(ChinaDisplayTime.month) ?? "评分", systemImage: "shield.checkered")
                        Spacer()
                        Text(format(score.score))
                            .font(.system(.largeTitle, design: .rounded, weight: .bold))
                            .monospacedDigit()
                    }
                    .foregroundStyle(DSColor.accent)
                    .padding(.vertical, 6)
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
                    VStack {
                        Picker("统计指标", selection: $showHours) {
                            Text("行驶里程").tag(false)
                            Text("行驶时长").tag(true)
                        }.pickerStyle(.segmented)
                        DSComparisonChart(samples: history.compactMap { month in
                            guard let value = showHours ? month.hours : month.distance else { return nil }
                            return .init(id: month.id, label: ChinaDisplayTime.month(month.label), value: value)
                        }, unit: showHours ? "小时" : "km")
                    }
                    .padding(.vertical, 6)
                } else {
                    Label("至少需要两个月的记录才能对比", systemImage: "chart.bar")
                        .foregroundStyle(.secondary)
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
                    DisclosureGroup(ChinaDisplayTime.month(month.label)) {
                        DSInfoRow("行驶时间", value: format(month.hours, suffix: " 小时"))
                        DSInfoRow("行驶距离", value: format(month.distance, suffix: " km"))
                        DSInfoRow("急刹车", value: format(month.hardBraking))
                        DSInfoRow("急加速", value: format(month.hardAcceleration))
                        DSInfoRow("急转弯", value: format(month.hardCornering))
                        DSInfoRow("危险驾驶", value: format(month.riskyDriving))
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
                    ProgressView()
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
            Text(error).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func format(_ value: Double?, suffix: String = "") -> String {
        value.map { $0.formatted(.number.precision(.fractionLength(0...2))) + suffix } ?? "—"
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
