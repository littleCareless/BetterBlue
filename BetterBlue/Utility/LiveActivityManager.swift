//
//  LiveActivityManager.swift
//  BetterBlue
//
//  Created by Mark Schmidt on 12/13/25.
//

#if canImport(ActivityKit)
import ActivityKit
#endif
import BetterBlueKit
import Foundation
import OSLog
import SwiftData
import UIKit
import WidgetKit

#if DEBUG
private let liveActivityBackendURL = "https://phgu023o97.execute-api.us-east-1.amazonaws.com/dev"
#else
private let liveActivityBackendURL = "https://6rx06wxs8f.execute-api.us-east-1.amazonaws.com/prod"
#endif

@MainActor
final class LiveActivityManager {
    static let shared = LiveActivityManager()

    private(set) var deviceToken: String?
    private var isRegisteredWithBackend = false
    private var isObservingPushToStartTokens = false

    /// How long an update's numbers count as current. Charging wakeups
    /// come every 5 minutes, so this is several missed in a row. Past it,
    /// iOS marks the card stale (`context.isStale`) and it greys out
    /// instead of passing a frozen reading off as live. Wakeups can stop
    /// with nothing on the phone running to say so: iOS throttles or drops
    /// background pushes, the backend expires its row after 8 hours, and a
    /// force-quit app isn't woken at all.
    nonisolated static let staleInterval: TimeInterval = 25 * 60

    /// The stale date for content carrying a fresh status.
    nonisolated static func freshStaleDate() -> Date {
        Date().addingTimeInterval(staleInterval)
    }

    private init() {}

    func setDeviceToken(_ token: String) {
        deviceToken = token
        AppLogger.liveActivity.info("Device token set")

        // If we have active Live Activities, register with backend now
        #if canImport(ActivityKit)
        if let activity = Activity<VehicleActivityAttributes>.activities.first, !isRegisteredWithBackend {
            let state = activity.content.state
            Task {
                await registerWithBackend(activityType: state.activityType)
            }
        }
        #endif
        Task { await syncNightlyCheck() }
    }

    // MARK: - Lookup

    #if canImport(ActivityKit)
    /// Push-started cards can have an empty VIN. Their local UUID remains
    /// authoritative, even if two accounts use the same physical vehicle.
    nonisolated static func activity(forVIN vin: String, vehicleId: UUID? = nil) -> Activity<VehicleActivityAttributes>? {
        let matches = Activity<VehicleActivityAttributes>.activities.filter { activity in
            let declared = activity.attributes.vin
            let reported = activity.content.state.status.vin
            return matchesActivity(vin: vin, vehicleId: vehicleId, declared: declared, reported: reported,
                                   id: activity.attributes.vehicleId)
        }
        return matches.count == 1 ? matches.first : nil
    }

    nonisolated static func matchesActivity(vin: String, vehicleId: UUID?, declared: String,
                                            reported: String, id: UUID) -> Bool {
        if let vehicleId, vehicleId != id { return false }
        guard declared.isEmpty || reported.isEmpty || declared == reported else { return false }
        let known = declared.isEmpty ? reported : declared
        if known.isEmpty || vin.isEmpty { return vehicleId != nil }
        return known == vin
    }
    #endif

    /// What the manager needs to know about a vehicle outside a
    /// SwiftData scope.
    struct VehicleSnapshot: Sendable {
        let id: UUID
        let vin: String
        let displayName: String
        let chargingColorName: String?

        @MainActor init(_ vehicle: BBVehicle) {
            id = vehicle.id
            vin = vehicle.vin
            displayName = vehicle.displayName
            chargingColorName = vehicle.chargingColorName
        }
    }

    // MARK: - Wakeup pushes

