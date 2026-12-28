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
        TypeDisplayRepresentation(name: "活动类型")
    }

    public static var caseDisplayRepresentations: [LiveActivityType: DisplayRepresentation] {
        [
            .climate: DisplayRepresentation(title: "远程空调"),
            .none: DisplayRepresentation(title: "无")
        ]
    }

    public static var allCases: [LiveActivityType] {
        [.climate, .none]
    }
}

// MARK: - Live Activity Intents

struct StopLiveActivityIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "停止远程启动或结束调试"
    static let description = IntentDescription("停止远程启动或结束调试活动")

    @Parameter(title: "VIN")
    var vin: String

    @Parameter(title: "车辆标识")
    var vehicleID: String?

    @Parameter(title: "活动类型")
    var activityType: LiveActivityType

    init() {
        vin = ""
        activityType = .none
    }

    init(vin: String, vehicleID: UUID, activityType: LiveActivityType) {
        self.vin = vin
        self.vehicleID = vehicleID.uuidString
        self.activityType = activityType
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard !BBAccount.offlineReview else { throw CancellationError() }
        #if canImport(ActivityKit)
        do {
            let id = vehicleID.flatMap(UUID.init(uuidString:))
            guard !vin.isEmpty, vehicleID == nil || id != nil,
                  let existingActivity = LiveActivityManager.activity(forVIN: vin, vehicleId: id),
                  existingActivity.content.state.activityType == activityType,
                  existingActivity.attributes.vin == vin || existingActivity.content.state.status.vin == vin else {
                throw IntentError.vehicleNotFound
            }
            // Existing activity attributes have no account UUID. Treat these
            // as legacy identities and require an unambiguous live binding.
            let target = try WidgetTarget(WidgetVehicleIdentity(
                vehicleID: existingActivity.attributes.vehicleId, vin: vin, accountID: nil, isSimulated: nil
            ))
            switch activityType {
            case .climate:
                BBLogger.info(.intent, "StopLiveActivityIntent: Stopping climate...")
                try await target.send(.stopClimate)
            case .charging:
                break
            case .debug:
                BBLogger.info(.intent, "StopLiveActivityIntent: Stopping debug activity...")
                target.car.debugLiveActivity = false
                try target.store.context.save()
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
            case .climate: actionName = "空调"
            case .charging: return .result()
            case .debug: actionName = "调试"
            case .none: actionName = "活动"
            }
            await sendNotification(title: "停止\(actionName)指令已发送", body: "车辆：\(target.vehicleName)")

        } catch {
            await sendNotification(title: "停止请求未完成", body: error.localizedDescription)
            throw error
        }

        return .result()
        #else
        return .result()
        #endif
    }
}

private extension VehicleEntity {
    var reportDescription: String {
        let presence = VehiclePresenceResolver.presence(lastReportedAt: lastUpdated, engineOn: engineOn)
        return [presence.widgetWarning, lastUpdated.map { "车辆上报于" + ChinaDisplayTime.compact($0) }]
            .compactMap { $0 }.joined(separator: "，")
    }
}

struct RefreshVehicleStatusIntent: AppIntent {
    static let title: LocalizedStringResource = "刷新车辆状态"
    static let description = IntentDescription("手动读取车辆状态，车辆上报时间可能保持不变。")
    static let openAppWhenRun: Bool = false

    @Parameter(title: "车辆", description: "要刷新的车辆")
    var vehicle: VehicleEntity

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<VehicleEntity> & ProvidesDialog {
        let updatedVehicle: VehicleEntity
        do {
            updatedVehicle = try await WidgetTarget(vehicle.identity).refresh()
        } catch is CancellationError {
            throw IntentError.refreshFailed("读取已取消或未获允许")
        } catch IntentError.refreshFailed(let reason) {
            throw IntentError.refreshFailed(reason)
        } catch {
            throw IntentError.refreshFailed(error.localizedDescription)
        }
        WidgetCenter.shared.reloadAllTimelines()

        return .result(
            value: updatedVehicle,
            dialog: "\(updatedVehicle.displayName)，\(updatedVehicle.reportDescription)，\(updatedVehicle.rangeText)"
        )
    }
}

