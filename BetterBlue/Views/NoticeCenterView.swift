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
    @State private var restored = false

    var body: some View {
        DSList {
            Section { sourceRow }

            if !urgent.isEmpty {
                Section {
                    ForEach(Array(urgent.enumerated()), id: \.offset) { _, item in row(item) }
                } header: {
                    Label("紧急公告", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(DSColor.warning)
                }
            }

            if !normal.isEmpty {
                Section("普通公告") {
                    ForEach(Array(normal.enumerated()), id: \.offset) { _, item in row(item) }
                }
            } else if !loading, errorText == nil, urgent.isEmpty {
                Section {
                    Label("暂无可显示的公告", systemImage: "tray")
                        .dsText(.subheadline, color: DSColor.textSecondary)
                }
            }
            KiaPageReadings(vehicle, .notices)
        }
        .navigationTitle("通知中心")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .manualCloudRead("通知中心", restore: {
            guard let saved = vehicle.offlinePages.load("notices", as: [KiaNoticeItem].self) else { return false }
            normal = saved.value.filter { !$0.isUrgent }
            urgent = saved.value.filter { $0.isUrgent }
            lastRead = saved.date
            restored = true
            loading = false
            return true
        }) { await load() }
    }

    private var sourceRow: some View {
        VStack(alignment: .leading, spacing: DSSpacing.xs) {
            Label("起亚官方公告", systemImage: "megaphone")
                .dsText(DSTypography.headline)
                .accessibilityAddTraits(.isHeader)
            if loading {
                ProgressView("正在查询公告…")
                    .font(.subheadline)
            } else if let errorText {
                Label(errorText, systemImage: "exclamationmark.triangle")
                    .dsText(.subheadline, color: DSColor.warning)
            }
            if let lastRead {
                Text((restored ? "本地保存时间 · " : "上次查询 · ") + ChinaDisplayTime.record(lastRead))
                    .dsText(DSTypography.caption, color: DSColor.textSecondary)
            }
            if !loading {
                Text("下拉可重新查询普通公告和紧急公告。")
                    .dsText(DSTypography.caption, color: DSColor.textSecondary)
            }
        }
        .padding(.vertical, DSSpacing.xs)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ item: KiaNoticeItem) -> some View {
        let title = item.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let body = item.body?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let date = item.dateText.map { KiaPageDetails.date($0) ?? $0 }
        let details = [date, item.category].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: DSSpacing.xs) {
            if !title.isEmpty {
                Text(title)
                    .dsText(.body.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
            }
            if !body.isEmpty {
                Text(body)
                    .dsText(.body)
                    .lineSpacing(3)
            }
            if title.isEmpty && body.isEmpty {
                Label("未能识别这条公告的标题和正文", systemImage: "questionmark.circle")
                    .dsText(.subheadline, color: DSColor.warning)
            }
            if !details.isEmpty {
                Text(details).dsText(DSTypography.caption, color: DSColor.textSecondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, DSSpacing.xs)
        .textSelection(.enabled)
    }

    private func updateFailed(_ reason: String) {
        errorText = normal.isEmpty && urgent.isEmpty ? reason : reason + "仍显示上次的公告。"
    }

    private func load() async {
        loading = true
        defer { loading = false }
        errorText = nil
        guard let account = vehicle.account else {
            updateFailed("账号未就绪，请检查登录状态。")
            return
        }

        guard let context = vehicle.modelContext else { updateFailed("车辆信息尚未就绪。"); return }
        do { try await account.initialize(modelContext: context) }
        catch { updateFailed("无法使用当前登录会话，请检查账号。"); return }
        let n = await account.diagNoticeList(vin: vehicle.vin)
        let u = await account.diagUrgentNotice(vin: vehicle.vin)
        guard !n.isEmpty || !u.isEmpty else { updateFailed("未能获取公告。"); return }
        if !n.isEmpty { normal = NoticeProvider.parse(n, urgent: false) }
        if !u.isEmpty { urgent = NoticeProvider.parse(u, urgent: true) }
        if n.isEmpty {
            errorText = normal.isEmpty ? "普通公告未能更新。" : "普通公告未能更新，仍显示上次的普通公告。"
            if urgent.isEmpty { errorText?.append("本次没有可显示的紧急公告。") }
        } else if u.isEmpty {
            errorText = urgent.isEmpty ? "紧急公告未能更新。" : "紧急公告未能更新，仍显示上次的紧急公告。"
            if normal.isEmpty { errorText?.append("本次没有可显示的普通公告。") }
        }
        restored = false
        lastRead = .now
        if !normal.isEmpty || !urgent.isEmpty {
            vehicle.offlinePages.save(normal + urgent, as: "notices")
        }
    }
}
