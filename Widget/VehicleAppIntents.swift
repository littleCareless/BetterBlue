//
//  VehicleAppIntents.swift
//  BetterBlueWidget
//
//  Created by Mark Schmidt on 8/29/25.
//

#if canImport(ActivityKit)
import ActivityKit
#endif
import AppIntents
import BetterBlueKit
import SwiftData
import UniformTypeIdentifiers
import UserNotifications
import WidgetKit

// MARK: - AppEnum Conformance for LiveActivityType

extension LiveActivityType: AppEnum {
    public static var typeDisplayRepresentation: TypeDisplayRepresentation {
        TypeDisplayRepresentation(name: "Activity Type")
    }

    public static var caseDisplayRepresentations: [LiveActivityType: DisplayRepresentation] {
        [
            .climate: DisplayRepresentation(title: "Climate"),
            .none: DisplayRepresentation(title: "None")
        ]
    }

    public static var allCases: [LiveActivityType] {
        [.climate, .none]
    }
}

// MARK: - Live Activity Intents

struct StopLiveActivityIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop Live Activity"
    static let description = IntentDescription("Stop the current activity (climate)")

    @Parameter(title: "VIN")
    var vin: String

    @Parameter(title: "Activity Type")
    var activityType: LiveActivityType

    init() {
        vin = ""
        activityType = .none
    }

    init(vin: String, activityType: LiveActivityType) {
        self.vin = vin
        self.activityType = activityType
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        #if canImport(ActivityKit)
        BBLogger.info(.intent, "StopLiveActivityIntent: Starting for VIN: \(vin), type: \(activityType)")

        // Find the existing activity
        let activities = Activity<VehicleActivityAttributes>.activities
        guard let existingActivity = activities.first(where: { $0.attributes.vin == vin }) else {
            BBLogger.error(.intent, "StopLiveActivityIntent: No activity found for VIN: \(vin)")
            return .result()
        }

        // Fetch the vehicle and account
        let modelContainer = try createSharedModelContainer(enableCloudKit: false)
        let context = ModelContext(modelContainer)
        let vehicles = try context.fetch(FetchDescriptor<BBVehicle>())

        guard let bbVehicle = vehicles.first(where: { $0.vin == vin }),
              let account = bbVehicle.account
        else {
            BBLogger.error(.intent, "StopLiveActivityIntent: Vehicle or account not found for VIN: \(vin)")
            return .result()
        }

        // Send the appropriate stop command
        do {
            switch activityType {
            case .climate:
                BBLogger.info(.intent, "StopLiveActivityIntent: Stopping climate...")
                try await account.stopClimate(bbVehicle, modelContext: context)
            case .charging:
                break
            case .debug:
                BBLogger.info(.intent, "StopLiveActivityIntent: Stopping debug activity...")
                bbVehicle.debugLiveActivity = false
                try context.save()
            case .none:
                BBLogger.warning(.intent, "StopLiveActivityIntent: Activity type is .none, nothing to stop")
            }

            // End the Live Activity
            nonisolated(unsafe) let activity = existingActivity
            await activity.end(nil, dismissalPolicy: .immediate)
            guard activityType != .charging else { return .result() }
            BBLogger.info(.intent, "StopLiveActivityIntent: Activity ended successfully")

            // Send notification
            let actionName: String
            switch activityType {
            case .climate: actionName = "Climate"
            case .charging: return .result()
            case .debug: actionName = "Debug"
            case .none: actionName = "Activity"
            }
            await sendNotification(title: "\(actionName) Stop Sent", body: "Command sent to \(bbVehicle.displayName)")

        } catch {
            BBLogger.error(.intent, "StopLiveActivityIntent: Error: \(error)")
        }

        return .result()
        #else
        return .result()
        #endif
    }
}

struct RefreshVehicleStatusIntent: AppIntent {
    static let title: LocalizedStringResource = "Refresh Vehicle Status"
    static let description = IntentDescription("Refresh the status of your vehicle")
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Vehicle", description: "The vehicle to refresh")
    var vehicle: VehicleEntity

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<VehicleEntity> & ProvidesDialog {
        let modelContainer = try createSharedModelContainer(enableCloudKit: false)
        let context = ModelContext(modelContainer)

        let vehicles = try context.fetch(FetchDescriptor<BBVehicle>())

        guard let bbVehicle = vehicles.first(where: { $0.vin == vehicle.vin }),
              let account = bbVehicle.account
        else {
            throw IntentError.vehicleNotFound
        }

        if bbVehicle.isChinaKia {
            // Explicit refresh only. The transport cancels vehicle reads on suspension.
            let snapshot = try await account.fetchVehicleStatus(
                for: bbVehicle, modelContext: context, cached: true, bypassLocalCache: true, singleAttempt: true
            )
            bbVehicle.applyFetchedStatus(snapshot)
            try context.save()
        } else {
            try await account.fetchAndUpdateVehicleStatus(
                for: bbVehicle, modelContext: context, cached: false, forceVehicleListRefresh: true
            )
        }

        let unit = AppSettings.liveDistanceUnit()
        let allPresets = try await ClimatePresetEntity.defaultQuery.suggestedEntities()
        let updatedVehicle = VehicleEntity(from: bbVehicle, with: unit, allPresets: allPresets)

        WidgetCenter.shared.reloadAllTimelines()

        // Return the freshly-populated entity so a Shortcut can chain
        // "Refresh Vehicle Status → check isPluggedIn → notify."
        // The dialog still describes the result for Siri.
        return .result(
            value: updatedVehicle,
            dialog: "\(updatedVehicle.displayName) status updated. \(updatedVehicle.rangeText)"
        )
    }
}