    /// Handle a wakeup push from the backend - fetch fresh data and update all Live Activities
    ///
    /// Restructured to minimise SwiftData lock hold time during the
    /// background wakeup window. The old shape held the container's
    /// `mainContext` for the entire loop body, which kept a SQLite
    /// connection live across multiple seconds of HTTP — exactly the
    /// pattern that trips RunningBoard's 0xdead10cc kill if iOS
    /// suspends us mid-request. The new shape:
    ///
    ///   1. Snapshots only the active live-activity VINs (Sendable
    ///      strings) so we don't iterate `Activity.activities` from
    ///      inside a SwiftData scope.
    ///   2. For each VIN, opens a *fresh* `ModelContext` in a tight
    ///      `do { … }` block. Fetch → HTTP → save → drop. SwiftData
    ///      releases that context's tracking state at scope exit;
    ///      saves complete promptly because change sets are small.
    ///   3. Saves explicitly with `try context.save()` so writes flush
    ///      before the context drops (the default fresh context does
    ///      not autosave the way `mainContext` does).
    ///   4. Defers the `refreshActivity(…)` ActivityKit update until
    ///      *after* the SwiftData scope, so there's no chance of the
    ///      live-activity push holding open the SQLite connection.
    func handleWakeupPush() async {
        AppLogger.liveActivity.info("Handling wakeup push...")

        #if canImport(ActivityKit)
        // Snapshot just the identifiers — Sendable values — so iteration
        // happens outside any SwiftData scope. A push-started card that
        // hasn't been filled in yet has neither VIN; its vehicle id finds it.
        let targets = Activity<VehicleActivityAttributes>.activities.map { activity in
            (
                vin: activity.attributes.vin.isEmpty ? activity.content.state.status.vin : activity.attributes.vin,
                vehicleId: activity.attributes.vehicleId
            )
        }
        guard !targets.isEmpty else {
            AppLogger.liveActivity.info("No active Live Activities to update")
            return
        }

        guard let container = Self.backgroundContainer() else {
            AppLogger.liveActivity.error("Failed to create model container")
            return
        }

        for target in targets {
            AppLogger.liveActivity.info("Updating Live Activity for VIN: \(target.vin.prefix(8), privacy: .public)...")

            // Per-iteration scope: fresh context, save, drop at end.
            // ActivityKit work happens outside the per-iteration context
            // scope so the push doesn't extend the SwiftData lock-hold window.
            do {
                if let fetched = try await updateVehicleStatus(
                    vin: target.vin, vehicleId: target.vehicleId, container: container
                ) {
                    // Authoritative: only refresh when this fetch confirms the
                    // vehicle is still in the activity's state; otherwise end the
                    // activity so the backend stops waking us (BetterBlue#88).
                    await refreshOrRetireActivity(for: fetched.1, status: fetched.0)
                } else {
                    // No vehicle/account for this VIN — the activity is orphaned
                    // (e.g. the vehicle was removed). End it so wakeups stop.
                    await retireActivity(forVIN: target.vin, vehicleId: target.vehicleId, reason: "vehicle or account not found")
                }
            } catch {
                if error is SkippedStatusRefresh { continue }
                AppLogger.liveActivity.error(
                    "Error updating Live Activity for \(target.vin.prefix(8), privacy: .public): \(error)"
                )
                // A permanently-broken session fails identically on every 1/min
                // wakeup forever — the background CPU/battery drain in #88. Retire
                // the activity so the push stream stops; transient errors (server
                // hiccup, network blip) are left alone to retry on the next push.
                if Self.isUnrecoverableWakeupError(error) {
                    await retireActivity(forVIN: target.vin, vehicleId: target.vehicleId, reason: "session unrecoverable")
                }
            }
        }
        #endif
    }

    /// Max number of 1/min background wakeups before an activity is force-ended
    /// regardless of reported state — a safety net so a stuck or stale
    /// "charging" status can't keep the wakeup-push loop alive forever (#88).
    /// Set well beyond any realistic charge session (~24h at one wakeup/minute).
    private static let maxWakeups = 1440