struct GetVehicleStatusIntent: AppIntent {
    static let title: LocalizedStringResource = "获取车辆状态"
    static let description = IntentDescription("读取上次保存的车辆状态。")
    static let openAppWhenRun: Bool = false

    @Parameter(title: "车辆", description: "要查看的车辆")
    var vehicle: VehicleEntity

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<VehicleEntity> & ProvidesDialog {
        let target = try WidgetTarget(vehicle.identity)
        let bbVehicle = target.car
        let statusEntity = target.entity
        var components = [statusEntity.displayName, statusEntity.reportDescription]
        let presence = VehiclePresenceResolver.presence(
            lastReportedAt: statusEntity.lastUpdated, engineOn: statusEntity.engineOn
        )
        if presence == .live {
            components.append(statusEntity.isLocked.map { $0 ? "车门已上锁" : "车门未上锁" } ?? "锁态未知")
            components.append(statusEntity.isClimateOn.map { $0 ? "空调已开" : "空调已关" } ?? "空调未知")
            if statusEntity.isClimateOn == true,
               let target = bbVehicle.reportedSetPoint(in: AppSettings.liveTemperatureUnit()) {
                components.append("设定温度 " + target)
            }
        }
        components.append("续航 " + (statusEntity.displayRange ?? "未知"))
        components.append("油量 " + (statusEntity.displayFuel ?? "未知"))
        let statusText = components.joined(separator: "，")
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
// search for the door lock or climate state directly.
//
// None of these refresh the vehicle status — they read the
// SwiftData-cached value. A manual cloud snapshot can still contain
// the same vehicle report as before.

struct IsVehicleLockedIntent: AppIntent {
    static let title: LocalizedStringResource = "车门是否已上锁"
    static let description = IntentDescription("读取上次保存的车锁状态。未上锁或状态未知时返回否。")
    static let openAppWhenRun: Bool = false

    @Parameter(title: "车辆")
    var vehicle: VehicleEntity

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Bool> {
        let target = try WidgetTarget(vehicle.identity)
        return .result(value: target.car.lockStatus == .locked)
    }
}

struct IsClimateOnIntent: AppIntent {
    static let title: LocalizedStringResource = "空调是否已开启"
    static let description = IntentDescription("读取上次保存的空调状态。缺少空调数据时返回否。")
    static let openAppWhenRun: Bool = false

    @Parameter(title: "车辆")
    var vehicle: VehicleEntity

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Bool> {
        let target = try WidgetTarget(vehicle.identity)
        return .result(value: target.car.climateStatus?.airControlOn ?? false)
    }
}

struct GetVehicleRangeIntent: AppIntent {
    static let title: LocalizedStringResource = "获取剩余续航"
    static let description = IntentDescription("读取上次保存的续航及距离单位。")
    static let openAppWhenRun: Bool = false

    @Parameter(title: "车辆")
    var vehicle: VehicleEntity

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let target = try WidgetTarget(vehicle.identity)
        return .result(value: target.entity.rangeText)
    }
}

// MARK: - Helper Functions

/// Keep the exact rows as well as the public UUIDs. A merge or account
/// replacement during a confirmation must not retarget a pending write.
@MainActor
private struct WidgetTarget {
    let store: WidgetSelectionStore
    let car: BBVehicle
    let account: BBAccount
    let identity: WidgetVehicleIdentity
    let vehicleName: String
    private let vehicleRow, accountRow: PersistentIdentifier
    private let registration, login, username: String
    private let hidden: Bool

    init(_ requested: WidgetVehicleIdentity, in source: WidgetSelectionStore? = nil) throws {
        let store = try source ?? WidgetSelectionStore.open()
        guard let car = store.vehicle(for: requested), let account = car.widgetAccount else {
            throw IntentError.vehicleNotFound
        }
        self.store = store
        self.car = car
        self.account = account
        identity = car.widgetIdentity
        vehicleName = car.displayName
        vehicleRow = car.persistentModelID
        accountRow = account.persistentModelID
        registration = car.regId
        login = account.loginKey
        username = account.username
        hidden = car.isHidden
    }