struct GetVehicleStatusIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Vehicle Status"
    static let description = IntentDescription("Get the current status of your vehicle")
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Vehicle", description: "The vehicle to check")
    var vehicle: VehicleEntity

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<VehicleEntity> & ProvidesDialog {
        let modelContainer = try createSharedModelContainer(enableCloudKit: false)
        let context = ModelContext(modelContainer)

        let vehicles = try context.fetch(FetchDescriptor<BBVehicle>())

        guard let bbVehicle = vehicles.first(where: { $0.vin == vehicle.vin }) else {
            throw IntentError.vehicleNotFound
        }

        var statusComponents: [String] = []

        // Lock status
        if let lockStatus = bbVehicle.lockStatus, lockStatus != .unknown {
            let lockText = lockStatus == .locked ? "locked" : "unlocked"
            statusComponents.append("Vehicle is \(lockText)")
        }

        // Range and battery/fuel information
        statusComponents.append("Range: \(vehicle.rangeText)")

        if let gasRange = bbVehicle.gasRange {
            statusComponents.append("Fuel: \(Int(gasRange.percentage))%")
        }

        // Climate status
        if let climateStatus = bbVehicle.climateStatus {
            if climateStatus.airControlOn {
                statusComponents.append("Climate control is on")
                if climateStatus.temperature.isPlausibleForDisplay {
                    let tempString = climateStatus.temperature.units.format(
                        climateStatus.temperature.value,
                        to: AppSettings.liveTemperatureUnit()
                    )
                    statusComponents.append("Target temperature: \(tempString)")
                }
            } else {
                statusComponents.append("Climate control is off")
            }
        }

        // Last updated info
        if let lastUpdated = bbVehicle.isChinaKia ? bbVehicle.syncDate : bbVehicle.lastUpdated {
            statusComponents.append("上次更新于" + ChinaDisplayTime.compact(lastUpdated))
        }

        let statusText = statusComponents.joined(separator: "\n")
        // Build the freshly-populated entity so Shortcuts can read
        // booleans (isPluggedIn, isCharging, isLocked, isClimateOn)
        // instead of having to parse the status string. The dialog
        // still describes the result for Siri voice replies.
        let unit = AppSettings.liveDistanceUnit()
        let allPresets = try await ClimatePresetEntity.defaultQuery.suggestedEntities()
        let statusEntity = VehicleEntity(from: bbVehicle, with: unit, allPresets: allPresets)
        return .result(
            value: statusEntity,
            dialog: IntentDialog(stringLiteral: statusText)
        )
    }
}

// MARK: - Property accessor intents
//
// These intents are first-class entries in the Shortcuts action
// library. Each takes a `VehicleEntity` parameter and returns a
// bare value (`Bool`, `Int`, `String`) so users don't have to
// discover the "Get Details of Vehicle" auto-generated action or
// learn the magic-variable property-picker UX — they can just
// search "Is Vehicle Plugged In" and add it directly.
//
// None of these refresh the vehicle status — they read the
// SwiftData-cached value. Chain `Refresh Vehicle Status` before
// them if you need a guaranteed-fresh reading.

private func fetchBBVehicle(forVin vin: String, context: ModelContext) throws -> BBVehicle {
    let vehicles = try context.fetch(FetchDescriptor<BBVehicle>())
    guard let bbVehicle = vehicles.first(where: { $0.vin == vin }) else {
        throw IntentError.vehicleNotFound
    }
    return bbVehicle
}

struct IsVehicleLockedIntent: AppIntent {
    static let title: LocalizedStringResource = "Is Vehicle Locked"
    static let description = IntentDescription("Returns true if the vehicle's doors are locked.")
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Vehicle")
    var vehicle: VehicleEntity

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Bool> {
        let context = ModelContext(try createSharedModelContainer(enableCloudKit: false))
        let bbVehicle = try fetchBBVehicle(forVin: vehicle.vin, context: context)
        return .result(value: bbVehicle.lockStatus == .locked)
    }
}

struct IsClimateOnIntent: AppIntent {
    static let title: LocalizedStringResource = "Is Climate Control On"
    static let description = IntentDescription("Returns true if climate control is currently running.")
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Vehicle")
    var vehicle: VehicleEntity

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Bool> {
        let context = ModelContext(try createSharedModelContainer(enableCloudKit: false))
        let bbVehicle = try fetchBBVehicle(forVin: vehicle.vin, context: context)
        return .result(value: bbVehicle.climateStatus?.airControlOn ?? false)
    }
}

struct GetVehicleRangeIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Vehicle Range"
    static let description = IntentDescription("Returns the formatted remaining range (e.g. \"218 mi\").")
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Vehicle")
    var vehicle: VehicleEntity

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        // Just re-uses the rangeText we already formatted on the
        // entity at fetch time — no need to round-trip through the
        // container.
        return .result(value: vehicle.rangeText)
    }
}

// MARK: - Helper Functions

/// Finds the `BBVehicle` (and its account) for a VIN. When several rows
/// share the VIN — duplicates can survive an iCloud merge until the
/// next launch's `cleanupDuplicateVehicles()` — prefer the visible one,
/// then the lowest sort order, so intents act on the car the user sees.
@MainActor
private func resolveVehicle(vin: String, in context: ModelContext) throws -> (BBVehicle, BBAccount) {
    let vehicles = try context.fetch(FetchDescriptor<BBVehicle>())
    let matches = vehicles.filter { $0.vin == vin && $0.account != nil }
    guard let vehicle = matches.min(by: {
        ($0.isHidden ? 1 : 0, $0.sortOrder) < ($1.isHidden ? 1 : 0, $1.sortOrder)
    }), let account = vehicle.account else {
        throw IntentError.vehicleNotFound
    }
    return (vehicle, account)
}

