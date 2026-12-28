//
//  WatchVehicleView.swift
//  BetterBlueWatch Watch App
//
//  Created by Mark Schmidt on 8/29/25.
//

import BetterBlueKit
import SwiftData
import SwiftUI

struct WatchVehicleView: View {
    let vehicle: BBVehicle
    @Query private var allVehicles: [BBVehicle]

    private var currentVehicle: BBVehicle? {
        guard vehicle.isLive, !vehicle.isHidden, let account = vehicle.account,
              !account.isDeleted, account.modelContext === vehicle.modelContext,
              account.id == vehicle.accountId else { return nil }
        return allVehicles.first {
            $0.isLive && $0.id == vehicle.id && $0.accountId == vehicle.accountId
                && $0.account === account && $0 === vehicle
        }
    }

    var body: some View {
        if let currentVehicle, let account = currentVehicle.account {
            let identity = WatchVehicleIdentity(currentVehicle, account)
            WatchVehiclePage(currentVehicle: currentVehicle, account: account, identity: identity)
                .id(identity)
        } else {
            Text("车辆或账号不可用，请重新选择车辆。")
        }
    }
}

/// In-memory only. SwiftData can change the same model instance while a
/// confirmation is open or a request is suspended.
private struct WatchVehicleIdentity: Hashable {
    let vehicleId: UUID
    let accountId: UUID
    let manualRefresh: Bool
    private let vin: String
    private let registration: String
    private let login: String
    private let simulated: Bool
    private let vehicleRow: ObjectIdentifier
    private let accountRow: ObjectIdentifier

    @MainActor
    init(_ vehicle: BBVehicle, _ account: BBAccount) {
        vehicleId = vehicle.id
        accountId = account.id
        vehicleRow = ObjectIdentifier(vehicle)
        accountRow = ObjectIdentifier(account)
        vin = vehicle.vin
        registration = vehicle.regId
        simulated = account.isSimulatedAccount
        manualRefresh = account.requiresChinaManualRefresh
        // The old Web login is repaired in place on the first explicit read.
        login = manualRefresh
            ? BBAccount.loginKey(brand: .kia, region: .china, username: account.username)
            : account.loginKey
    }
}

/// All carousel pages share one journal. A second page must see an in-flight
/// command or receipt check even when the original page has disappeared.
@MainActor @Observable
private final class WatchJournalSession {
    enum Activity { case sending, querying }
    static let shared = WatchJournalSession()
    let store = WatchCommandJournalStore.defaultStore()
    var activity: Activity?
    private(set) var pending: WatchCommandRecord?
    private(set) var problem: String?

    var blocksCommands: Bool { pending != nil || problem != nil || activity != nil }

    func requirePending(_ expected: WatchCommandRecord) throws {
        guard pending == expected, try store.pendingRecord() == expected else { throw CancellationError() }
    }

    func reload(prune: Bool = false) {
        do {
            if prune { try store.prune() }
            pending = try store.pendingRecord()
            problem = nil
        } catch {
            pending = nil
            problem = error.localizedDescription
        }
    }
}

private struct WatchVehiclePage: View {
    let currentVehicle: BBVehicle
    let account: BBAccount
    let identity: WatchVehicleIdentity
    @Environment(\.scenePhase) private var scenePhase
    @State private var appSettings = AppSettings.shared
    @State private var isVisible = false
    @State private var isRefreshing = false
    @State private var refreshNote: String?
    @State private var resultNote: String?
    @State private var showingSettings = false
    /// Single error-sheet anchor for the whole vehicle page. Both
    /// refresh failures (here) and action failures (forwarded from
    /// child WatchVehicleButtons) write here, but only when it's
    /// currently nil — so a new failure can never replace a sheet that
    /// is already presenting.
    @State private var lastError: WatchActionError?
    private let journal = WatchJournalSession.shared
    @State private var journalQueryMessage: String?
    @State private var clearCandidate: WatchCommandRecord?
    @Environment(\.modelContext) private var modelContext

    private var isCurrent: Bool {
        currentVehicle.isLive && !currentVehicle.isHidden && currentVehicle.modelContext === modelContext
            && !account.isDeleted && account.modelContext === modelContext
            && currentVehicle.account === account && currentVehicle.accountId == account.id
            && WatchVehicleIdentity(currentVehicle, account) == identity
    }