    var entity: VehicleEntity {
        VehicleEntity(from: car, with: AppSettings.liveDistanceUnit(), allPresets: store.scenes(for: car))
    }

    func requireControl(k5: Bool = false) throws {
        guard !BBAccount.offlineReview,
              account.brand == account.brandEnum.rawValue, account.region == account.regionEnum.rawValue,
              (!account.requiresChinaManualRefresh && account.regionEnum != .china) ||
                  account.canUseChinaServices || account.brandEnum == .fake,
              !k5 || (!car.isHidden && car.fuelType == .gas && account.canUseChinaServices &&
                      !registration.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        else { throw IntentError.vehicleNotFound }
    }

    private func checked(in context: ModelContext, allowWebRepair: Bool = false) throws -> WidgetTarget {
        let next = try WidgetTarget(identity, in: WidgetSelectionStore(context: context))
        guard next.vehicleRow == vehicleRow, next.accountRow == accountRow,
              next.registration == registration, next.username == username,
              next.login == login || (allowWebRepair && next.account.canUseChinaServices),
              next.vehicleName == vehicleName, next.hidden == hidden else { throw IntentError.vehicleNotFound }
        return next
    }

    func preflight(k5: Bool = false, _ validate: (WidgetTarget) throws -> Void = { _ in }) throws {
        try Task.checkCancellation()
        let container = store.context.container
        var contexts = [store.context, ModelContext(container)]
        if appModelContainer === container, container.mainContext.hasChanges {
            contexts.append(container.mainContext)
        }
        for context in contexts {
            let current = try checked(in: context)
            try current.requireControl(k5: k5)
            try validate(current)
        }
    }

    @discardableResult
    func send(_ command: VehicleCommand, k5: Bool = false) async throws -> VehicleCommandOutcome {
        try requireControl(k5: k5)
        return try await KiaVehicleHTTP.$userControl.withValue(true) {
            try await account.sendCommand(for: car, command: command, modelContext: store.context,
                                          preflight: { try preflight(k5: k5) })
        }
    }

    func surroundView(_ action: @MainActor (BBVehicle, BBAccount, ModelContext) async throws -> Void) async throws {
        try requireControl()
        try await KiaVehicleHTTP.$userControl.withValue(true) {
            // Capability checks below use the authenticated client.
            try await account.initialize(modelContext: store.context)
            try preflight()
            try await action(car, account, store.context)
        }
    }

    /// Only an explicit Shortcuts invocation reaches this method. Legacy Web
    /// logins must enter the snapshot path before BBAccount repairs the brand.
    func refresh() async throws -> VehicleEntity {
        let context = store.context
        if account.requiresChinaManualRefresh {
            guard !account.isSimulatedAccount else { throw IntentError.refreshFailed("模拟账号不可读取云端快照") }
            let snapshot = try await account.fetchVehicleStatus(
                for: car, modelContext: context, cached: true, bypassLocalCache: true, singleAttempt: true
            )
            try Task.checkCancellation()
            // Do not overwrite a newer report saved while the request was in flight.
            let current = try checked(in: ModelContext(context.container), allowWebRepair: true)
            guard current.account.canUseChinaServices,
                  current.car.applyFetchedStatus(snapshot) else {
                throw IntentError.refreshFailed("云端快照不可用或早于本地记录")
            }
            try current.store.context.save()
            return current.entity
        }
        try await account.fetchAndUpdateVehicleStatus(
            for: car, modelContext: context, cached: false, forceVehicleListRefresh: true
        )
        return try checked(in: ModelContext(context.container)).entity
    }
}

/// Resolve the real scene before presenting the engine confirmation. The
/// options sent below are the approved value, never BBAccount's nil fallback.
@MainActor
private struct WidgetClimateRequest {
    let target: WidgetTarget
    let preset: ClimatePresetEntity
    let options: ClimateOptions
    private let presetRow: PersistentIdentifier?
    private let k5: Bool