    /// Refresh the activity **only** if this wakeup's fresh status confirms
    /// the vehicle is still in the activity's state; otherwise end it.
    /// Being authoritative here — rather than trusting the
    /// `updateActivity` side-effect inside `fetchVehicleStatus` — closes the
    /// window where a just-ended activity could be revived by a blind refresh.
    private func refreshOrRetireActivity(for vehicle: VehicleSnapshot, status: VehicleStatus) async {
        #if canImport(ActivityKit)
        guard let activity = Self.activity(forVIN: vehicle.vin, vehicleId: vehicle.id) else {
            return // already ended (e.g. charging stopped -> updateActivity ended it)
        }

        let state = activity.content.state
        let stillLive: Bool
        switch state.activityType {
        case .charging: stillLive = false
        case .climate: stillLive = status.climateStatus.airControlOn
        case .debug: stillLive = true // manually controlled; never auto-end
        case .none: stillLive = false
        }

        guard stillLive else {
            await retireActivity(forVIN: vehicle.vin, vehicleId: vehicle.id, reason: "vehicle no longer in activity state")
            return
        }
        guard state.wakeupCount < Self.maxWakeups else {
            await retireActivity(forVIN: vehicle.vin, vehicleId: vehicle.id, reason: "exceeded max wakeups")
            return
        }

        await refreshActivity(for: vehicle.vin, vehicleId: vehicle.id, status: status, incrementWakeup: true, vehicle: vehicle)
        AppLogger.liveActivity.info("Updated Live Activity for \(vehicle.vin.prefix(8), privacy: .public)")
        #endif
    }

    /// End a Live Activity and, if it was the last one, unregister from the
    /// backend so it stops sending wakeup pushes.
    private func retireActivity(forVIN vin: String, vehicleId: UUID?, reason: String) async {
        #if canImport(ActivityKit)
        guard let existingActivity = Self.activity(forVIN: vin, vehicleId: vehicleId) else {
            return
        }
        AppLogger.liveActivity.info(
            "Retiring Live Activity for \(vin.prefix(8), privacy: .public): \(reason, privacy: .public)"
        )
        nonisolated(unsafe) let activity = existingActivity
        await activity.end(nil, dismissalPolicy: .immediate)
        // `<= 1`: the just-ended activity can still appear in `activities`
        // briefly, so "1 or fewer remaining" means "none left that need pushes."
        if Activity<VehicleActivityAttributes>.activities.count <= 1 {
            await unregisterFromBackend()
        }
        #endif
    }

    /// Whether a wakeup fetch error means the session is permanently broken
    /// (re-login won't help until the user re-authenticates), versus a
    /// transient failure worth retrying on the next push.
    private static func isUnrecoverableWakeupError(_ error: Error) -> Bool {
        guard let apiError = error as? APIError else { return false }
        switch apiError.errorType {
        case .invalidCredentials, .failedRetryLogin:
            return true
        default:
            return false
        }
    }

    /// The app's own container when there is one (always, in the app
    /// process); otherwise one without CloudKit — the app's container
    /// mirrors whatever it saves.
    private static func backgroundContainer() -> ModelContainer? {
        appModelContainer ?? (try? createSharedModelContainer(enableCloudKit: false))
    }

    private struct SkippedStatusRefresh: Error {}

