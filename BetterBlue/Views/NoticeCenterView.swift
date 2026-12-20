//
//  NoticeCenterView.swift
//  通知中心 / 官方公告（原生，只读）
//
//  数据来源：/api/v1/ispa/app/noticeList、/api/v1/ispa/app/noticeUrgentRecent
//  约束：只展示接口真实返回；解析不出字段时明确提示，不编造标题/正文。
//

import BetterBlueKit
import SwiftUI

struct NoticeCenterView: View {
    let vehicle: BBVehicle

    @State private var lastRead: Date?
    @State private var normal: [KiaNoticeItem] = []
    @State private var urgent: [KiaNoticeItem] = []
    @State private var loading = true
    @State private var errorText: String?
    @State private var rawBytesNormal = 0
    @State private var rawBytesUrgent = 0

    var body: some View {
        DSList {
            if let lastRead { Text("上次查询 · " + ChinaDisplayTime.record(lastRead)).font(.caption).foregroundStyle(.secondary) }
            if let errorText {
                Section {
                    Label(errorText, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(DSColor.warning)
                }
            }

            if !urgent.isEmpty {
                Section("紧急公告") {
                    ForEach(urgent) { item in row(item) }
                }
            }

            Section("公告") {
                if normal.isEmpty && !loading {
                    Text(emptyReason)
                        .font(.footnote)
                        .foregroundStyle(DSColor.textSecondary)
                }
                ForEach(normal) { item in row(item) }
            }
            KiaPageReadings(vehicle, .notices)
        }
        .navigationTitle("通知中心")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .overlay { if loading { ProgressView() } }
        .manualCloudRead("通知中心", restore: {
            guard let saved = vehicle.offlinePages.load("notices", as: [KiaNoticeItem].self) else { return false }
            normal = saved.value.filter { !$0.isUrgent }
            urgent = saved.value.filter { $0.isUrgent }
            lastRead = saved.date
            loading = false
            return true
        }) { await load() }
    }

    private var emptyReason: String {
        lastRead != nil ? "暂无普通公告" : "暂无可显示的公告，下拉可重新获取。"
    }

    private func row(_ item: KiaNoticeItem) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                if item.isUrgent {
                    Text("紧急").font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(DSColor.warning.opacity(0.15), in: Capsule())
                        .foregroundStyle(DSColor.warning)
                }
                Text(item.title ?? "公告")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(item.title == nil ? DSColor.textTertiary : DSColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let b = item.body {
                Text(b).font(.subheadline).foregroundStyle(DSColor.textSecondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 6) {
                if let d = item.dateText {
                    Text(KiaPageDetails.date(d) ?? d).font(.system(size: 11)).foregroundStyle(DSColor.textTertiary)
                }
                if let c = item.category {
                    Text(c).font(.system(size: 10)).foregroundStyle(DSColor.textTertiary)
                }
                if !item.hasKnownFields {
                    Text("字段未识别").font(.system(size: 10)).foregroundStyle(DSColor.warning)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private func load() async {
        loading = true
        defer { loading = false }
        errorText = nil
        guard let account = vehicle.account else {
            errorText = "无账号上下文"
            return
        }

        guard let context = vehicle.modelContext else { errorText = "车辆未就绪"; return }
        do { try await account.initialize(modelContext: context) }
        catch { errorText = "登录会话不可用"; return }
        let n = await account.diagNoticeList(vin: vehicle.vin)
        let u = await account.diagUrgentNotice(vin: vehicle.vin)
        rawBytesNormal = (try? JSONSerialization.data(withJSONObject: n))?.count ?? 0
        rawBytesUrgent = (try? JSONSerialization.data(withJSONObject: u))?.count ?? 0

        guard !n.isEmpty || !u.isEmpty else { errorText = "未能更新公告"; return }
        if !n.isEmpty { normal = NoticeProvider.parse(n, urgent: false) }
        if !u.isEmpty { urgent = NoticeProvider.parse(u, urgent: true) }
        if n.isEmpty || u.isEmpty { errorText = "部分公告未能更新" }
        if !normal.isEmpty || !urgent.isEmpty {
            vehicle.offlinePages.save(normal + urgent, as: "notices")
            lastRead = .now
        }

        if normal.isEmpty && urgent.isEmpty && rawBytesNormal + rawBytesUrgent == 0 {
            errorText = "两个公告接口均无返回（可能未登录或服务未开通）"
        }
    }
}