    private func checkTarget() throws {
        try Task.checkCancellation()
        guard isVisible, isCurrent else { throw CancellationError() }
    }

    private var readings: WatchReadings {
        WatchReadings(currentVehicle, unit: appSettings.preferredDistanceUnit)
    }

    private var latestLock: String {
        switch currentVehicle.lockStatus {
        case .locked: "已上锁"
        case .unlocked: "未上锁"
        default: "锁态未知"
        }
    }

    private var latestClimate: String {
        currentVehicle.reportedAirOn.map { $0 ? "空调已开" : "空调已关" } ?? "空调未知"
    }

    private func vehicleHeader(at date: Date) -> some View {
        let snapshot = readings
        let warning = snapshot.presence(at: date).watchWarning
        let fuel = snapshot.fuel.map { "\(Int($0.rounded()))%" } ?? "—"
        let updated = snapshot.reportedAt.map { ChinaDisplayTime.compact($0, now: date) }
        return Button {
            Task { await refreshStatus() }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(currentVehicle.displayName).font(.headline)
                        .lineLimit(1).minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                    if isRefreshing {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise").font(.body.weight(.medium))
                    }
                }
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(snapshot.range ?? "续航未知")
                        .font(.system(.title3, design: .rounded, weight: .semibold))
                    Spacer(minLength: 0)
                    Label(fuel, systemImage: "fuelpump.fill").font(.caption)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.78)
                .monospacedDigit()
                if let value = snapshot.fuel {
                    ProgressView(value: value, total: 100)
                        .progressViewStyle(.linear)
                        .tint(warning != nil ? Color.secondary : (value <= 15 ? .orange : .green))
                }
                if let warning {
                    Label(warning, systemImage: "clock.badge.exclamationmark")
                        .font(.caption.weight(.semibold))
                }
                if let updated {
                    Text("上报 " + updated).font(.caption2).foregroundStyle(.secondary)
                }
                if isRefreshing || refreshNote != nil {
                    Text(isRefreshing ? "正在读取车况…" : refreshNote ?? "")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isRefreshing)
        .accessibilityLabel("\(currentVehicle.displayName)，刷新车况")
        .accessibilityValue([warning, updated, "续航" + (snapshot.range ?? "未知"),
                             "油量" + (snapshot.fuel == nil ? "未知" : fuel), isRefreshing ? "读取中" : refreshNote]
            .compactMap { $0 }.joined(separator: "，"))
    }

    private var isLocked: Bool {
        currentVehicle.lockStatus == .locked
    }

    private var isClimateRunning: Bool {
        currentVehicle.reportedAirOn == true
    }

    // The primary icon and verb name the request. The second line is the
    // last report, never an optimistic result of tapping the button.
    private var lockAction: MainVehicleAction {
        MainVehicleAction(
            action: { statusUpdater in
                try await performLockAction(shouldLock: true, statusUpdater: statusUpdater)
            },
            icon: Image(systemName: "lock.fill"),
            label: "上锁",
            inProgressLabel: "上锁处理中",
            completedText: "上锁",
            color: .primary,
            stateLabel: latestLock
        )
    }

    private var unlockAction: MainVehicleAction {
        MainVehicleAction(
            action: { statusUpdater in
                try await performLockAction(shouldLock: false, statusUpdater: statusUpdater)
            },
            icon: Image(systemName: "lock.open.fill"),
            label: "解锁",
            inProgressLabel: "解锁处理中",
            completedText: "解锁",
            color: .primary,
            stateLabel: latestLock
        )
    }

    private var startClimateAction: MainVehicleAction {
        MainVehicleAction(
            action: { statusUpdater in
                try await performClimateAction(shouldStart: true, statusUpdater: statusUpdater)
            },
            icon: Image(systemName: "engine.combustion"),
            label: "远程启动",
            inProgressLabel: "远程启动处理中",
            completedText: "远程启动",
            color: .primary,
            stateLabel: latestClimate
        )
    }

    private var stopClimateAction: MainVehicleAction {
        MainVehicleAction(
            action: { statusUpdater in
                try await performClimateAction(shouldStart: false, statusUpdater: statusUpdater)
            },
            icon: Image(systemName: "poweroff"),
            label: "停止远程启动",
            inProgressLabel: "停止远程启动处理中",
            completedText: "停止远程启动",
            color: .primary,
            stateLabel: latestClimate
        )
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                TimelineView(.everyMinute) { context in
                    vehicleHeader(at: context.date)
                }

                if let resultNote, journal.pending == nil {
                    Label(resultNote, systemImage: "doc.text")
                        .font(.caption)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                        .background(.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                        .accessibilityElement(children: .combine)
                }

                if let pending = journal.pending {
                    VStack(alignment: .leading, spacing: 6) {
                        Label(pending.receiptId == nil ? "结果未确认" : "等待车辆确认",
                              systemImage: "clock")
                            .font(.caption.weight(.semibold))
                        if !canManage(pending) {
                            Text("其他账号或车辆有未确认指令，请切回原账号和车辆核对。")
                        } else {
                            Text("\(pending.vehicleName) · \(pending.action)")
                            Text("车架号尾号 \(pending.vinSuffix)").foregroundStyle(.secondary)
                            if journal.activity == .sending {
                                Text(pending.receiptId == nil ? "正在处理请求…" : "服务已受理，等待回执。")
                            } else if journal.activity == .querying {
                                Text("正在查询原回执…")
                            } else {
                                Text(journalQueryMessage ?? journalPrompt(for: pending))
                                if receiptForQuery(pending) != nil {
                                    Button("查询原回执") {
                                        Task { await queryJournalReceipt(pending) }
                                    }
                                }
                                Button("核对后清除记录") { clearCandidate = pending }
                            }
                        }
                    }
                    .font(.caption)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(Color.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))
                } else if let journalBlockedMessage = journal.problem {
                    Label(journalBlockedMessage, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundColor(.orange)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                        .background(Color.orange.opacity(0.15))
                        .cornerRadius(12)
                }

                // Context-sensitive action buttons
                VStack(spacing: 8) {
                    // Lock/Unlock button (context-sensitive)
                    WatchVehicleButton(
                        currentAction: isLocked ? unlockAction : lockAction,
                        allActions: [lockAction, unlockAction],
                        menuLabel: "车门锁",
                        readings: readings,
                        sharedError: $lastError,
                        resultNote: $resultNote,
                        commandsBlocked: journal.blocksCommands,
                        confirmationDetail: { confirmationDetail(for: $0) }
                    )

                    // Climate button (context-sensitive)
                    WatchVehicleButton(
                        currentAction: isClimateRunning ? stopClimateAction : startClimateAction,
                        allActions: [startClimateAction, stopClimateAction],
                        menuLabel: "远程启动与停止",
                        readings: readings,
                        sharedError: $lastError,
                        resultNote: $resultNote,
                        commandsBlocked: journal.blocksCommands,
                        confirmationDetail: { confirmationDetail(for: $0) }
                    )

                }

                Text("长按按钮可选择其他操作")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button {
                    showingSettings = true
                } label: {
                    Label("车辆设置", systemImage: "gearshape")
                        .font(.caption)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            .padding(.horizontal, 5)
            .padding(.vertical, 6)
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase != .inactive { KiaVehicleHTTP.shared.setBackground(phase == .background) }
        }
        .confirmationDialog("清除未确认记录？", isPresented: Binding(
            get: { clearCandidate != nil },
            set: { if !$0 { clearCandidate = nil } }
        ), titleVisibility: .visible, presenting: clearCandidate) { candidate in
            Button("已核对车辆状态，清除", role: .destructive) {
                clearJournal(candidate)
            }
            Button("取消", role: .cancel) {}
        } message: { candidate in
            Text("请核对「\(candidate.vehicleName)」尾号 \(candidate.vinSuffix) 的「\(candidate.action)」结果。清除记录不会撤销指令。")
        }
        .onChange(of: journal.pending?.id) { _, id in
            if id != nil { resultNote = nil }
            journalQueryMessage = nil
            clearCandidate = nil
        }
        .onAppear {
            isVisible = true
            journal.reload(prune: true)
            guard isCurrent, currentVehicle.account?.requiresChinaManualRefresh == false,
                  account.regionEnum != .china else { return }
            // Auto-refresh if data is older than 5 minutes
            if let lastUpdated = currentVehicle.lastUpdated,
               lastUpdated < Date().addingTimeInterval(-300) {
                Task {
                    await refreshStatus(reason: .homePageVisible)
                }
            }
        }
        .onDisappear { isVisible = false }
        .sheet(isPresented: $showingSettings) {
            WatchVehicleSettingsView(vehicle: currentVehicle)
        }
        // One shared error sheet for refresh + every action button on
        // this page. `item:` form means the sheet only mounts when an
        // error exists; dismissing nils it out, freeing the slot for
        // the next failure.
        .sheet(item: $lastError) { actionError in
            WatchErrorSheet(error: actionError) {
                lastError = nil
            }
        }
    }

    @MainActor
    private func refreshStatus(reason: VehicleRefreshCoordinator.Reason? = nil) async {
        // Only a direct tap may use the Watch's one-shot China snapshot.
        guard isVisible, isCurrent, !isRefreshing,
              reason == nil || (!account.requiresChinaManualRefresh && account.regionEnum != .china) else { return }

        refreshNote = nil
        let previousReport = readings.reportedAt
        isRefreshing = true
        defer { isRefreshing = false }

        do {
            try checkTarget()
            let status = try await account.fetchVehicleStatus(
                for: currentVehicle,
                modelContext: modelContext,
                cached: identity.manualRefresh, bypassLocalCache: true,
                singleAttempt: identity.manualRefresh, reason: reason
            )
            try checkTarget()
            currentVehicle.applyFetchedStatus(status)
            if let report = readings.reportedAt {
                refreshNote = report == previousReport ? "暂无新上报" : "已读取车况"
            } else {
                refreshNote = "未获取到上报时间"
            }
            // Push the fresh battery/range to the watch-face complication.
            // Saves first — the complication reads the store from disk.
            WatchComplicationReloader.saveAndReload(modelContext)

        } catch is CancellationError {
            return
        } catch {
            guard isCurrent, isVisible else { return }
            BBLogger.warning(.app, "WatchVehicle: failed to refresh status: \(error)")
            // Don't stomp on an already-visible error sheet — the user
            // is still reading the previous failure.
            if lastError == nil {
                lastError = WatchActionError(action: "刷新车况", error: error)
            }
        }
    }

    private func confirmationDetail(for action: MainVehicleAction) -> String {
        var detail = "\(currentVehicle.displayName)（车架号尾号 \(currentVehicle.vin.suffix(6))）\n\(action.label)"
        if let warning = readings.presence(at: .now).watchWarning {
            detail += "\n\(warning)，请先核对实际车况。"
        }
        if action.label == startClimateAction.label {
            detail += "\n将按当前场景或默认设置远程启动发动机。请确认车辆在室外通风处，车内无人及宠物。"
        }
        return detail
    }

    private func canManage(_ pending: WatchCommandRecord) -> Bool {
        guard isCurrent, pending.canClear(accountId: identity.accountId, vehicleId: identity.vehicleId)
        else { return false }
        guard pending.hasOwner else { return true }
        return pending.vinSuffix == String(currentVehicle.vin.suffix(6))
            && (pending.receiptId == nil || !account.isSimulatedAccount)
    }

    private func receiptForQuery(_ pending: WatchCommandRecord) -> String? {
        // The account service resolves a VIN within its own vehicle list.
        // Reject ambiguous rows even when the selected local UUIDs match.
        guard canManage(pending), !account.isSimulatedAccount, !currentVehicle.regId.isEmpty,
              !account.safeVehicles.contains(where: {
                  $0 !== currentVehicle && $0.isLive && $0.vin == currentVehicle.vin
              }) else { return nil }
        return pending.receiptForQuery(accountId: identity.accountId, vehicleId: identity.vehicleId,
                                       canUseChinaServices: account.canUseChinaServices)
    }

    private func journalPrompt(for pending: WatchCommandRecord) -> String {
        if !pending.hasOwner {
            return "旧记录缺少账号或车辆信息，无法查询。请核对原车状态后手动清除，勿重复发送。"
        }
        if pending.receiptId == nil {
            return "缺少回执，请核对车辆，勿重复发送。"
        }
        if receiptForQuery(pending) == nil {
            return "当前账号或车辆无法查询此回执，请核对原车状态。"
        }
        return "请查询原回执，勿重复发送。"
    }

    private func clearJournal(_ candidate: WatchCommandRecord) {
        guard isVisible, canManage(candidate), journal.activity == nil, journal.pending == candidate else { return }
        defer { journal.reload() }
        do {
            let cleared = try journal.store.clearPending(
                candidate, accountId: identity.accountId, vehicleId: identity.vehicleId
            )
            journalQueryMessage = cleared ? nil : "记录已变化，请重新核对。"
            if cleared { resultNote = nil }
        } catch {
            journalQueryMessage = "未能清除记录，请稍后重试。"
        }
    }

    /// One explicit read after an interrupted command. Do not join or restart
    /// the original command's bounded wait.
    private func queryJournalReceipt(_ pending: WatchCommandRecord) async {
        guard isVisible, journal.activity == nil, journal.pending == pending,
              receiptForQuery(pending) != nil else { return }
        journal.activity = .querying
        defer {
            journal.activity = nil
            journal.reload()
        }
        do {
            let status = try await readReceipt(pending)
            switch status {
            case .success, .fail:
                try journal.store.finish(id: pending.id, state: status == .success ? .succeeded : .failed)
                let outcome = status == .success ? "回执已确认" : "回执显示失败"
                resultNote = "\(pending.vehicleName) · \(pending.action)\(outcome)"
                journalQueryMessage = nil
            case .pending, .timeout:
                journalQueryMessage = "车辆尚未回报结果，请稍后再查询原回执。"
            }
        } catch is CancellationError {
            return
        } catch {
            guard isCurrent, isVisible else { return }
            journalQueryMessage = "查询失败：\(error.localizedDescription)"
        }
    }

    /// The manual read and the original wait must enforce the same ownership
    /// checks on both sides of the network suspension.
    private func readReceipt(_ pending: WatchCommandRecord) async throws -> KiaChinaAPIClient.ActionStatus {
        try checkTarget()
        try journal.requirePending(pending)
        guard let receipt = receiptForQuery(pending) else { throw CancellationError() }
        let status = try await account.pollChinaCommandReceipt(
            receipt, vehicle: currentVehicle, modelContext: modelContext
        )
        try checkTarget()
        try journal.requirePending(pending)
        guard receiptForQuery(pending) == receipt else { throw CancellationError() }
        return status
    }

    /// Persist before submission. An interrupted send, missing receipt, or
    /// inconclusive check after submission must leave the original record open.
    private func runJournaled(
        title: String,
        statusUpdater: @escaping @Sendable (String) -> Void,
        condition: @escaping @Sendable (VehicleStatus) -> Bool,
        operation: @MainActor (
            @escaping @MainActor () throws -> Void,
            @escaping @MainActor (String) -> Void
        ) async throws -> Void
    ) async throws {
        try checkTarget()
        guard !journal.blocksCommands else { throw CancellationError() }
        journal.activity = .sending
        defer {
            journal.activity = nil
            journal.reload()
        }
        let begun = try journal.store.begin(WatchCommandRecord(
            action: title, vehicleName: currentVehicle.displayName, vinSuffix: currentVehicle.vin,
            accountId: identity.accountId, vehicleId: identity.vehicleId
        ))
        journal.reload()
        journalQueryMessage = nil
        var passedPreflight = false
        var receiptError: Error?
        do {
            try await operation({
                // BBAccount checks this again after authentication and before
                // each actual submission, including its own session recovery.
                try checkTarget()
                guard !identity.manualRefresh || account.canUseChinaServices || account.isSimulatedAccount
                else { throw CancellationError() }
                try journal.requirePending(begun)
                passedPreflight = true
            }, { receipt in
                do {
                    // Preserve an already-issued receipt on the original record
                    // even if the page disappeared during submission.
                    guard isCurrent else { throw CancellationError() }
                    try journal.requirePending(begun)
                    try journal.store.attachReceipt(id: begun.id, receiptId: receipt)
                    journal.reload()
                } catch {
                    receiptError = error
                }
            })
        } catch {
            // No submission was possible before the first preflight returned.
            // Once it returned, even cancellation without a receipt is ambiguous.
            if !passedPreflight, isCurrent {
                try journal.requirePending(begun)
                try journal.store.finish(id: begun.id, state: .failed)
            }
            throw error
        }
        try checkTarget()
        if let receiptError { throw receiptError }
        guard let pending = journal.pending, pending.id == begun.id else { throw CancellationError() }
        if identity.manualRefresh {
            try await waitChinaReceipt(pending, statusUpdater: statusUpdater)
        } else {
            try await currentVehicle.waitForStatusChange(
                modelContext: modelContext, condition: condition, statusMessageUpdater: statusUpdater
            )
            try checkTarget()
            WatchComplicationReloader.saveAndReload(modelContext)
        }
        try checkTarget()
        try journal.requirePending(pending)
        try journal.store.finish(id: pending.id, state: .succeeded)
    }

    /// Keep the original bounded receipt cadence. No vehicle status read here.
    private func waitChinaReceipt(
        _ pending: WatchCommandRecord,
        statusUpdater: @escaping @Sendable (String) -> Void
    ) async throws {
        statusUpdater(account.chinaTransmissionMessage)
        guard receiptForQuery(pending) != nil else {
            throw APIError(
                message: "命令已受理但无法查询回执，请核对车辆状态。",
                errorType: .statusVerificationTimeout
            )
        }
        for _ in 0..<9 {
            try await Task.sleep(for: .seconds(5))
            let status = try await readReceipt(pending)
            switch status {
            case .success: return
            case .fail:
                try journal.store.finish(id: pending.id, state: .failed)
                throw APIError(message: "车辆执行失败，请核对车辆状态。")
            case .pending, .timeout: continue
            }
        }
        throw APIError(
            message: "命令已发送，车辆暂未确认。可稍后查询原回执。",
            errorType: .statusVerificationTimeout
        )
    }

    private func performLockAction(shouldLock: Bool, statusUpdater: @escaping @Sendable (String) -> Void) async throws {
        let target: VehicleStatus.LockStatus = shouldLock ? .locked : .unlocked
        try await runJournaled(
            title: shouldLock ? "锁车" : "解锁车门", statusUpdater: statusUpdater,
            condition: { $0.lockStatus == target }
        ) { preflight, onReceipt in
            try await account.sendCommand(
                for: currentVehicle, command: shouldLock ? .lock : .unlock, modelContext: modelContext,
                preflight: preflight, onReceipt: onReceipt
            )
        }
    }

    private func performClimateAction(shouldStart: Bool, statusUpdater: @escaping @Sendable (String) -> Void) async throws {
        try await runJournaled(
            title: shouldStart ? "远程启动" : "停止远程启动", statusUpdater: statusUpdater,
            condition: { $0.climateStatus.airControlOn == shouldStart }
        ) { preflight, onReceipt in
            if shouldStart {
                try await account.startClimate(
                    currentVehicle, modelContext: modelContext, preflight: preflight, onReceipt: onReceipt
                )
            } else {
                try await account.sendCommand(
                    for: currentVehicle, command: .stopClimate, modelContext: modelContext,
                    preflight: preflight, onReceipt: onReceipt
                )
            }
        }
    }

}

