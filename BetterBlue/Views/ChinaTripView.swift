//
//  ChinaTripView.swift
//  行程历史（中国区 tripinfo + drvhistory）
//

import BetterBlueKit
import SwiftUI

struct ChinaTripView: View {
    let vehicle: BBVehicle
    @State private var raw: [String: Any] = [:]
    @State private var drive: [String: Any] = [:]
    @State private var loading = true
    @State private var mode = 0            // 0=按月 1=按日
    @State private var month = ""
    @State private var day = ""

    private var monthOptions: [String] {
        let f = DateFormatter(); f.dateFormat = "yyyyMM"
        return (0..<6).compactMap { Calendar.current.date(byAdding: .month, value: -$0, to: Date()) }
            .map { f.string(from: $0) }
    }
    private var dayOptions: [String] {
        let f = DateFormatter(); f.dateFormat = "yyyyMMdd"
        return (0..<7).compactMap { Calendar.current.date(byAdding: .day, value: -$0, to: Date()) }
            .map { f.string(from: $0) }
    }

    private var dayList: [[String: Any]] { (raw["dayTripList"] as? [[String: Any]]) ?? [] }
    private var monthDays: [[String: Any]] { (raw["tripDayList"] as? [[String: Any]]) ?? [] }
    private var hasAny: Bool {
        !dayList.isEmpty || !monthDays.isEmpty || raw["tripDist"] != nil
            || (drive["drivingInfo"] as? [[String: Any]])?.isEmpty == false
    }

    var body: some View {
        List {
            Section {
                Picker("范围", selection: $mode) {
                    Text("按月").tag(0); Text("按日").tag(1)
                }.pickerStyle(.segmented)
                if mode == 0 {
                    Picker("月份", selection: $month) {
                        ForEach(monthOptions, id: \.self) { Text($0).tag($0) }
                    }
                } else {
                    Picker("日期", selection: $day) {
                        ForEach(dayOptions, id: \.self) { Text($0).tag($0) }
                    }
                }
            }

            if loading {
                Section { HStack { Spacer(); ProgressView(); Spacer() } }
            } else if mode == 0, !monthDays.isEmpty {
                Section("每日汇总") {
                    ForEach(Array(monthDays.enumerated()), id: \.offset) { _, d in
                        HStack {
                            Text(str(d["tripDayInMonth"]))
                            Spacer()
                            Text("\(int(d["tripCntDay"])) 次")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } else if mode == 1, !dayList.isEmpty {
                Section("行程") {
                    ForEach(Array(dayList.enumerated()), id: \.offset) { _, d in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(str(d["tripDay"])).font(.headline)
                                Spacer()
                                Text(km(d["tripDist"])).monospacedDigit()
                            }
                            HStack(spacing: 12) {
                                Text("行驶 \(dur(d["tripDrvTime"]))")
                                Text("平均 \(speed(d["tripAvgSpeed"]))")
                                Text("最高 \(speed(d["tripMaxSpeed"]))")
                            }.font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            } else if !hasAny {
                Section {
                    Text("暂无行程数据").foregroundStyle(.secondary)
                } footer: {
                    Text("车辆需上报行程后才会显示；汽油车型的行程上报依赖车机联网。")
                }
            }

            if let info = drive["drivingInfo"] as? [[String: Any]], !info.isEmpty {
                Section("驾驶周期") {
                    ForEach(Array(info.enumerated()), id: \.offset) { _, i in
                        HStack {
                            Text(periodName(i["drivingPeriod"]))
                            Spacer()
                            Text(km(i["calculativeOdo"])).monospacedDigit()
                        }
                    }
                }
            }
        }
        .navigationTitle("行程历史")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .onChange(of: mode) { _, _ in Task { await load() } }
        .onChange(of: month) { _, _ in Task { await load() } }
        .onChange(of: day) { _, _ in Task { await load() } }
    }

    private func str(_ v: Any?) -> String { (v as? String) ?? "—" }
    private func int(_ v: Any?) -> Int { (v as? Int) ?? (v as? NSNumber)?.intValue ?? 0 }
    private func dbl(_ v: Any?) -> Double { (v as? Double) ?? (v as? NSNumber)?.doubleValue ?? 0 }
    private func km(_ v: Any?) -> String { String(format: "%.1f km", dbl(v)) }
    private func speed(_ v: Any?) -> String { String(format: "%.0f km/h", dbl(v)) }
    private func dur(_ v: Any?) -> String {
        let m = Int(dbl(v) / 60000)
        return m >= 60 ? "\(m/60) 小时 \(m%60) 分" : "\(m) 分钟"
    }
    private func periodName(_ v: Any?) -> String {
        switch int(v) { case 1: return "今日"; case 0: return "本月"; default: return "周期 \(int(v))" }
    }

    private func load() async {
        loading = true
        guard let account = vehicle.account else { loading = false; return }
        let m = month.isEmpty ? (monthOptions.first ?? "") : month
        let d = day.isEmpty ? (dayOptions.first ?? "") : day
        raw = await account.fetchChinaTripsRawFor(vin: vehicle.vin, periodType: mode, month: m, day: d)
        drive = await account.fetchChinaDriveHistoryFor(vin: vehicle.vin, periodTarget: 1)
        loading = false
    }
}
