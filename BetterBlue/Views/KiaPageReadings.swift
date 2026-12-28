import BetterBlueKit
import SwiftData
import SwiftUI

/// Supplemental, read-only information in the page that owns it. Never requests cloud data.
struct KiaPageReadings: View {
    let account: UUID
    let registration: String
    let page: KiaPageDetails
    @Environment(\.modelContext) private var context
    @State private var snapshot: KiaPageDetails.Snapshot?
    @State private var revision = 0
    @State private var loadedKey: LoadKey?

    init(_ vehicle: BBVehicle, _ page: KiaPageDetails) {
        self.init(account: vehicle.accountId, page: page, registration: vehicle.regId)
    }

    init(account: UUID, page: KiaPageDetails, registration: String = "") {
        self.account = account
        self.registration = registration
        self.page = page
    }

    private struct LoadKey: Hashable {
        let account: UUID
        let registration: String
        let page: KiaPageDetails
        let revision: Int
    }

    var body: some View {
        let key = LoadKey(account: account, registration: registration, page: page, revision: revision)
        ZStack {
            Color.clear.frame(height: 0)
            if loadedKey == key, let snapshot {
                if page == .location || page == .weather {
                    readings(snapshot)
                } else {
                    DSCardSection(title: page.heading) { readings(snapshot) }
                }
            } else if page == .weather {
                if loadedKey == key {
                    Text(WeatherManager.shared.badgeText(account: account, registration: registration) ?? "暂无天气记录，请手动刷新首页。")
                        .font(.subheadline).foregroundStyle(.secondary)
                } else { ProgressView() }
            } else if page == .location {
                if loadedKey == key {
                    Text("暂无定位记录，点右上角刷新位置。").font(.subheadline).foregroundStyle(.secondary)
                } else { ProgressView() }
            }
        }
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .environment(\.defaultMinListRowHeight, 0)
        .privacySensitive()
        .task(id: key) {
            guard !BetterBlueApp.offlineReview else {
                snapshot = nil
                loadedKey = key
                return
            }
            let id = account
            let descriptor = FetchDescriptor<BBHTTPLog>(predicate: #Predicate { $0.log.accountId == id },
                sortBy: [SortDescriptor(\BBHTTPLog.log.timestamp, order: .reverse)])
            let logs = ((try? context.fetch(descriptor)) ?? []).compactMap { entry -> HTTPLog? in
                guard let path = URL(string: entry.log.url)?.path, page.matches(path) else { return nil }
                return entry.log
            }
            let result = await page.latest(account: account, registration: registration, logs: logs)
            guard !Task.isCancelled else { return }
            loadedKey = key
            snapshot = result
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-AuditPassiveReads") {
                NSLog("[K5Details] %@ %d", page.heading, result?.rows.count ?? 0)
            }
            #endif
        }
        .onReceive(NotificationCenter.default.publisher(for: KiaResponseFields.updated).receive(on: RunLoop.main)) { event in
            guard event.object as? UUID == account, let path = event.userInfo?["endpoint"] as? String,
                  page.matches(path) else { return }
            revision += 1
        }
    }

    private func readings(_ snapshot: KiaPageDetails.Snapshot) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // Unsupported equipment is grouped once at the end of vehicle management.
            let rows = snapshot.rows.filter { page != .registration || $0.value != "不支持" }
            ForEach(rows.indices, id: \.self) { index in
                let row = rows[index]
                DSInfoRow(row.title, value: row.value)
                if index < rows.count - 1 { Divider() }
            }
            if !rows.isEmpty { Divider() }
            DSInfoRow("记录时间", value: ChinaDisplayTime.record(snapshot.date))
        }
    }
}