@MainActor
private func performVehicleActionWithVin(
    _ vin: String,
    action: @escaping @MainActor (BBVehicle, BBAccount, ModelContext) async throws -> Void,
) async throws {
    let modelContainer = try createSharedModelContainer(enableCloudKit: false)
    let context = ModelContext(modelContainer)

    let (vehicle, account) = try resolveVehicle(vin: vin, in: context)
    try await KiaVehicleHTTP.$userControl.withValue(true) { try await action(vehicle, account, context) }
}

/// Runs `action` against the vehicle that owns climate preset `presetId`.
/// The preset is looked up directly rather than via the VIN so the
/// command targets the exact record the user picked the preset from —
/// with duplicate vehicle rows, a VIN lookup could land on the other
/// copy, fail to find the preset there, and silently fall back to that
/// copy's selected preset. Falls back to the VIN for the synthetic
/// "Default" entity, whose id is a vehicle id rather than a preset id;
/// `action` then receives a nil preset.
@MainActor
private func performVehicleActionWithPreset(
    _ presetId: UUID,
    fallbackVin vin: String,
    action: @escaping @MainActor (BBVehicle, ClimatePreset?, BBAccount, ModelContext) async throws -> Void,
) async throws {
    let modelContainer = try createSharedModelContainer(enableCloudKit: false)
    let context = ModelContext(modelContainer)

    let descriptor = FetchDescriptor<ClimatePreset>(predicate: #Predicate { $0.id == presetId })
    if let preset = try context.fetch(descriptor).first,
       let vehicle = preset.vehicle, vehicle.vin == vin,
       let account = vehicle.account {
        try await KiaVehicleHTTP.$userControl.withValue(true) { try await action(vehicle, preset, account, context) }
        return
    }

    let (vehicle, account) = try resolveVehicle(vin: vin, in: context)
    guard presetId == vehicle.id else { throw IntentError.noPresetSelected }
    try await KiaVehicleHTTP.$userControl.withValue(true) { try await action(vehicle, nil, account, context) }
}

public func refreshWidgets() {
    WidgetCenter.shared.reloadAllTimelines()
}

private func sendNotification(title: String, body: String) async {
    #if canImport(UserNotifications) && !os(watchOS)
        // Check if notifications are enabled in settings
        let notificationsEnabled = await MainActor.run {
            AppSettings.shared.notificationsEnabled
        }

        guard notificationsEnabled else {
            BBLogger.info(.push, "Notifications: Notifications disabled in settings")
            return
        }

        do {
            let center = UNUserNotificationCenter.current()

            // Check permission first
            let notificationSettings = await center.notificationSettings()
            guard notificationSettings.authorizationStatus == .authorized else {
                BBLogger.error(.push, "Notifications: Not authorized")
                return
            }

            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default

            let request = UNNotificationRequest(
                identifier: UUID().uuidString,
                content: content,
                trigger: nil,
            )

            try await center.add(request)
            BBLogger.info(.push, "Notifications: Sent: \(title)")
        } catch {
            BBLogger.error(.push, "Notifications: Failed to send: \(error)")
        }
    #else
        BBLogger.info(.push, "Notifications: Notifications not available on this platform")
    #endif
}

// MARK: - Control Center Configuration Intents

struct LockVehicleControlIntent: ControlConfigurationIntent {
    static let title: LocalizedStringResource = "Lock Vehicle"
    static let description = IntentDescription("Lock your vehicle")
    static let openAppWhenRun: Bool = false
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresLocalDeviceAuthentication }

    @Parameter(
        title: "Vehicle",
        description: "Select the vehicle to lock"
    )
    var vehicle: VehicleEntity?

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let vehicle else {
            throw IntentError.noVehicleSelected
        }
        let targetVin = vehicle.vin
        let vehicleName = vehicle.displayName

        // Optimistically surface the request on the widget right away,
        // before the (possibly slow) command round-trips. Claiming the slot
        // also collapses a duplicate delivery of this intent (#94).
        guard WidgetCommandStatus.beginCommand("Lock", vin: targetVin) else {
            BBLogger.info(.intent, "LockVehicleIntent: duplicate lock for \(targetVin.prefix(8)), ignoring")
            return .result(dialog: "Lock request already sent to \(vehicleName)")
        }
        WidgetCenter.shared.reloadAllTimelines()

        var transmission: String?
        do {
            try await performVehicleActionWithVin(targetVin) { bbVehicle, account, context in
                try await account.lockVehicle(bbVehicle, modelContext: context)
                if bbVehicle.isChinaKia { transmission = account.chinaTransmissionMessage }
            }
        } catch {
            // 控制中心/快捷指令里 throw 不会给用户任何可见反馈，必须显式通知
            if let apiError = error as? APIError,
               apiError.errorType == .statusVerificationTimeout {
                await sendNotification(title: "上锁失败（待确认）", body: "命令已发送，车辆暂未回报状态")
            } else {
                await sendNotification(title: "上锁失败", body: error.localizedDescription)
            }
            WidgetCommandStatus.clear(vin: targetVin)
            WidgetCenter.shared.reloadAllTimelines()
            throw error
        }

        if let transmission {
            WidgetCommandStatus.clear(vin: targetVin)
            WidgetCenter.shared.reloadAllTimelines()
            await sendNotification(title: "远程控制", body: transmission)
            return .result(dialog: "\(transmission)")
        }
        await sendNotification(title: "上锁命令已发送", body: "\(vehicleName)：等待车辆响应")

        WidgetCenter.shared.reloadAllTimelines()
        return .result(dialog: "Lock request sent to \(vehicleName)")
    }
}

