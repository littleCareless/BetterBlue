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
    @Environment(\.scenePhase) private var scenePhase
    @State private var appSettings = AppSettings.shared
    @State private var isRefreshing = false
    @State private var lastRefreshDate: Date?
    @State private var showingSettings = false
    /// Single error-sheet anchor for the whole vehicle page. Both
    /// refresh failures (here) and action failures (forwarded from
    /// child WatchVehicleButtons) write here, but only when it's
    /// currently nil — so a new failure can never replace a sheet that
    /// is already presenting.
    @State private var lastError: WatchActionError?
    /// Write-ahead command journal (Z2): a pending record blocks new
    /// commands until its original receipt is resolved, so killing
    /// the Watch app mid-command cannot duplicate the action.
    private static let journal = WatchCommandJournalStore.defaultStore()
    @State private var journalPending: WatchCommandRecord?
    @State private var journalActiveId: UUID?
    @State private var journalBlockedMessage: String?
    @State private var journalQueryMessage: String?
    @State private var showingJournalClear = false
    @Query private var allVehicles: [BBVehicle]
    @Environment(\.modelContext) private var modelContext

    // Get the latest background info for this vehicle from the query
    private var currentVehicle: BBVehicle {
        allVehicles.first(where: { $0.vin == vehicle.vin }) ?? vehicle
    }

    private var rangeText: String {
        if let gasRange = currentVehicle.gasRange {
            let range = gasRange.range.length > 0 ?
                gasRange.range.units.format(gasRange.range.length, to: appSettings.preferredDistanceUnit) :
                "--"
            return "\(Int(gasRange.percentage))% • \(range)"
        }
        return "No data"
    }

    private var isLocked: Bool {
        currentVehicle.lockStatus == .locked
    }

    private var isClimateRunning: Bool {
        currentVehicle.reportedAirOn == true
    }

    // VehicleAction instances
    //
    // The status icon is anchored to the *current* vehicle state (not the
    // action's destination), so the colors here pair with the action's
    // `stateLabel` to match the iOS app's lock row:
    //   • lockAction is shown when the car is currently UNLOCKED → use unlockColor
    //   • unlockAction is shown when the car is currently LOCKED → use lockColor
    private var lockAction: MainVehicleAction {
        MainVehicleAction(
            action: { statusUpdater in
                try await performLockAction(shouldLock: true, statusUpdater: statusUpdater)
            },
            icon: Image(systemName: currentVehicle.lockStatus == .unlocked ? "lock.open.fill" : "questionmark.circle"),
            label: "Lock",
            inProgressLabel: "Locking",
            completedText: "Locked",
            color: currentVehicle.lockStatus == .unlocked ? currentVehicle.unlockColor : .secondary,
            stateLabel: currentVehicle.lockStatus == .unlocked ? "未上锁" : "锁态未知"
        )
    }

    private var unlockAction: MainVehicleAction {
        MainVehicleAction(
            action: { statusUpdater in
                try await performLockAction(shouldLock: false, statusUpdater: statusUpdater)
            },
            icon: Image(systemName: "lock.fill"),
            label: "Unlock",
            inProgressLabel: "Unlocking",
            completedText: "Unlocked",
            color: currentVehicle.lockColor,
            stateLabel: "Locked"
        )
    }

    private var startClimateAction: MainVehicleAction {
        MainVehicleAction(
            action: { statusUpdater in
                try await performClimateAction(shouldStart: true, statusUpdater: statusUpdater)
            },
            icon: Image(systemName: "fan.slash"),
            label: "Start Climate",
            inProgressLabel: "Starting",
            completedText: "Started",
            color: .secondary,
            stateLabel: currentVehicle.reportedAirOn == nil ? "空调未知" : "空调已关"
        )
    }

    private var stopClimateAction: MainVehicleAction {
        MainVehicleAction(
            action: { statusUpdater in
                try await performClimateAction(shouldStart: false, statusUpdater: statusUpdater)
            },
            icon: Image(systemName: "fan"),
            label: "Stop Climate",
            inProgressLabel: "Stopping",
            completedText: "Stopped",
            color: currentVehicle.startClimateColor,
            stateLabel: "Climate Running",
            shouldRotate: true
        )
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                // Header doubles as the refresh affordance: a tap on the
                // title triggers a status refresh. While the refresh is
                // in-flight the "last updated" line swaps for an inline
                // ProgressView so the user sees something is happening
                // without having to look elsewhere on the screen.
                Button {
                    Task { await refreshStatus() }
                } label: {
                    VStack(spacing: 4) {
                        HStack {
                            Text(currentVehicle.displayName)
                                .font(.headline)
                                .fontWeight(.bold)
                                .multilineTextAlignment(.center)
                                .foregroundColor(.primary)
                            Spacer()
                        }
                        HStack {
                            Image(systemName: "fuelpump.fill")
                                .foregroundColor(.orange)
                                .font(.caption)

                            Text(rangeText)
                                .font(.caption)
                                .foregroundColor(.secondary)
                            Spacer()
                        }
                        HStack {
                            if isRefreshing {
                                ProgressView()
                                    .scaleEffect(0.6)
                                Text("Refreshing…")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            } else if let lastUpdated = currentVehicle.lastUpdated {
                                Text(formatUpdateTime(lastUpdated))
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                        }
                    }
                }
                .buttonStyle(.plain)
                .disabled(isRefreshing)

                if let pending = journalPending {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("有未确认操作：\(pending.action)", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption).fontWeight(.semibold).foregroundColor(.orange)
                        Text(journalQueryMessage ?? "请查询原回执，勿重复发送。")
                            .font(.caption2).foregroundColor(.secondary)
                        HStack(spacing: 8) {
                            Button("查询原回执") {
                                Task { await queryJournalReceipt() }
                            }
                            .disabled(pending.receiptId == nil || journalActiveId == pending.id)
                            Button("已核对车辆") {
                                showingJournalClear = true
                            }
                            .disabled(journalActiveId == pending.id)
                        }
                        .font(.caption)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                    .background(Color.orange.opacity(0.15))
                    .cornerRadius(12)
                } else if let journalBlockedMessage {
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
                        menuLabel: "Door Actions",
                        vehicle: vehicle,
                        sharedError: $lastError,
                        commandsBlocked: journalPending != nil || journalBlockedMessage != nil,
                        confirmationDetail: { confirmationDetail(for: $0) }
                    )

                    // Climate button (context-sensitive)
                    WatchVehicleButton(
                        currentAction: isClimateRunning ? stopClimateAction : startClimateAction,
                        allActions: [startClimateAction, stopClimateAction],
                        menuLabel: "Climate Actions",
                        vehicle: vehicle,
                        sharedError: $lastError,
                        commandsBlocked: journalPending != nil || journalBlockedMessage != nil,
                        confirmationDetail: { confirmationDetail(for: $0) }
                    )

                }

                // Settings button at the very bottom of the scroll view —
                // the title tap is the refresh affordance, so settings
                // gets its own row that the user scrolls down to reach.
                Button {
                    showingSettings = true
                } label: {
                    // Matches WatchVehicleButton's spacing/sizing so the
                    // gear lines up with the action-button icons above.
                    HStack(spacing: 8) {
                        Image(systemName: "gear")
                            .frame(width: 24, height: 24)
                        Text("Settings")
                            .fontWeight(.medium)
                        Spacer(minLength: 0)
                    }
                    .padding()
                    .background(Color.gray.opacity(0.2))
                    .cornerRadius(12)
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
            }
            .padding()
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase != .inactive { KiaVehicleHTTP.shared.setBackground(phase == .background) }
        }
        .confirmationDialog("清除未确认记录？", isPresented: $showingJournalClear, titleVisibility: .visible) {
            Button("已核对车辆状态，清除", role: .destructive) {
                if let pending = journalPending {
                    try? Self.journal.remove(id: pending.id)
                    journalPending = nil
                    journalQueryMessage = nil
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("仅在你已确认车辆实际状态后清除。清除不会撤销已发送的指令。")
        }
        .onAppear {
            loadJournal()
            guard !currentVehicle.isChinaKia else { return }
            // Auto-refresh if data is older than 5 minutes
            if let lastUpdated = currentVehicle.lastUpdated,
               lastUpdated < Date().addingTimeInterval(-300) {
                Task {
                    await refreshStatus()
                }
            }
        }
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
        //        .navigationTitle(vehicle.displayName)
    }

    private func formatUpdateTime(_ date: Date) -> String {
        ChinaDisplayTime.compact(date)
    }

    @MainActor
    private func refreshStatus() async {
        guard !isRefreshing else { return }

        isRefreshing = true
        defer { isRefreshing = false }

        // First, force SwiftData to refetch data by accessing model properties
        // This ensures we get the latest data including background colors from CloudKit sync
        print("🔄 [WatchVehicle] Force refreshing SwiftData for all vehicles")
        for vehicle in allVehicles {
            _ = vehicle.watchBackgroundColorName
            _ = vehicle.watchBackgroundGradient
        }

        do {
            guard let account = currentVehicle.account else {
                throw APIError(message: "Account not found for vehicle")
            }

            let status = try await account.fetchVehicleStatus(
                for: currentVehicle,
                modelContext: modelContext,
                cached: currentVehicle.isChinaKia, bypassLocalCache: true, singleAttempt: currentVehicle.isChinaKia
            )
            currentVehicle.applyFetchedStatus(status)
            lastRefreshDate = Date()
            // Push the fresh battery/range to the watch-face complication.
            // Saves first — the complication reads the store from disk.
            WatchComplicationReloader.saveAndReload(modelContext)

        } catch {
            BBLogger.warning(.app, "WatchVehicle: failed to refresh status: \(error)")
            // Don't stomp on an already-visible error sheet — the user
            // is still reading the previous failure.
            if lastError == nil {
                lastError = WatchActionError(action: "Refresh", error: error)
            }
        }
    }

    private func confirmationDetail(for action: MainVehicleAction) -> String {
        let title: String
        switch action.label {
        case "Lock": title = "锁车"
        case "Unlock": title = "解锁车门"
        case "Start Climate": title = "远程启动（当前智能场景/默认设置）"
        case "Stop Climate": title = "停止远程启动"
        default: title = action.label
        }
        var detail = "\(currentVehicle.displayName)（VIN …\(String(currentVehicle.vin.suffix(6)))）\n\(title)"
        if action.label == "Start Climate" {
            detail += "\n将远程启动发动机，请确认车辆在室外通风处，车内无人及宠物。"
        }
        return detail
    }

    @MainActor
    private func loadJournal() {
        do {
            try Self.journal.prune()
            journalPending = try Self.journal.pendingRecord()
            journalBlockedMessage = nil
        } catch {
            // Fail closed: a corrupted journal must not silently
            // forget a command that may already have reached the car.
            journalPending = nil
            journalBlockedMessage = error.localizedDescription
        }
    }

    @MainActor
    private func queryJournalReceipt() async {
        guard let pending = journalPending, let receipt = pending.receiptId,
              let account = currentVehicle.account else { return }
        do {
            let status = try await account.pollChinaCommandReceipt(
                receipt, vehicle: currentVehicle, modelContext: modelContext
            )
            switch status {
            case .success:
                try Self.journal.finish(id: pending.id, state: .succeeded)
                journalQueryMessage = nil
            case .fail:
                try Self.journal.finish(id: pending.id, state: .failed)
                journalQueryMessage = nil
            case .pending, .timeout:
                journalQueryMessage = "车辆尚未回报结果，请稍后再查询原回执。"
            }
            journalPending = try Self.journal.pendingRecord()
        } catch {
            journalQueryMessage = "查询失败：\(error.localizedDescription)"
        }
    }

    /// Write-ahead wrapper: persist the pending record before the
    /// command is sent, attach the server receipt when it arrives,
    /// and record the terminal outcome. A cancellation before any
    /// receipt (e.g. auth dismissed) removes the record because the
    /// command provably never left; anything else stays journaled.
    @MainActor
    private func runJournaled(
        title: String,
        operation: @MainActor (@escaping @MainActor (String) -> Void) async throws -> Void
    ) async throws {
        let record = WatchCommandRecord(
            action: title,
            vehicleName: currentVehicle.displayName,
            vinSuffix: currentVehicle.vin
        )
        let begun = try Self.journal.begin(record)
        journalPending = begun
        journalActiveId = begun.id
        journalQueryMessage = nil
        defer { journalActiveId = nil }
        var receipt = ""
        do {
            try await operation { id in
                receipt = id
                try? Self.journal.attachReceipt(id: begun.id, receiptId: id)
                journalPending = (try? Self.journal.pendingRecord()) ?? begun
            }
            try? Self.journal.finish(id: begun.id, state: .succeeded)
            journalPending = (try? Self.journal.pendingRecord()) ?? nil
        } catch {
            if receipt.isEmpty, error is CancellationError {
                try? Self.journal.remove(id: begun.id)
                journalPending = (try? Self.journal.pendingRecord()) ?? nil
                throw error
            }
            let timedOut = (error as? APIError)?.errorType == .statusVerificationTimeout
            try? Self.journal.finish(id: begun.id, state: timedOut ? .timedOut : .failed)
            journalPending = (try? Self.journal.pendingRecord()) ?? nil
            throw error
        }
    }

    /// Poll the original China receipt until it resolves. Read-only:
    /// never re-sends the command.
    @MainActor
    private func waitChinaReceipt(
        _ receipt: String,
        account: BBAccount,
        statusUpdater: @escaping @Sendable (String) -> Void
    ) async throws {
        statusUpdater(account.chinaTransmissionMessage)
        guard !receipt.isEmpty else {
            // Accepted without a receipt id: execution is unknown,
            // so the journal must not record success.
            throw APIError(
                message: "命令已受理但缺少指令编号，请核对车辆状态。",
                errorType: .statusVerificationTimeout
            )
        }
        for _ in 0..<9 {
            try await Task.sleep(for: .seconds(5))
            try Task.checkCancellation()
            let status = try await account.pollChinaCommandReceipt(
                receipt, vehicle: currentVehicle, modelContext: modelContext
            )
            switch status {
            case .success: return
            case .fail: throw APIError(message: "车辆执行失败，请核对车辆状态。")
            case .pending, .timeout: continue
            }
        }
        throw APIError(
            message: "命令已发送，车辆暂未确认。可稍后查询原回执。",
            errorType: .statusVerificationTimeout
        )
    }

    private func performLockAction(shouldLock: Bool, statusUpdater: @escaping @Sendable (String) -> Void) async throws {
        guard let account = currentVehicle.account else {
            throw APIError(message: "Account not found for vehicle")
        }
        try await runJournaled(title: shouldLock ? "锁车" : "解锁车门") { onReceipt in
            var receipt = ""
            let capture: @MainActor (String) -> Void = { id in
                receipt = id
                onReceipt(id)
            }
            if shouldLock {
                try await account.lockVehicle(currentVehicle, modelContext: modelContext, onReceipt: capture)
            } else {
                try await account.unlockVehicle(currentVehicle, modelContext: modelContext, onReceipt: capture)
            }
            if currentVehicle.isChinaKia {
                try await waitChinaReceipt(receipt, account: account, statusUpdater: statusUpdater)
                return
            }
            let targetLockStatus: VehicleStatus.LockStatus = shouldLock ? .locked : .unlocked
            try await currentVehicle.waitForStatusChange(
                modelContext: modelContext,
                condition: { status in
                    status.lockStatus == targetLockStatus
                },
                statusMessageUpdater: statusUpdater,
            )
            WatchComplicationReloader.saveAndReload(modelContext)
        }
    }

    private func performClimateAction(shouldStart: Bool, statusUpdater: @escaping @Sendable (String) -> Void) async throws {
        guard let account = currentVehicle.account else {
            throw APIError(message: "Account not found for vehicle")
        }
        try await runJournaled(title: shouldStart ? "远程启动" : "停止远程启动") { onReceipt in
            var receipt = ""
            let capture: @MainActor (String) -> Void = { id in
                receipt = id
                onReceipt(id)
            }
            if shouldStart {
                try await account.startClimate(currentVehicle, modelContext: modelContext, onReceipt: capture)
            } else {
                try await account.stopClimate(currentVehicle, modelContext: modelContext, onReceipt: capture)
            }
            if currentVehicle.isChinaKia {
                try await waitChinaReceipt(receipt, account: account, statusUpdater: statusUpdater)
                return
            }
            try await currentVehicle.waitForStatusChange(
                modelContext: modelContext,
                condition: { status in
                    status.climateStatus.airControlOn == shouldStart
                },
                statusMessageUpdater: statusUpdater,
            )
            WatchComplicationReloader.saveAndReload(modelContext)
        }
    }

}