    /// Per-activity SwiftData scope. Opens a fresh `ModelContext`,
    /// fetches the vehicle (by VIN, or by id for a card that doesn't know
    /// its VIN yet), fires the HTTP refresh, persists, and returns the new
    /// status to the caller. The context drops when this function
    /// returns, so SwiftData releases its change-tracking state
    /// immediately rather than carrying it across every other activity in
    /// the same push batch.
    private func updateVehicleStatus(
        vin: String,
        vehicleId: UUID?,
        container: ModelContainer,
        cached: Bool = true
    ) async throws -> (VehicleStatus, VehicleSnapshot)? {
        let context = ModelContext(container)

        var descriptor: FetchDescriptor<BBVehicle>
        if let vehicleId {
            descriptor = FetchDescriptor(predicate: #Predicate<BBVehicle> { $0.id == vehicleId })
        } else if !vin.isEmpty {
            descriptor = FetchDescriptor(predicate: #Predicate<BBVehicle> { $0.vin == vin })
        } else {
            return nil
        }
        descriptor.fetchLimit = 2

        let matches = try context.fetch(descriptor)
        guard matches.count == 1, let vehicle = matches.first, vehicle.isLive, !vehicle.isHidden,
              vin.isEmpty || vehicle.vin == vin, let account = vehicle.account,
              account.id == vehicle.accountId, !account.isDeleted, account.modelContext === context else {
            AppLogger.liveActivity.error("Live Activity has no unique matching vehicle and account")
            return nil
        }

        let originalVIN = vehicle.vin, registration = vehicle.regId, login = account.loginKey
        func stillMatches() -> Bool {
            !BBAccount.offlineReview && vehicle.isLive && !vehicle.isHidden &&
                vehicle.account === account && !account.isDeleted && account.modelContext === context &&
                vehicle.accountId == account.id && account.loginKey == login &&
                vehicle.vin == originalVIN && vehicle.regId == registration &&
                !account.requiresChinaManualRefresh && !account.isSimulatedAccount
        }
        guard stillMatches() else { throw SkippedStatusRefresh() }
        try await account.initialize(modelContext: context, deviceType: .liveActivity)
        guard stillMatches() else { throw SkippedStatusRefresh() }
        guard let status = try await VehicleRefreshCoordinator.shared.refresh(
            vehicle, context: context, reason: .systemUpdate, cached: cached || account.regionEnum == .china
        ), stillMatches() else { throw SkippedStatusRefresh() }
        return (status, VehicleSnapshot(vehicle))
    }

    // MARK: - Foreground updates

    func updateActivity(for vehicle: BBVehicle, status: VehicleStatus, modelContext: ModelContext) {
        #if canImport(ActivityKit)
        guard AppSettings.shared.liveActivitiesEnabled else { return }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }

        guard !BBAccount.offlineReview, vehicle.isLive else { return }
        guard let account = vehicle.account,
              account.id == vehicle.accountId, !account.requiresChinaManualRefresh else {
            endActivity(for: vehicle)
            return
        }
        var type: LiveActivityType = .none

        if vehicle.debugLiveActivity {
            type = .debug
        }
        // Note: Climate live activity removed due to infrequent updates making it a poor UX

        if type != .none {
            startOrUpdateActivity(for: vehicle, status: status, type: type)
        } else {
            endActivity(for: vehicle)
        }
        #endif
    }

    nonisolated func refreshActivity(
        for vin: String,
        vehicleId: UUID? = nil,
        status: VehicleStatus,
        incrementWakeup: Bool = false,
        vehicle: VehicleSnapshot? = nil
    ) async {
        #if canImport(ActivityKit)
        guard let existingActivity = Self.activity(forVIN: vin, vehicleId: vehicleId) else {
            return
        }

        var updatedState = existingActivity.content.state
        updatedState.status = status
        updatedState.isRefreshing = false
        if incrementWakeup {
            updatedState.wakeupCount += 1
            updatedState.lastWakeupTime = Date()
        }
        if let vehicle {
            updatedState.vehicleName = vehicle.displayName
            updatedState.chargingColorName = vehicle.chargingColorName
        }

        await existingActivity.update(ActivityContent(state: updatedState, staleDate: Self.freshStaleDate()))

        // Refresh widgets to stay in sync with live activity
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }

    nonisolated func setRefreshing(for vin: String, isRefreshing: Bool) async {
        #if canImport(ActivityKit)
        guard let existingActivity = Self.activity(forVIN: vin) else {
            return
        }

        var updatedState = existingActivity.content.state
        updatedState.isRefreshing = isRefreshing

        // Same status as before, so it doesn't get any fresher.
        await existingActivity.update(
            ActivityContent(state: updatedState, staleDate: existingActivity.content.staleDate)
        )
        #endif
    }

    /// Start or stop the debug Live Activity based on the vehicle's debugLiveActivity flag
    func updateDebugActivity(for vehicle: BBVehicle) {
        #if canImport(ActivityKit)
        guard AppSettings.shared.liveActivitiesEnabled else { return }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }

        if vehicle.debugLiveActivity {
            // Start the debug Live Activity
            guard let status = createStatusFromVehicle(vehicle) else {
                AppLogger.liveActivity.error("Cannot start debug activity: missing vehicle status")
                return
            }
            startOrUpdateActivity(for: vehicle, status: status, type: .debug)
        } else {
            // End the debug Live Activity
            endActivity(for: vehicle)
        }
        #endif
    }