    init(_ selection: ClimatePresetEntity?, vehicle: VehicleEntity? = nil) throws {
        guard let selection else { throw IntentError.noPresetSelected }
        let store = try WidgetSelectionStore.open()
        guard let (car, preset) = store.resolve(selection) else { throw IntentError.noPresetSelected }
        let target = try WidgetTarget(vehicle?.identity ?? car.widgetIdentity, in: store)
        guard target.car === car, !target.account.isSimulatedAccount,
              !car.regId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw IntentError.noPresetSelected
        }
        k5 = vehicle != nil
        try target.requireControl(k5: k5)
        self.target = target
        self.preset = preset
        presetRow = car.safeClimatePresets.first { $0.id == preset.id }?.persistentModelID
        options = preset.options ?? ClimateOptions(preferredUnits: AppSettings.liveTemperatureUnit())
    }

    var confirmation: IntentDialog {
        let summary = target.account.canUseChinaServices ? options.kiaSceneSummary :
            (options.climate ? "启动发动机并开启空调" : "仅启动发动机")
        return "「\(preset.presetName)」将远程启动「\(target.vehicleName)」的发动机。\(summary)。请确认车辆在室外通风处，车内无人及宠物。"
    }

    private func check() throws {
        try target.preflight(k5: k5) { current in
            guard !current.account.isSimulatedAccount,
                  let (car, scene) = current.store.resolve(preset), car === current.car,
                  car.safeClimatePresets.first(where: { $0.id == scene.id })?.persistentModelID == presetRow,
                  (scene.options ?? ClimateOptions(preferredUnits: AppSettings.liveTemperatureUnit())) == options
            else { throw IntentError.noPresetSelected }
        }
    }

    func submit() async throws -> VehicleCommandOutcome {
        try check()
        return try await KiaVehicleHTTP.$userControl.withValue(true) {
            try await target.account.startClimate(
                target.car, options: options, modelContext: target.store.context,
                presetName: preset.presetName, presetIcon: preset.presetIcon,
                preflight: { try check() }
            )
        }
    }
}

/// Control Center may not surface a thrown error to the user.
@MainActor
private func resolveControl(_ vehicle: VehicleEntity) async throws -> WidgetTarget {
    do {
        let target = try WidgetTarget(vehicle.identity)
        try target.requireControl()
        return target
    } catch {
        await sendNotification(title: "请重新选择车辆", body: error.localizedDescription)
        throw error
    }
}

public func refreshWidgets() {
    guard !BBAccount.offlineReview else { return }
    WidgetCenter.shared.reloadAllTimelines()
}

private func sendNotification(title: String, body: String) async {
    guard !BBAccount.offlineReview else { return }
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
    static let title: LocalizedStringResource = "车门上锁"
    static let description = IntentDescription("发送车门上锁请求")
    static let openAppWhenRun: Bool = false
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresLocalDeviceAuthentication }

    @Parameter(
        title: "车辆",
        description: "需要上锁的车辆"
    )
    var vehicle: VehicleEntity?

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let vehicle else {
            throw IntentError.noVehicleSelected
        }
        let target = try await resolveControl(vehicle)
        let vehicleName = target.vehicleName

        // Optimistically surface the request on the widget right away,
        // before the (possibly slow) command round-trips. Claiming the slot
        // also collapses a duplicate delivery of this intent (#94).
        guard WidgetCommandStatus.beginCommand("Lock", for: target.identity) else {
            BBLogger.info(.intent, "LockVehicleIntent: duplicate lock, ignoring")
            return .result(dialog: "「\(vehicleName)」已有上锁请求，未重复发送")
        }
        WidgetCenter.shared.reloadAllTimelines()

        var transmission: String?
        do {
            try await target.send(.lock)
            if target.account.canUseChinaServices { transmission = target.account.chinaTransmissionMessage }
        } catch {
            // 控制中心/快捷指令里 throw 不会给用户任何可见反馈，必须显式通知
            if let apiError = error as? APIError,
               apiError.errorType == .statusVerificationTimeout {
                await sendNotification(title: "上锁结果待确认", body: "命令已发送，车辆暂未回报状态")
            } else {
                await sendNotification(title: "上锁请求失败", body: error.localizedDescription)
            }
            WidgetCommandStatus.clear(for: target.identity)
            WidgetCenter.shared.reloadAllTimelines()
            throw error
        }