// Watch-specific vehicle button component using VehicleAction architecture
struct WatchVehicleButton: View {
    let currentAction: MainVehicleAction
    let allActions: [MainVehicleAction]
    let menuLabel: String
    let readings: WatchReadings
    /// Page-level error slot owned by `WatchVehicleView`. We only ever
    /// write to it when it's currently nil, so an existing sheet never
    /// gets blown away by a new failure.
    @Binding var sharedError: WatchActionError?
    @Binding var resultNote: String?
    /// A journaled command is unresolved (or the journal is
    /// corrupted): new commands are refused until it resolves.
    let commandsBlocked: Bool
    let confirmationDetail: (MainVehicleAction) -> String

    @State private var inProgressAction: MainVehicleAction?
    @State private var currentTask: Task<Void, Never>?
    @State private var showingMenu = false
    @State private var confirmingAction: MainVehicleAction?

    var body: some View {
        HStack(spacing: 7) {
            Group {
                if inProgressAction != nil {
                    ProgressView().controlSize(.small)
                } else {
                    currentAction.icon.font(.body)
                }
            }
            .frame(width: 22, height: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(inProgressAction?.inProgressLabel ?? currentAction.label)
                    .font(.body.weight(.medium))
                    .lineLimit(2).minimumScaleFactor(0.8)
                if inProgressAction != nil {
                    Text("轻点隐藏进度").font(.caption2).foregroundStyle(.secondary)
                } else {
                    TimelineView(.everyMinute) { context in
                        let warning = readings.presence(at: context.date).watchWarning
                        Text(warning ?? "上报 · \(currentAction.stateLabel)")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            Spacer(minLength: 0)
            Image(systemName: inProgressAction == nil ? "chevron.right" : "eye.slash")
                .font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 44)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.primary.opacity(0.095), in: RoundedRectangle(cornerRadius: 16))
        .contentShape(Rectangle())
        .opacity(commandsBlocked && inProgressAction == nil ? 0.55 : 1)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(inProgressAction != nil ? "隐藏进度，指令仍会继续" : "打开确认提示，长按可选择其他操作")
        .accessibilityAction { tap() }
        .accessibilityAction(named: Text("选择其他操作")) { showChoices() }
        .simultaneousGesture(TapGesture().onEnded { tap() })
        .simultaneousGesture(LongPressGesture(minimumDuration: 0.7).onEnded { _ in showChoices() })
        .confirmationDialog(menuLabel, isPresented: $showingMenu, titleVisibility: .visible) {
            ForEach(Array(allActions.enumerated()), id: \.offset) { _, action in
                Button(action.label) {
                    guard !commandsBlocked else { return }
                    Task {
                        try? await Task.sleep(for: .milliseconds(350))
                        confirmingAction = action
                    }
                }
            }
        }
        .confirmationDialog(
            "确认发送指令？",
            isPresented: Binding(
                get: { confirmingAction != nil },
                set: { if !$0 { confirmingAction = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("确认\(confirmingAction?.label ?? "发送")") {
                if let action = confirmingAction {
                    confirmingAction = nil
                    performAction(action)
                }
            }
            Button("取消", role: .cancel) {
                confirmingAction = nil
            }
        } message: {
            Text(confirmingAction.map(confirmationDetail) ?? "")
        }
    }

    private func tap() {
        if inProgressAction != nil {
            // Hide only the progress UI. The task and its journal keep running.
            inProgressAction = nil
        } else if currentTask == nil && !commandsBlocked && !showingMenu {
            confirmingAction = currentAction
        }
    }

    private func showChoices() {
        guard !commandsBlocked, currentTask == nil, inProgressAction == nil else { return }
        showingMenu = true
    }

    private func performAction(_ action: MainVehicleAction) {
        guard currentTask == nil, !commandsBlocked else { return }
        resultNote = nil
        inProgressAction = action
        currentTask = Task { @MainActor in
            defer {
                inProgressAction = nil
                currentTask = nil
            }
            do {
                try await action.action { _ in }
                resultNote = "\(action.label)已确认，车况以上报时间为准"
            } catch is CancellationError {
                return
            } catch {
                BBLogger.warning(.app, "WatchVehicleButton: action failed: \(error)")
                if let apiError = error as? APIError,
                   apiError.errorType == .statusVerificationTimeout {
                    resultNote = "\(action.label)尚未确认，请核对车辆，勿重复发送"
                    return
                }
                if sharedError == nil {
                    sharedError = WatchActionError(action: action.label, error: error)
                }
            }
        }
    }
}

#Preview {
    let schema = Schema([
        BBAccount.self,
        BBVehicle.self,
        BBHTTPLog.self,
        ClimatePreset.self
    ])
    let modelConfiguration = ModelConfiguration(isStoredInMemoryOnly: true)
    let container = try! ModelContainer(for: schema, configurations: [modelConfiguration])
    let sampleAccount = BBAccount(
        username: "watch-preview", password: "", refreshToken: "", pin: "", brand: .fake, region: .china
    )
    let sampleVehicle = BBVehicle(from: Vehicle(
        vin: "test",
        regId: "test",
        model: "凯酷",
        accountId: sampleAccount.id,
        fuelType: .gas,
        generation: 3,
        odometer: Distance(length: 25000, units: .miles),
        vehicleKey: nil,
    ), backgroundColorName: "lightBlue")

    container.mainContext.insert(sampleAccount)
    container.mainContext.insert(sampleVehicle)
    sampleVehicle.account = sampleAccount
    return WatchVehicleView(vehicle: sampleVehicle)
        .modelContainer(container)
}