struct UnlockVehicleControlIntent: ControlConfigurationIntent {
    static let title: LocalizedStringResource = "Unlock Vehicle"
    static let description = IntentDescription("Unlock your vehicle")
    static let openAppWhenRun: Bool = false
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresLocalDeviceAuthentication }

    @Parameter(
        title: "Vehicle",
        description: "Select the vehicle to unlock"
    )
    var vehicle: VehicleEntity?

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let vehicle else {
            throw IntentError.noVehicleSelected
        }
        let targetVin = vehicle.vin
        let vehicleName = vehicle.displayName

        guard WidgetCommandStatus.beginCommand("Unlock", vin: targetVin) else {
            BBLogger.info(.intent, "UnlockVehicleIntent: duplicate unlock for \(targetVin.prefix(8)), ignoring")
            return .result(dialog: "Unlock request already sent to \(vehicleName)")
        }
        WidgetCenter.shared.reloadAllTimelines()

        var transmission: String?
        do {
            try await performVehicleActionWithVin(targetVin) { bbVehicle, account, context in
                try await account.unlockVehicle(bbVehicle, modelContext: context)
                if bbVehicle.isChinaKia { transmission = account.chinaTransmissionMessage }
            }
        } catch {
            // 控制中心/快捷指令里 throw 不会给用户任何可见反馈，必须显式通知
            if let apiError = error as? APIError,
               apiError.errorType == .statusVerificationTimeout {
                await sendNotification(title: "解锁失败（待确认）", body: "命令已发送，车辆暂未回报状态")
            } else {
                await sendNotification(title: "解锁失败", body: error.localizedDescription)
            }
            WidgetCommandStatus.clear(vin: targetVin)
            WidgetCenter.shared.reloadAllTimelines()
            throw error
        }

        if let transmission {
            WidgetCommandStatus.clear(vin: targetVin)
            WidgetCenter.shared.reloadAllTimelines()
            await sendNotification(title: "远程控制", body: transmission)
            return .result(dialog: "\(transmission)")
        }
        await sendNotification(title: "解锁命令已发送", body: "\(vehicleName)：等待车辆响应")

        WidgetCenter.shared.reloadAllTimelines()
        return .result(dialog: "Unlock request sent to \(vehicleName)")
    }
}

struct StartClimateControlIntent: ControlConfigurationIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "启动智能场景"
    static let description = IntentDescription("Start climate control for your vehicle")
    static let openAppWhenRun: Bool = false
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresLocalDeviceAuthentication }

    @Parameter(title: "智能场景", description: "远程启动时使用的空调设置")
    var preset: ClimatePresetEntity?

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let preset else {
            throw IntentError.noPresetSelected
        }

        try await requestConfirmation(actionName: .run, dialog: "「\(preset.presetName)」将远程启动「\(preset.vehicleName)」的发动机。请确认车辆在室外通风处，车内无人及宠物。")
        let presetId = preset.id
        let presetName = preset.presetName
        let presetIcon = preset.presetIcon
        let targetVin = preset.vehicleVin

        guard WidgetCommandStatus.beginCommand("Start Climate", vin: targetVin) else {
            BBLogger.info(.intent, "StartClimateIntent: duplicate start for \(targetVin.prefix(8)), ignoring")
            return .result(dialog: "Climate start request already sent to \(preset.vehicleName)")
        }
        WidgetCenter.shared.reloadAllTimelines()

        var transmission: String?
        do {
            try await performVehicleActionWithPreset(presetId, fallbackVin: targetVin) { bbVehicle, climatePreset, account, context in
                try await account.startClimate(
                    bbVehicle,
                    options: climatePreset?.climateOptions,
                    modelContext: context,
                    presetName: presetName,
                    presetIcon: presetIcon
                )
                if bbVehicle.isChinaKia { transmission = account.chinaTransmissionMessage }
            }
        } catch {
            // 控制中心/快捷指令里 throw 不会给用户任何可见反馈，必须显式通知
            if let apiError = error as? APIError,
               apiError.errorType == .statusVerificationTimeout {
                await sendNotification(title: "启动空调失败（待确认）", body: "命令已发送，车辆暂未回报状态")
            } else {
                await sendNotification(title: "启动空调失败", body: error.localizedDescription)
            }
            WidgetCommandStatus.clear(vin: targetVin)
            WidgetCenter.shared.reloadAllTimelines()
            throw error
        }

        if let transmission {
            WidgetCommandStatus.clear(vin: targetVin)
            WidgetCenter.shared.reloadAllTimelines()
            await sendNotification(title: "远程控制", body: transmission)
            return .result(dialog: "\(transmission)")
        }
        await sendNotification(title: "空调启动命令已发送", body: "\(preset.vehicleName)：等待车辆响应")

        WidgetCenter.shared.reloadAllTimelines()
        return .result(dialog: "Climate start request sent to \(preset.vehicleName)")
    }
}