        if let transmission {
            WidgetCommandStatus.clear(for: target.identity)
            WidgetCenter.shared.reloadAllTimelines()
            await sendNotification(title: "远程控制", body: transmission)
            return .result(dialog: "\(transmission)")
        }
        await sendNotification(title: "上锁命令已发送", body: "\(vehicleName)：等待车辆响应")

        WidgetCenter.shared.reloadAllTimelines()
        return .result(dialog: "已向「\(vehicleName)」发送上锁请求，等待车辆确认")
    }
}

struct UnlockVehicleControlIntent: ControlConfigurationIntent {
    static let title: LocalizedStringResource = "车门解锁"
    static let description = IntentDescription("发送车门解锁请求")
    static let openAppWhenRun: Bool = false
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresLocalDeviceAuthentication }

    @Parameter(
        title: "车辆",
        description: "需要解锁的车辆"
    )
    var vehicle: VehicleEntity?

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let vehicle else {
            throw IntentError.noVehicleSelected
        }
        let target = try await resolveControl(vehicle)
        let vehicleName = target.vehicleName

        guard WidgetCommandStatus.beginCommand("Unlock", for: target.identity) else {
            BBLogger.info(.intent, "UnlockVehicleIntent: duplicate unlock, ignoring")
            return .result(dialog: "「\(vehicleName)」已有解锁请求，未重复发送")
        }
        WidgetCenter.shared.reloadAllTimelines()

        var transmission: String?
        do {
            try await target.send(.unlock)
            if target.account.canUseChinaServices { transmission = target.account.chinaTransmissionMessage }
        } catch {
            // 控制中心/快捷指令里 throw 不会给用户任何可见反馈，必须显式通知
            if let apiError = error as? APIError,
               apiError.errorType == .statusVerificationTimeout {
                await sendNotification(title: "解锁结果待确认", body: "命令已发送，车辆暂未回报状态")
            } else {
                await sendNotification(title: "解锁请求失败", body: error.localizedDescription)
            }
            WidgetCommandStatus.clear(for: target.identity)
            WidgetCenter.shared.reloadAllTimelines()
            throw error
        }

        if let transmission {
            WidgetCommandStatus.clear(for: target.identity)
            WidgetCenter.shared.reloadAllTimelines()
            await sendNotification(title: "远程控制", body: transmission)
            return .result(dialog: "\(transmission)")
        }
        await sendNotification(title: "解锁命令已发送", body: "\(vehicleName)：等待车辆响应")

        WidgetCenter.shared.reloadAllTimelines()
        return .result(dialog: "已向「\(vehicleName)」发送解锁请求，等待车辆确认")
    }
}

struct StartClimateControlIntent: ControlConfigurationIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "启动智能场景"
    static let description = IntentDescription("按智能场景远程启动发动机")
    static let openAppWhenRun: Bool = false
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresLocalDeviceAuthentication }

    @Parameter(title: "智能场景", description: "远程启动时使用的空调设置")
    var preset: ClimatePresetEntity?

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let request: WidgetClimateRequest
        do {
            request = try WidgetClimateRequest(preset)
        } catch {
            await sendNotification(title: "请重新选择智能场景", body: error.localizedDescription)
            throw error
        }
        let target = request.target
        try await requestConfirmation(actionName: .run, dialog: request.confirmation)

        guard WidgetCommandStatus.beginCommand("Start Climate", for: target.identity) else {
            BBLogger.info(.intent, "StartClimateIntent: duplicate start, ignoring")
            return .result(dialog: "「\(target.vehicleName)」已有远程启动请求，未重复发送")
        }
        WidgetCenter.shared.reloadAllTimelines()

        var transmission: String?
        do {
            _ = try await request.submit()
            if target.account.canUseChinaServices { transmission = target.account.chinaTransmissionMessage }
        } catch {
            // 控制中心/快捷指令里 throw 不会给用户任何可见反馈，必须显式通知
            if let apiError = error as? APIError,
               apiError.errorType == .statusVerificationTimeout {
                await sendNotification(title: "远程启动结果待确认", body: "命令已发送，车辆暂未回报状态")
            } else {
                await sendNotification(title: "远程启动请求失败", body: error.localizedDescription)
            }
            WidgetCommandStatus.clear(for: target.identity)
            WidgetCenter.shared.reloadAllTimelines()
            throw error
        }

        if let transmission {
            WidgetCommandStatus.clear(for: target.identity)
            WidgetCenter.shared.reloadAllTimelines()
            await sendNotification(title: "远程控制", body: transmission)
            return .result(dialog: "\(transmission)")
        }
        await sendNotification(title: "远程启动请求已发送", body: "\(target.vehicleName)：等待车辆响应")

        WidgetCenter.shared.reloadAllTimelines()
        return .result(dialog: "已向「\(target.vehicleName)」发送远程启动请求，等待车辆确认")
    }
}