    func startCommandActivity(
        for vehicle: BBVehicle,
        type: LiveActivityType,
        modelContext: ModelContext,
        climatePresetName: String? = nil,
        climatePresetIcon: String? = nil
    ) {
        #if canImport(ActivityKit)
        guard AppSettings.shared.liveActivitiesEnabled else { return }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        guard !BBAccount.offlineReview, vehicle.isLive, let owner = vehicle.account,
              owner.id == vehicle.accountId, !owner.requiresChinaManualRefresh, !owner.isSimulatedAccount,
              let status = createStatusFromVehicle(vehicle) else { return }

        startOrUpdateActivity(
            for: vehicle,
            status: status,
            type: type,
            climatePresetName: climatePresetName,
            climatePresetIcon: climatePresetIcon
        )

        // Poll for state change in background
        Task {
            var taskId = UIBackgroundTaskIdentifier.invalid
            if let app = UIApplication.value(forKeyPath: "sharedApplication") as? UIApplication {
                taskId = app.beginBackgroundTask(withName: "CommandActivityPoll") {
                    // iOS is about to suspend us: end the task now so RunningBoard
                    // doesn't force-kill the app (0xdead10cc). Guard so the `defer`
                    // below doesn't double-end the same identifier.
                    if taskId != .invalid {
                        app.endBackgroundTask(taskId)
                        taskId = .invalid
                    }
                }
            }

            defer {
                if let app = UIApplication.value(forKeyPath: "sharedApplication") as? UIApplication, taskId != .invalid {
                    app.endBackgroundTask(taskId)
                    taskId = .invalid
                }
            }

            for _ in 1...3 {
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                guard !Task.isCancelled, vehicle.isLive, vehicle.account === owner, vehicle.accountId == owner.id,
                      !owner.requiresChinaManualRefresh, !owner.isSimulatedAccount else { return }
                try? await owner.fetchAndUpdateVehicleStatus(for: vehicle, modelContext: modelContext)
                guard !Task.isCancelled, vehicle.isLive, vehicle.account === owner else { return }

                if type == .climate && vehicle.reportedAirOn == true {
                    break
                }
            }

            // If state didn't change, end the activity after a delay
            if type == .climate && vehicle.reportedAirOn != true {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                endActivity(for: vehicle)
            }
        }
        #endif
    }

    private func createStatusFromVehicle(_ vehicle: BBVehicle) -> VehicleStatus? {
        guard let location = vehicle.location,
              let lock = vehicle.lockStatus,
              let climate = vehicle.climateStatus else { return nil }

        return VehicleStatus(
            vin: vehicle.vin,
            gasRange: vehicle.gasRange,
            evStatus: nil,
            location: location,
            lockStatus: lock,
            climateStatus: climate,
            odometer: vehicle.odometer,
            syncDate: vehicle.syncDate
        )
    }

    /// Whether the app is in the foreground, where it can start cards
    /// itself. False in extensions, which have no shared application.
    private static var isAppActive: Bool {
        #if canImport(ActivityKit)
        (UIApplication.value(forKeyPath: "sharedApplication") as? UIApplication)?.applicationState == .active
        #else
        false
        #endif
    }