// Watch-specific vehicle button component using VehicleAction architecture
struct WatchVehicleButton: View {
    let currentAction: MainVehicleAction
    let allActions: [MainVehicleAction]
    let menuLabel: String
    let vehicle: BBVehicle
    /// Page-level error slot owned by `WatchVehicleView`. We only ever
    /// write to it when it's currently nil, so an existing sheet never
    /// gets blown away by a new failure.
    @Binding var sharedError: WatchActionError?
    /// A journaled command is unresolved (or the journal is
    /// corrupted): new commands are refused until it resolves.
    let commandsBlocked: Bool
    let confirmationDetail: (MainVehicleAction) -> String

    @State private var inProgressAction: MainVehicleAction?
    @State private var currentTask: Task<Void, Never>?
    @State private var showingMenu = false
    @State private var confirmingAction: MainVehicleAction?

    var body: some View {
        HStack(spacing: 8) {
            // Anchor the icon's layout box with a fixed-size Color.clear
            // and render the (possibly animating) icon as an overlay.
            // - Explicit `.font(.body)` keeps the symbol's intrinsic
            //   size stable so spin/pulse can't grow it past the box.
            // - `.geometryGroup()` (watchOS 10+) isolates this subtree's
            //   layout from parent transaction propagation, which is
            //   what was making the entire row bob with the animation.
            Color.clear
                .frame(width: 24, height: 24)
                .overlay {
                    if inProgressAction != nil {
                        ProgressView()
                            .scaleEffect(0.8)
                    } else {
                        currentAction.icon
                            .font(.body)
                            .foregroundColor(currentAction.color)
                            .spin(currentAction.shouldRotate)
                            .pulse(currentAction.shouldPulse)
                    }
                }
                .geometryGroup()

            Text(inProgressAction?.inProgressLabel ?? currentAction.stateLabel)
                .fontWeight(.medium)
                .lineLimit(1)
                // Watch screens are narrow; let labels like "Climate
                // Running" or "Unlocking" shrink instead of truncating.
                .minimumScaleFactor(0.7)
            Spacer(minLength: 0)
            if inProgressAction != nil {
                ZStack {
                    Circle()
                        .fill(Color.red.opacity(0.2))
                        .frame(width: 24, height: 24)

                    Image(systemName: "eye.slash.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.red)
                }
            }
        }
        .padding()
        .background(Color.gray.opacity(0.2))
        .cornerRadius(12)
        .opacity(commandsBlocked && inProgressAction == nil ? 0.5 : 1)
        .simultaneousGesture(
            TapGesture()
                .onEnded { _ in
                    if inProgressAction != nil {
                        // Stop waiting only: the command may already
                        // have reached the vehicle, so the task (and
                        // its journal updates) keeps running detached.
                        inProgressAction = nil
                    } else if !commandsBlocked {
                        confirmingAction = currentAction
                    }
                },
        )
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.7)
                .onEnded { _ in
                    showingMenu = true
                },
        )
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
            Button("确认发送") {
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

    private func performAction(_ action: MainVehicleAction) {
        currentTask = Task {
            await MainActor.run {
                inProgressAction = action
            }

            do {
                try await action.action { _ in }
                await MainActor.run {
                    inProgressAction = nil
                }
            } catch is CancellationError {
                await MainActor.run { inProgressAction = nil }
            } catch {
                BBLogger.warning(.app, "WatchVehicleButton: action failed: \(error)")
                await MainActor.run {
                    inProgressAction = nil
                    // Verification timeout is NOT a failure — the command
                    // was accepted; the backend just hasn't confirmed the
                    // change yet (issue #83). No error sheet for it.
                    if let apiError = error as? APIError,
                       apiError.errorType == .statusVerificationTimeout {
                        return
                    }
                    // Match the iOS catch site: prefer the action's
                    // completedText (verb-noun like "Lock vehicle"),
                    // fall back to the menu label. Only set if the
                    // page-level slot is currently empty so we don't
                    // displace an already-visible error sheet.
                    if sharedError == nil {
                        // Imperative `label` ("Lock", "Start Climate")
                        // reads grammatically after "Failed to …" in
                        // the sheet headline; `completedText` would
                        // give "Failed to locked." which is wrong.
                        sharedError = WatchActionError(action: action.label, error: error)
                    }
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

    let sampleVehicle = BBVehicle(from: Vehicle(
        vin: "test",
        regId: "test",
        model: "Ioniq 5",
        accountId: UUID(),
        fuelType: .gas,
        generation: 3,
        odometer: Distance(length: 25000, units: .miles),
        vehicleKey: nil,
    ), backgroundColorName: "lightBlue")

    WatchVehicleView(vehicle: sampleVehicle)
        .modelContainer(container)
}