struct StopClimateControlIntent: ControlConfigurationIntent {
    static let title: LocalizedStringResource = "停止远程启动"
    static let description = IntentDescription("向车辆发送停止远程启动请求")
    static let openAppWhenRun: Bool = false
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresLocalDeviceAuthentication }

    @Parameter(
        title: "车辆",
        description: "要停止远程启动的车辆"
    )
    var vehicle: VehicleEntity?

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let vehicle else {
            throw IntentError.noVehicleSelected
        }
        let target = try await resolveControl(vehicle)
        let vehicleName = target.vehicleName

        guard WidgetCommandStatus.beginCommand("Stop Climate", for: target.identity) else {
            BBLogger.info(.intent, "StopClimateIntent: duplicate stop, ignoring")
            return .result(dialog: "「\(vehicleName)」已有停止远程启动请求，未重复发送")
        }
        WidgetCenter.shared.reloadAllTimelines()

        var transmission: String?
        do {
            try await target.send(.stopClimate)
            if target.account.canUseChinaServices { transmission = target.account.chinaTransmissionMessage }
        } catch {
            // 控制中心/快捷指令里 throw 不会给用户任何可见反馈，必须显式通知
            if let apiError = error as? APIError,
               apiError.errorType == .statusVerificationTimeout {
                await sendNotification(title: "停止远程启动结果待确认", body: "命令已发送，车辆暂未回报状态")
            } else {
                await sendNotification(title: "停止远程启动请求失败", body: error.localizedDescription)
            }
            WidgetCommandStatus.clear(for: target.identity)
            WidgetCenter.shared.reloadAllTimelines()
            throw error
        }

        if let transmission {
            WidgetCommandStatus.clear(for: target.identity)
            WidgetCenter.shared.reloadAllTimelines()
            await sendNotification(title: "远程控制", body: transmission)
            return .result(dialog: "\(transmission)")
        }
        await sendNotification(title: "停止远程启动请求已发送", body: "\(vehicleName)：等待车辆响应")

        WidgetCenter.shared.reloadAllTimelines()
        return .result(dialog: "已向「\(vehicleName)」发送停止远程启动请求，等待车辆确认")
    }
}

// MARK: - Surround View