    private func startOrUpdateActivity(
        for vehicle: BBVehicle,
        status: VehicleStatus,
        type: LiveActivityType,
        climatePresetName: String? = nil,
        climatePresetIcon: String? = nil
    ) {
        #if canImport(ActivityKit)
        let existingActivity = Self.activity(forVIN: vehicle.vin, vehicleId: vehicle.id)

        if let activity = existingActivity {
            let currentState = activity.content.state
            var contentState = currentState
            contentState.status = status
            contentState.activityType = type
            contentState.climatePresetName = climatePresetName ?? currentState.climatePresetName
            contentState.climatePresetIcon = climatePresetIcon ?? currentState.climatePresetIcon
            contentState.vehicleName = vehicle.displayName
            contentState.chargingColorName = vehicle.chargingColorName
            nonisolated(unsafe) let activity = activity
            Task { @MainActor in
                await activity.update(ActivityContent(state: contentState, staleDate: Self.freshStaleDate()))
            }
        } else {
            let contentState = VehicleActivityAttributes.ContentState(
                status: status,
                activityType: type,
                climatePresetName: climatePresetName,
                climatePresetIcon: climatePresetIcon,
                vehicleName: vehicle.displayName,
                chargingColorName: vehicle.chargingColorName,
                startedAt: Date()
            )
            let attributes = VehicleActivityAttributes(
                vehicleName: vehicle.displayName,
                vin: vehicle.vin,
                vehicleId: vehicle.id,
                startClimateColorName: vehicle.startClimateColorName,
                chargingColorName: vehicle.chargingColorName
            )
            do {
                _ = try Activity.request(
                    attributes: attributes,
                    content: ActivityContent(state: contentState, staleDate: Self.freshStaleDate()),
                    pushType: nil // Updates come from the app itself, woken by the backend
                )
                // Register with backend for wakeup pushes with the activity type
                Task {
                    await registerWithBackend(activityType: type)
                }
            } catch {
                AppLogger.liveActivity.error("Error requesting activity: \(error)")
            }
        }
        #endif
    }

    // MARK: - Backend

    private func postToBackend(_ path: String, body: [String: Any]) async throws -> Int {
        guard let url = URL(string: "\(liveActivityBackendURL)/\(path)") else { return 0 }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (_, response) = try await DirectHTTPLog.data(for: request, account: nil, type: .liveActivity)
        return (response as? HTTPURLResponse)?.statusCode ?? 0
    }

    private func registerWithBackend(activityType: LiveActivityType, startAt: Date? = nil) async {
        guard let deviceToken = deviceToken else {
            AppLogger.liveActivity.warning("No device token available for backend registration")
            return
        }

        // Only charging and debug get backend wakeup pushes. Climate
        // activities are short-lived and driven by the foregrounded
        // app's polling — registering them just stuffs the wakeup
        // table with rows that don't need long-term refresh. The
        // backend now rejects them with 400 too.
        guard activityType == .debug else {
            AppLogger.liveActivity.info(
                "Skipping backend registration for short-lived activity type: \(activityType.rawValue, privacy: .public)"
            )
            return
        }

        var body: [String: Any] = [
            "pushToken": deviceToken,
            "activityType": activityType.rawValue  // "charging" or "debug"
        ]
        if let startAt, startAt > Date() {
            // Milliseconds, like the backend's own timestamps.
            body["startAt"] = Int(startAt.timeIntervalSince1970 * 1000)
        }

        do {
            let statusCode = try await postToBackend("wakeup", body: body)
            if statusCode == 200 {
                isRegisteredWithBackend = true
                AppLogger.liveActivity.info("Registered with backend for wakeup pushes (type: \(activityType.rawValue, privacy: .public))")
            } else {
                AppLogger.liveActivity.error("Backend registration failed: \(statusCode)")
            }
        } catch {
            AppLogger.liveActivity.error("Backend registration error: \(error)")
        }
    }

    private func unregisterFromBackend() async {
        guard let deviceToken = deviceToken else { return }
        do {
            _ = try await postToBackend("wakeup/unregister", body: ["pushToken": deviceToken])
            isRegisteredWithBackend = false
            AppLogger.liveActivity.info("Unregistered from backend")
        } catch {
            AppLogger.liveActivity.error("Backend unregistration error: \(error)")
        }
    }

    private func endActivity(for vehicle: BBVehicle) {
        #if canImport(ActivityKit)
        guard let existingActivity = Self.activity(forVIN: vehicle.vin, vehicleId: vehicle.id) else {
            return
        }

        nonisolated(unsafe) let activity = existingActivity
        Task { @MainActor in
            await activity.end(nil, dismissalPolicy: .immediate)

            // If no more active Live Activities, unregister from backend
            if Activity<VehicleActivityAttributes>.activities.count <= 1 {
                await unregisterFromBackend()
            }
        }
        #endif
    }