struct StopClimateControlIntent: ControlConfigurationIntent {
    static let title: LocalizedStringResource = "Stop Climate Control"
    static let description = IntentDescription("Stop climate control for your vehicle")
    static let openAppWhenRun: Bool = false
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresLocalDeviceAuthentication }

    @Parameter(
        title: "Vehicle",
        description: "Select the vehicle to stop climate control"
    )
    var vehicle: VehicleEntity?

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let vehicle else {
            throw IntentError.noVehicleSelected
        }
        let targetVin = vehicle.vin
        let vehicleName = vehicle.displayName

        guard WidgetCommandStatus.beginCommand("Stop Climate", vin: targetVin) else {
            BBLogger.info(.intent, "StopClimateIntent: duplicate stop for \(targetVin.prefix(8)), ignoring")
            return .result(dialog: "Climate stop request already sent to \(vehicleName)")
        }
        WidgetCenter.shared.reloadAllTimelines()

        var transmission: String?
        do {
            try await performVehicleActionWithVin(targetVin) { bbVehicle, account, context in
                try await account.stopClimate(bbVehicle, modelContext: context)
                if bbVehicle.isChinaKia { transmission = account.chinaTransmissionMessage }
            }
        } catch {
            // 控制中心/快捷指令里 throw 不会给用户任何可见反馈，必须显式通知
            if let apiError = error as? APIError,
               apiError.errorType == .statusVerificationTimeout {
                await sendNotification(title: "关闭空调失败（待确认）", body: "命令已发送，车辆暂未回报状态")
            } else {
                await sendNotification(title: "关闭空调失败", body: error.localizedDescription)
            }
            WidgetCommandStatus.clear(vin: targetVin)
            WidgetCenter.shared.reloadAllTimelines()
            throw error
        }

        if let transmission {
            WidgetCommandStatus.clear(vin: targetVin)
            WidgetCenter.shared.reloadAllTimelines()
            await sendNotification(title: "远程控制", body: transmission)
            return .result(dialog: "\(transmission)")
        }
        await sendNotification(title: "空调关闭命令已发送", body: "\(vehicleName)：等待车辆响应")

        WidgetCenter.shared.reloadAllTimelines()
        return .result(dialog: "Climate stop request sent to \(vehicleName)")
    }
}

// MARK: - Surround View

struct RequestSurroundViewCaptureIntent: AppIntent {
    static let title: LocalizedStringResource = "Request Surround View Capture"
    // A single literal, not a concatenation: IntentDescription takes a
    // LocalizedStringResource, which only a literal can satisfy.
    static let description = IntentDescription(
        "Ask your vehicle to take a fresh set of surround view photos, ready in a minute or two."
    )
    static let openAppWhenRun: Bool = false
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresLocalDeviceAuthentication }

    @Parameter(title: "Vehicle", description: "The vehicle to photograph")
    var vehicle: VehicleEntity

    init() {}

    init(vehicle: VehicleEntity) {
        self.vehicle = vehicle
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let vehicleName = vehicle.displayName

        try await performVehicleActionWithVin(vehicle.vin) { bbVehicle, account, context in
            // Initialize before asking about the capability: it reads
            // through to the API client, which is nil (and would answer
            // "unsupported") until login has happened.
            try await account.initialize(modelContext: context)

            guard bbVehicle.showsSurroundView else {
                throw IntentError.surroundViewUnsupported
            }
            // Showing the gallery and asking for a new capture are
            // separate capabilities — Kia can do the first but not the
            // second — so requesting needs its own gate.
            guard account.supportsSurroundViewCapture else {
                throw IntentError.surroundViewCaptureUnsupported
            }

            try await account.requestSurroundViewCapture(for: bbVehicle, modelContext: context)
        }

        await sendNotification(
            title: "Surround View Requested",
            body: "Surround view images have been requested for \(vehicleName). Please wait 1-2 minutes."
        )

        // Deliberately returns as soon as the vehicle accepts the
        // request rather than polling for the images: a Shortcut that
        // sat blocked for two minutes would look hung, and Siri would
        // time out well before the photos landed.
        return .result(
            dialog: "Surround view images have been requested for \(vehicleName). Please wait 1-2 minutes."
        )
    }
}

/// Control Center variant of `RequestSurroundViewCaptureIntent`.
///
/// Separate because a control's vehicle is configured once when the
/// control is added, so the parameter has to be optional — the same
/// split every other command here uses (`StartChargeControlIntent` vs
/// `StartChargeIntent`).
struct RequestSurroundViewControlIntent: ControlConfigurationIntent {
    static let title: LocalizedStringResource = "Request Surround View"
    static let description = IntentDescription("Ask your vehicle to take a fresh set of surround view photos")
    static let openAppWhenRun: Bool = false
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresLocalDeviceAuthentication }

    @Parameter(title: "Vehicle", description: "Select the vehicle to photograph")
    var vehicle: VehicleEntity?

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let vehicle else {
            throw IntentError.noVehicleSelected
        }
        let targetVin = vehicle.vin
        let vehicleName = vehicle.displayName

        // A capture is slow and rate-limited at the vehicle, so a
        // double-press must not queue a second one.
        guard WidgetCommandStatus.beginCommand("Surround View", vin: targetVin) else {
            BBLogger.info(.intent, "SurroundViewIntent: duplicate request for \(targetVin.prefix(8)), ignoring")
            return .result(dialog: "Surround view already requested for \(vehicleName)")
        }

        do {
            try await performVehicleActionWithVin(targetVin) { bbVehicle, account, context in
                try await account.initialize(modelContext: context)

                guard bbVehicle.showsSurroundView else {
                    throw IntentError.surroundViewUnsupported
                }
                guard account.supportsSurroundViewCapture else {
                    throw IntentError.surroundViewCaptureUnsupported
                }

                try await account.requestSurroundViewCapture(for: bbVehicle, modelContext: context)
            }
        } catch {
            WidgetCommandStatus.clear(vin: targetVin)
            throw error
        }

        await sendNotification(
            title: "Surround View Requested",
            body: "Surround view images have been requested for \(vehicleName). Please wait 1-2 minutes."
        )

        return .result(
            dialog: "Surround view images have been requested for \(vehicleName). Please wait 1-2 minutes."
        )
    }
}