struct RequestSurroundViewCaptureIntent: AppIntent {
    static let title: LocalizedStringResource = "请求拍摄环视照片"
    // A single literal, not a concatenation: IntentDescription takes a
    // LocalizedStringResource, which only a literal can satisfy.
    static let description = IntentDescription(
        "请求车辆重新拍摄环视照片，预计需要一到两分钟。"
    )
    static let openAppWhenRun: Bool = false
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresLocalDeviceAuthentication }

    @Parameter(title: "车辆", description: "要拍摄环视照片的车辆")
    var vehicle: VehicleEntity

    init() {}

    init(vehicle: VehicleEntity) {
        self.vehicle = vehicle
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let target = try await resolveControl(vehicle)
        let vehicleName = target.vehicleName

        try await target.surroundView { bbVehicle, account, context in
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
            title: "已请求拍摄环视照片",
            body: "已向「\(vehicleName)」发送拍摄请求，请等待 1 至 2 分钟。"
        )

        // Deliberately returns as soon as the vehicle accepts the
        // request rather than polling for the images: a Shortcut that
        // sat blocked for two minutes would look hung, and Siri would
        // time out well before the photos landed.
        return .result(
            dialog: "已向「\(vehicleName)」发送拍摄请求，请等待 1 至 2 分钟。"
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
    static let title: LocalizedStringResource = "获取环视照片"
    static let description = IntentDescription("请求车辆重新拍摄环视照片。")
    static let openAppWhenRun: Bool = false
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresLocalDeviceAuthentication }

    @Parameter(title: "车辆", description: "选择要拍摄环视照片的车辆")
    var vehicle: VehicleEntity?

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let vehicle else {
            throw IntentError.noVehicleSelected
        }
        let target = try await resolveControl(vehicle)
        let vehicleName = target.vehicleName

        // A capture is slow and rate-limited at the vehicle, so a
        // double-press must not queue a second one.
        guard WidgetCommandStatus.beginCommand("Surround View", for: target.identity) else {
            BBLogger.info(.intent, "SurroundViewIntent: duplicate request, ignoring")
            return .result(dialog: "「\(vehicleName)」已有拍摄请求，未重复发送")
        }

        do {
            try await target.surroundView { bbVehicle, account, context in
                guard bbVehicle.showsSurroundView else {
                    throw IntentError.surroundViewUnsupported
                }
                guard account.supportsSurroundViewCapture else {
                    throw IntentError.surroundViewCaptureUnsupported
                }

                try await account.requestSurroundViewCapture(for: bbVehicle, modelContext: context)
            }
        } catch {
            WidgetCommandStatus.clear(for: target.identity)
            throw error
        }

        await sendNotification(
            title: "已请求拍摄环视照片",
            body: "已向「\(vehicleName)」发送拍摄请求，请等待 1 至 2 分钟。"
        )

        return .result(
            dialog: "已向「\(vehicleName)」发送拍摄请求，请等待 1 至 2 分钟。"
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

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "摄像头")

    static let caseDisplayRepresentations: [SurroundViewCameraAppEnum: DisplayRepresentation] = [
        .topDown: "俯视",
        .front: "前方",
        .rear: "后方",
        .left: "左侧",
        .right: "右侧",
        .composite: "全部摄像头"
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
    static let title: LocalizedStringResource = "获取环视照片"
    static let description = IntentDescription(
        "读取车辆最近上传的环视照片，不会重新拍摄。"
    )
    static let openAppWhenRun: Bool = false
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresLocalDeviceAuthentication }

    @Parameter(title: "车辆", description: "要查看环视照片的车辆")
    var vehicle: VehicleEntity

    @Parameter(title: "摄像头", description: "选择摄像头视角", default: .topDown)
    var camera: SurroundViewCameraAppEnum

    init() {}

    init(vehicle: VehicleEntity, camera: SurroundViewCameraAppEnum = .topDown) {
        self.vehicle = vehicle
        self.camera = camera
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog {
        let target = try await resolveControl(vehicle)
        let vehicleName = target.vehicleName
        var captures: [SurroundViewCapture] = []

        try await target.surroundView { bbVehicle, account, context in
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

        return .result(value: file, dialog: "这是「\(vehicleName)」最近上传的环视照片")
    }
}

// MARK: - Directions

/// Maps app choices for `GetDirectionsToVehicleIntent`. Mirrors the
/// in-app `MapApp` menu, but every case resolves to a universal link
/// (`OpenURLIntent` can't open custom schemes like `maps://`) — an
/// uninstalled app falls back to its website rather than failing.
enum DirectionsMapAppEnum: String, AppEnum {
    case appleMaps, googleMaps, waze

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "地图应用")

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
/// Reads the stored location only. A status snapshot does not request
/// a new location or guarantee that the vehicle has moved.
struct GetDirectionsToVehicleIntent: AppIntent {
    static let title: LocalizedStringResource = "导航到车辆"
    static let description = IntentDescription(
        "在所选地图中导航到车辆上次上报的位置。"
    )
    static let openAppWhenRun: Bool = false
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresLocalDeviceAuthentication }

    @Parameter(title: "车辆", description: "要查找的车辆")
    var vehicle: VehicleEntity

    @Parameter(title: "地图应用", description: "选择导航应用", default: .appleMaps)
    var mapApp: DirectionsMapAppEnum

    static var parameterSummary: some ParameterSummary {
        Summary("导航到 \(\.$vehicle)，使用 \(\.$mapApp)")
    }

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & OpensIntent {
        let target = try WidgetTarget(vehicle.identity)

        guard let location = target.car.location, location.hasCoordinates,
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
            "所选车辆或账号已失效，请重新选择车辆"
        case .accountNotFound:
            "找不到车辆对应的账号"
        case let .refreshFailed(message):
            "未刷新车辆状态，\(message)"
        case .noVehicleSelected:
            "请先编辑此控件并选择车辆"
        case .noPresetSelected:
            "智能场景已失效或与车辆不匹配，请重新选择场景"
        case .surroundViewUnsupported:
            "当前车辆不支持环视照片"
        case .surroundViewCaptureUnsupported:
            "当前服务仅可查看已有照片，请在原厂应用中请求拍摄。"
        case .noSurroundViewCaptures:
            "暂无环视照片，请先请求拍摄"
        case .locationUnavailable:
            "车辆尚未上报位置，请手动刷新车况后重试"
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
    fileprivate func submit(_ selected: VehicleEntity, climate: WidgetClimateRequest? = nil) async throws -> IntentDialog {
        let target = try WidgetTarget(selected.identity)
        try target.requireControl(k5: true)
        let car = target.car
        let account = target.account
        let context = target.store.context
        let command: VehicleCommand
        switch self {
        case .lock: command = .lock
        case .unlock: command = .unlock
        case .engine:
            var options = ClimateOptions(preferredUnits: .celsius)
            options.climate = false
            command = .startClimate(options)
        case .climate:
            guard let climate, climate.target.identity == target.identity else { throw IntentError.noPresetSelected }
            return response(try await climate.submit(), account: climate.target.account)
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
        return response(try await target.send(command, k5: true), account: account)
    }

    @MainActor
    private func response(_ outcome: VehicleCommandOutcome, account: BBAccount) -> IntentDialog {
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
        guard !BBAccount.offlineReview else { throw CancellationError() }
        do {
            let climate = action == .climate ? try WidgetClimateRequest(scene, vehicle: vehicle) : nil
            if let climate {
                try await requestConfirmation(actionName: .run, dialog: climate.confirmation)
            } else if [.cool, .heat, .engine].contains(action) {
                try await requestConfirmation(actionName: .run, dialog: "「\(action.label)」将远程启动「\(vehicle.displayName)」的发动机。请确认车辆在室外通风处，车内无人及宠物。")
            }
            let dialog = try await action.submit(vehicle, climate: climate)
            return .result(dialog: dialog)
        } catch {
            let awaiting = (error as? APIError)?.errorType == .statusVerificationTimeout
            await sendNotification(title: awaiting ? "遥控结果待确认" : "遥控请求未完成", body: error.localizedDescription)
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
        try await requestConfirmation(actionName: .run, dialog: "对「\(message.displayName)」远程启动发动机？请确认车辆在室外通风处，车内无人及宠物。\(detail)")
        let response = try await K5RemoteAction.engine.submit(message)
        return .result(dialog: response)
    }
}

struct K5ClimateStartIntent: AppIntent {
    static let title: LocalizedStringResource = "远程启动智能场景"
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresLocalDeviceAuthentication }
    @Parameter(title: "车辆") var message: VehicleEntity
    @Parameter(title: "智能场景") var subMessage: ClimatePresetEntity?

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let subMessage else { throw $subMessage.needsValueError("请选择这辆车的智能场景") }
        let climate = try WidgetClimateRequest(subMessage, vehicle: message)
        try await requestConfirmation(actionName: .run, dialog: climate.confirmation)
        let response = try await K5RemoteAction.climate.submit(message, climate: climate)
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