    private func syncNightlyCheck() async {
        let defaults = UserDefaults.standard
        let key = "LastNightlyRegistration"
        guard let deviceToken, defaults.data(forKey: key) != nil else { return }
        do {
            _ = try await postToBackend("nightly/unregister", body: ["pushToken": deviceToken])
            defaults.removeObject(forKey: key)
        } catch {
            AppLogger.liveActivity.error("Nightly unregister error: \(error)")
        }
    }
}

// MARK: - Types

public enum LiveActivityState: String, Codable, Hashable, Sendable {
    case starting, running, failed
}

public enum LiveActivityType: String, Codable, Hashable, Sendable {
    case climate, charging, debug, none

    public func message(for state: LiveActivityState) -> String {
        switch (self, state) {
        case (.climate, .starting): return "正在启动空调…"
        case (.climate, .running): return "空调运行中"
        case (.climate, .failed): return "空调启动失败"
        case (.charging, _): return "活动已结束"
        case (.debug, .starting): return "Debug Starting..."
        case (.debug, .running): return "Debug Active"
        case (.debug, .failed): return "Debug Failed"
        case (.none, .starting): return "Updating..."
        case (.none, .running): return "Updated"
        case (.none, .failed): return "Update Failed"
        }
    }

    public var refreshIntervalMinutes: Int {
        return 1
    }
}

// MARK: - Activity Attributes

#if canImport(ActivityKit)
public struct VehicleActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable, Sendable {
        public var status: VehicleStatus
        public var activityType: LiveActivityType
        public var activityState: LiveActivityState
        public var isRefreshing: Bool
        public var climatePresetName: String?
        public var climatePresetIcon: String?
        // Debug fields
        public var wakeupCount: Int
        public var lastWakeupTime: Date?
        /// The vehicle's name and charging color, carried here as well as
        /// in the attributes because a card the backend starts has empty
        /// attributes (nothing identifying goes through it) and attributes
        /// can't change afterwards. The card prefers these.
        public var vehicleName: String?
        public var chargingColorName: String?
        /// When the card started, for replacing a long-running waiting
        /// card before ActivityKit's 8-hour limit ends it mid-charge.
        public var startedAt: Date?

        public init(
            status: VehicleStatus,
            activityType: LiveActivityType = .none,
            activityState: LiveActivityState = .running,
            isRefreshing: Bool = false,
            climatePresetName: String? = nil,
            climatePresetIcon: String? = nil,
            wakeupCount: Int = 0,
            lastWakeupTime: Date? = nil,
            vehicleName: String? = nil,
            chargingColorName: String? = nil,
            startedAt: Date? = nil
        ) {
            self.status = status
            self.activityType = activityType
            self.activityState = activityState
            self.isRefreshing = isRefreshing
            self.climatePresetName = climatePresetName
            self.climatePresetIcon = climatePresetIcon
            self.wakeupCount = wakeupCount
            self.lastWakeupTime = lastWakeupTime
            self.vehicleName = vehicleName
            self.chargingColorName = chargingColorName
            self.startedAt = startedAt
        }
    }

    public var vehicleName: String
    public var vin: String
    public var vehicleId: UUID
    /// Per-vehicle accent colors. Captured at activity-start time so the
    /// Live Activity can render in the user's chosen palette without doing
    /// SwiftData lookups in the widget process. Already-running activities
    /// won't reflect changes until the activity is restarted.
    public var startClimateColorName: String?
    public var chargingColorName: String?

    public init(
        vehicleName: String,
        vin: String,
        vehicleId: UUID,
        startClimateColorName: String? = nil,
        chargingColorName: String? = nil
    ) {
        self.vehicleName = vehicleName
        self.vin = vin
        self.vehicleId = vehicleId
        self.startClimateColorName = startClimateColorName
        self.chargingColorName = chargingColorName
    }
}
#endif