/// Which camera a Shortcut wants back.
///
/// A mirror of `SurroundViewCameraPosition` because `AppEnum` conformance
/// has to carry `LocalizedStringResource` display names, which don't
/// belong in BetterBlueKit.
enum SurroundViewCameraAppEnum: String, AppEnum {
    case topDown, front, rear, left, right, composite

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Camera")

    static let caseDisplayRepresentations: [SurroundViewCameraAppEnum: DisplayRepresentation] = [
        .topDown: "Top-Down",
        .front: "Front",
        .rear: "Rear",
        .left: "Left",
        .right: "Right",
        .composite: "All Cameras"
    ]

    var position: SurroundViewCameraPosition {
        switch self {
        case .topDown: .topDown
        case .front: .front
        case .rear: .rear
        case .left: .left
        case .right: .right
        case .composite: .composite
        }
    }
}

/// Returns the newest surround-view image the server is holding, as a
/// file a Shortcut can save, share, or send on.
///
/// Reads only — it never asks the vehicle to shoot, so it's cheap and
/// safe to run on a schedule. Pair it with `RequestSurroundViewControlIntent`
/// in a Shortcut to take a fresh set first.
struct GetSurroundViewImageIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Surround View Image"
    static let description = IntentDescription(
        "Get the most recent surround view image your vehicle uploaded, without taking a new one."
    )
    static let openAppWhenRun: Bool = false
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresLocalDeviceAuthentication }

    @Parameter(title: "Vehicle", description: "The vehicle to read images from")
    var vehicle: VehicleEntity

    @Parameter(title: "Camera", description: "Which camera to return", default: .topDown)
    var camera: SurroundViewCameraAppEnum

    init() {}

    init(vehicle: VehicleEntity, camera: SurroundViewCameraAppEnum = .topDown) {
        self.vehicle = vehicle
        self.camera = camera
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog {
        let vehicleName = vehicle.displayName
        var captures: [SurroundViewCapture] = []

        try await performVehicleActionWithVin(vehicle.vin) { bbVehicle, account, context in
            try await account.initialize(modelContext: context)

            guard bbVehicle.showsSurroundView else {
                throw IntentError.surroundViewUnsupported
            }

            captures = try await account.fetchSurroundViewCaptures(for: bbVehicle, modelContext: context)
        }

        guard let capture = captures.first else {
            throw IntentError.noSurroundViewCaptures
        }

        // `.composite` means "whatever the payload gave us whole", which
        // is exactly the uncropped frame.
        let position: SurroundViewCameraPosition? = camera == .composite ? nil : camera.position
        guard let data = camera == .composite
            ? capture.frames.first
            : SurroundViewRendering.jpegData(in: capture, position: position) else {
            throw IntentError.noSurroundViewCaptures
        }

        let stamp = capture.capturedAt.map {
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd-HHmmss"
            return formatter.string(from: $0)
        } ?? "latest"

        let file = IntentFile(
            data: data,
            filename: "\(vehicleName)-surround-\(camera.rawValue)-\(stamp).jpg",
            type: .jpeg
        )

        return .result(value: file, dialog: "Here's the latest surround view image for \(vehicleName)")
    }
}

// MARK: - Directions

/// Maps app choices for `GetDirectionsToVehicleIntent`. Mirrors the
/// in-app `MapApp` menu, but every case resolves to a universal link
/// (`OpenURLIntent` can't open custom schemes like `maps://`) — an
/// uninstalled app falls back to its website rather than failing.
enum DirectionsMapAppEnum: String, AppEnum {
    case appleMaps, googleMaps, waze

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Maps App")

    static let caseDisplayRepresentations: [DirectionsMapAppEnum: DisplayRepresentation] = [
        .appleMaps: "Apple Maps",
        .googleMaps: "Google Maps",
        .waze: "Waze"
    ]

    func directionsURL(latitude: Double, longitude: Double) -> URL? {
        let destination = "\(latitude),\(longitude)"
        switch self {
        case .appleMaps:
            return URL(string: "https://maps.apple.com/?daddr=\(destination)")
        case .googleMaps:
            return URL(string: "https://www.google.com/maps/dir/?api=1&destination=\(destination)")
        case .waze:
            return URL(string: "https://waze.com/ul?ll=\(destination)&navigate=yes")
        }
    }
}

/// Opens directions to the vehicle's last reported location.
///
/// Reads the stored location only — it never wakes the vehicle. Put
/// `RefreshVehicleStatusIntent` ahead of it in a Shortcut when the
/// position needs to be current.
struct GetDirectionsToVehicleIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Directions to Vehicle"
    static let description = IntentDescription(
        "Open directions to your vehicle's last known location in the maps app of your choice."
    )
    static let openAppWhenRun: Bool = false
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresLocalDeviceAuthentication }

    @Parameter(title: "Vehicle", description: "The vehicle to navigate to")
    var vehicle: VehicleEntity

    @Parameter(title: "Maps App", description: "Which app to open directions in", default: .appleMaps)
    var mapApp: DirectionsMapAppEnum

    static var parameterSummary: some ParameterSummary {
        Summary("Get directions to \(\.$vehicle) in \(\.$mapApp)")
    }

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & OpensIntent {
        let context = ModelContext(try createSharedModelContainer(enableCloudKit: false))
        let bbVehicle = try fetchBBVehicle(forVin: vehicle.vin, context: context)

        guard let location = bbVehicle.location, location.hasCoordinates,
              let url = mapApp.directionsURL(latitude: location.latitude, longitude: location.longitude)
        else {
            throw IntentError.locationUnavailable
        }

        return .result(opensIntent: OpenURLIntent(url))
    }
}

// MARK: - Intent Errors

enum IntentError: Swift.Error, LocalizedError {
    case vehicleNotFound
    case accountNotFound
    case refreshFailed(String)
    case noVehicleSelected
    case noPresetSelected
    case surroundViewUnsupported
    case surroundViewCaptureUnsupported
    case noSurroundViewCaptures
    case locationUnavailable

    var errorDescription: String? {
        switch self {
        case .vehicleNotFound:
            "Vehicle not found"
        case .accountNotFound:
            "Account not found for vehicle"
        case let .refreshFailed(message):
            "Failed to refresh vehicle status: \(message)"
        case .noVehicleSelected:
            "Please edit this control and select a vehicle before using it"
        case .noPresetSelected:
            "Please select a climate preset"
        case .surroundViewUnsupported:
            "Surround view isn't supported by this vehicle"
        case .surroundViewCaptureUnsupported:
            "This service can show surround view photos your vehicle has already taken, but can't ask "
                + "for a new one. Start a capture from the brand's own app."
        case .noSurroundViewCaptures:
            "No surround view images are available yet — request a capture first"
        case .locationUnavailable:
            "This vehicle hasn't reported a location yet — refresh its status and try again"
        }
    }
}

#if os(iOS)
enum K5RemoteAction: String, AppEnum {
    case lock, unlock, engine, climate, stop, horn, light, lowBeam, cool, heat, windowOpen, windowClose, trunk
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "常用功能"
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .lock: "车门上锁", .unlock: "车门解锁", .engine: "启动引擎",
        .climate: "启动智能场景", .stop: "远程熄火", .horn: "闪灯鸣笛", .light: "闪灯", .lowBeam: "近光灯鸣笛",
        .cool: "急速降温", .heat: "急速升温", .windowOpen: "打开车窗", .windowClose: "关闭车窗", .trunk: "解锁后备箱"
    ]

    var label: String {
        switch self {
        case .lock: "车门上锁"
        case .unlock: "车门解锁"
        case .engine: "启动引擎"
        case .climate: "启动智能场景"
        case .stop: "远程熄火"
        case .horn: "闪灯鸣笛"
        case .light: "闪灯"
        case .lowBeam: "近光灯鸣笛"
        case .cool: "急速降温"
        case .heat: "急速升温"
        case .windowOpen: "打开车窗"
        case .windowClose: "关闭车窗"
        case .trunk: "解锁后备箱"
        }
    }

    @MainActor
    func submit(_ target: VehicleEntity, presetID: UUID? = nil) async throws -> IntentDialog {
        let container = try createSharedModelContainer(enableCloudKit: false)
        let context = ModelContext(container)
        guard let car = try context.fetch(FetchDescriptor<BBVehicle>()).first(where: {
            !$0.isHidden && $0.id == target.id && $0.vin == target.vin && $0.fuelType == .gas
        }), let account = car.account, account.brandEnum == .kia, account.regionEnum == .china else {
            throw IntentError.vehicleNotFound
        }
        let command: VehicleCommand
        switch self {
        case .lock: command = .lock
        case .unlock: command = .unlock
        case .engine:
            var options = ClimateOptions(preferredUnits: .celsius)
            options.climate = false
            command = .startClimate(options)
        case .climate:
            let presets = car.safeClimatePresets
            let preset = presets.first { $0.id == presetID }
            guard presetID == nil || presetID == car.id || preset != nil else { throw IntentError.noPresetSelected }
            let options = (preset ?? presets.first(where: { $0.isSelected }) ?? presets.first)?.climateOptions
                ?? ClimateOptions(preferredUnits: .celsius)
            command = .startClimate(options)
        case .stop: command = .stopClimate
        case .horn: command = .hornAndLights
        case .light: command = .flashLights
        case .lowBeam:
            try await KiaVehicleHTTP.$userControl.withValue(true) {
                try await account.lowBeamAndHorn(car, modelContext: context)
            }
            return "\(account.chinaTransmissionMessage)"
        case .cool, .heat:
            command = .startClimate((self == .cool ? KiaClimateScene.cool : .heat).options())
        case .windowOpen, .windowClose, .trunk:
            let profile = try await account.fetchChinaVehicleProfile(vin: car.vin, modelContext: context)
            let options = profile.vehicleOption["tmuInfo"]?.objectValue?["remoteServiceOption"]?.objectValue
            if self == .trunk {
                guard options?["remoteTrunk"]?.intValue == 1 else {
                    throw APIError(message: "当前车辆不支持远程解锁后备箱")
                }
                command = .unlockTrunk
            } else {
                guard profile.supportsWindowOpenClose == true else {
                    throw APIError(message: "当前车辆不支持远程开关车窗")
                }
                command = self == .windowOpen ? .openWindows : .closeWindows
            }
        }
        let outcome = try await KiaVehicleHTTP.$userControl.withValue(true) {
            try await account.sendCommand(for: car, command: command, modelContext: context)
        }
        switch outcome {
        case .accepted: return "\(account.chinaTransmissionMessage)"
        case .confirmed: return "车辆已确认「\(label)」。"
        }
    }
}

// Execute in the app process so a display-only Keychain snapshot never needs credentials.
struct K5WidgetRemoteIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "锁屏遥控"
    static let isDiscoverable = false
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresLocalDeviceAuthentication }
    @Parameter(title: "车辆") var vehicle: VehicleEntity
    @Parameter(title: "常用功能") var action: K5RemoteAction

    init() {}
    @Parameter(title: "智能场景") var scene: ClimatePresetEntity?
    init(vehicle: VehicleEntity, action: K5RemoteAction, scene: ClimatePresetEntity? = nil) {
        self.vehicle = vehicle
        self.action = action
        self.scene = scene
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        do {
            if [.cool, .heat, .climate, .engine].contains(action) {
                let name = action == .climate ? scene?.presetName ?? action.label : action.label
                try await requestConfirmation(actionName: .run, dialog: "「\(name)」将远程启动「\(vehicle.displayName)」的发动机。请确认车辆在室外通风处，车内无人及宠物。")
            }
            let dialog = try await action.submit(vehicle, presetID: action == .climate ? scene?.id : nil)
            return .result(dialog: dialog)
        } catch {
            await sendNotification(title: "遥控请求失败", body: error.localizedDescription)
            throw error
        }
    }
}

// MARK: - Siri


struct K5EngineStartIntent: AppIntent {
    static let title: LocalizedStringResource = "启动引擎"
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresLocalDeviceAuthentication }
    @Parameter(title: "车辆") var message: VehicleEntity
    @Parameter(title: "确认备注") var subMessage: String?

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let detail = subMessage ?? ""
        try await requestConfirmation(actionName: .run, dialog: "对「\(message.displayName)」执行「启动引擎」？\(detail)")
        let response = try await K5RemoteAction.engine.submit(message)
        return .result(dialog: response)
    }
}

struct K5ClimateStartIntent: AppIntent {
    static let title: LocalizedStringResource = "开启空调"
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresLocalDeviceAuthentication }
    @Parameter(title: "车辆") var message: VehicleEntity
    @Parameter(title: "智能场景") var subMessage: ClimatePresetEntity?

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let detail = subMessage?.presetName ?? "默认空调设置"
        try await requestConfirmation(actionName: .run, dialog: "「\(detail)」将远程启动「\(message.displayName)」的发动机。请确认车辆在室外通风处，车内无人及宠物。")
        let response = try await K5RemoteAction.climate.submit(message, presetID: subMessage?.id)
        return .result(dialog: response)
    }
}

struct K5DoorLockIntent: AppIntent {
    static let title: LocalizedStringResource = "车门上锁"
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresLocalDeviceAuthentication }
    @Parameter(title: "车辆") var message: VehicleEntity
    @Parameter(title: "确认备注") var subMessage: String?

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let detail = subMessage ?? ""
        try await requestConfirmation(actionName: .run, dialog: "对「\(message.displayName)」执行「车门上锁」？\(detail)")
        let response = try await K5RemoteAction.lock.submit(message)
        return .result(dialog: response)
    }
}

struct K5DoorUnLockIntent: AppIntent {
    static let title: LocalizedStringResource = "车门解锁"
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresLocalDeviceAuthentication }
    @Parameter(title: "车辆") var message: VehicleEntity
    @Parameter(title: "确认备注") var subMessage: String?

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let detail = subMessage ?? ""
        try await requestConfirmation(actionName: .run, dialog: "对「\(message.displayName)」执行「车门解锁」？\(detail)")
        let response = try await K5RemoteAction.unlock.submit(message)
        return .result(dialog: response)
    }
}

struct K5LightAndHornIntent: AppIntent {
    static let title: LocalizedStringResource = "闪灯鸣笛"
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresLocalDeviceAuthentication }
    @Parameter(title: "车辆") var message: VehicleEntity
    @Parameter(title: "确认备注") var subMessage: String?

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let detail = subMessage ?? ""
        try await requestConfirmation(actionName: .run, dialog: "对「\(message.displayName)」执行「闪灯鸣笛」？\(detail)")
        let response = try await K5RemoteAction.horn.submit(message)
        return .result(dialog: response)
    }
}

struct K5LightIntent: AppIntent {
    static let title: LocalizedStringResource = "闪灯"
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresLocalDeviceAuthentication }
    @Parameter(title: "车辆") var message: VehicleEntity
    @Parameter(title: "确认备注") var subMessage: String?

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let detail = subMessage ?? ""
        try await requestConfirmation(actionName: .run, dialog: "对「\(message.displayName)」执行「闪灯」？\(detail)")
        let response = try await K5RemoteAction.light.submit(message)
        return .result(dialog: response)
    }
}

struct K5LightAndHornLowBeamIntent: AppIntent {
    static let title: LocalizedStringResource = "近光灯鸣笛"
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresLocalDeviceAuthentication }
    @Parameter(title: "车辆") var message: VehicleEntity
    @Parameter(title: "确认备注") var subMessage: String?

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let detail = subMessage ?? ""
        try await requestConfirmation(actionName: .run, dialog: "对「\(message.displayName)」执行「近光灯鸣笛」？\(detail)")
        let response = try await K5RemoteAction.lowBeam.submit(message)
        return .result(dialog: response)
    }
}

#endif
