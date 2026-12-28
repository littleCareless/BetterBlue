//
//  Vehicle.swift
//  BetterBlue
//
//  Created by Mark Schmidt on 9/6/25.
//

import BetterBlueKit
import Foundation
import SwiftData
import SwiftUI

@Model
class BBVehicle {
    var id: UUID = UUID()
    var vin: String = ""

    // Vehicle fields (all required)
    var regId: String = ""
    var model: String = ""
    var accountId: UUID = UUID()
    var fuelTypeRaw: String = FuelType.gas.rawValue
    var generation: Int = 0
    var odometer: Distance = Distance(length: 0, units: .miles)
    /// Model year, where the API reports one (Hyundai Canada does).
    /// Canada's HVAC temperature scale changed with MY2020, so the kit's
    /// climate codec needs this threaded through every `toVehicle()` —
    /// dropping it here regresses MY2020+ cars onto the wrong scale.
    var modelYear: Int?
    var plateNo: String?
    var bleFunc: String?
    var nicknamePlate: String?
    var projectNm: String?
    var bodyType: String?
    var carImageURL: String?
    var modelName: String?
    var cabinFeatureNames: [String]?
    var profileFetchedAt: Date?
    var chinaProfileSnapshot: Data?
    @Transient var checkedLegacyProfile: String?

    // VehicleStatus fields (all optional since status might not be fetched)
    var lastUpdated: Date?
    var syncDate: Date?
    var lastSuccessfulStatusFetch: Date?
    var reportedOnline: Bool?
    var gasRange: VehicleStatus.FuelRange?
    var evStatus: VehicleStatus.EVStatus?
    var location: VehicleStatus.Location?
    var locationFetchedAt: Date?
    var lastLiveLockAt: Date?
    var lockStatus: VehicleStatus.LockStatus?
    var climateStatus: VehicleStatus.ClimateStatus?
    var cabinStatus: VehicleStatus.CabinStatus?

    // Additional status fields
    var battery12V: Int?
    var doorOpen: VehicleStatus.DoorStatus?
    var windowOpen: VehicleStatus.WindowStatus?
    var trunkOpen: Bool?
    var hoodOpen: Bool?
    var sunroofOpen: Bool?
    var tirePressureWarning: VehicleStatus.TirePressureWarning?
    /// Accessory power. True whenever the vehicle is "on" — the engine
    /// running in an ICE car, or the high-voltage system live in an EV —
    /// which makes it the one on/off signal that covers both powertrains.
    var accessoryOn: Bool?
    var engineOn: Bool?

    // Custom name and visibility (kept separate for easier queries)
    var customName: String?
    var isHidden: Bool = false
    var sortOrder: Int = 0
    /// Per-vehicle override for the Surround View menu item: nil follows
    /// the automatic per-generation default, `true`/`false` force it shown
    /// or hidden. Optional so CloudKit accepts the added column and so
    /// every existing vehicle defaults to automatic. Not part of the debug
    /// export — it's a local display preference, and it syncs via CloudKit
    /// like the rest of the model.
    var surroundViewOverride: Bool?
    /// Legacy widget background. No longer user-editable in-app (the
    /// widget background is now set on the widget itself); retained only
    /// so the widget's "Vehicle Setting" option and existing rows keep
    /// resolving. New vehicles stay on "default" (adaptive on the widget).
    var backgroundColorName: String = "default"
    var watchBackgroundColorName: String = "charcoal"
    var chargePortTypeRaw: String = "CCS1"
    var debugConfiguration: BBDebugConfiguration?
    var debugLiveActivity: Bool = false

    /// Override to show seat heat controls on older vehicles (generation < 3)
    /// Ignored for generation 3+ vehicles where seat heat controls are always shown
    var enableSeatHeatControls: Bool = false

    /// Per-vehicle toggle for the climate duration picker. `nil` = use
    /// the regional default (non-USA shows the picker, USA hides it
    /// because the API ignores the duration field there); `true`/
    /// `false` pin the visibility regardless of region. Lives next to
    /// `enableSeatHeatControls` because both are "I know my car better
    /// than the heuristic" overrides.
    var showClimateDurationOverride: Bool?

    // MARK: - Per-vehicle accent colors
    //
    // All five default to `nil` so old SwiftData rows decode without a
    // migration; the resolver in `CustomColors.color(forName:default:)`
    // returns a sensible default whenever the stored name is missing.
    // Stored as String (palette name) instead of Color because SwiftUI
    // `Color` isn't natively persistable.

    /// Refresh button + map pin tint. Default: blue.
    var primaryColorName: String?
    /// Charging bolt + "Stop Charge" button color. Default: green.
    /// Also used as the general EV indicator color on the sheet's
    /// EV range row.
    var chargingColorName: String?
    /// Gas tank indicator color on the sheet's gas range row.
    /// Default: orange.
    var gasColorName: String?
    /// Color shown when the vehicle is locked (status icon + tap-to-lock
    /// quick action). Default: red.
    var lockColorName: String?
    /// Color shown when the vehicle is unlocked (status icon +
    /// tap-to-unlock quick action). Default: green.
    var unlockColorName: String?
    /// Climate quick-action button + "Stop Climate" status color.
    /// Default: blue.
    var startClimateColorName: String?
    /// Color used by the "Stop" quick-action buttons (stop charging,
    /// stop climate) when the corresponding action is currently
    /// running. Default: red — chosen so the button reads as
    /// "actionable destructive" rather than greyed-out / disabled.
    var stopColorName: String?

    // MARK: - Fuel-type override
    //
    // The Kia/Hyundai vehicle-list endpoints don't always return a
    // reliable powertrain marker (Kia USA in particular only confirms
    // `fuelType` 4 as EV and 7 as PHEV; everything else falls into
    // `.gas`). The self-heal in `updateStatus` infers the real type from
    // the status payload's shape, but a payload can still be misread —
    // e.g. issues #41 / #107, where the EV9's `fuelLevel: 0` parsed as a
    // phantom 0% `gasRange` (length matching the EV range) and promoted
    // the EV to PHEV.
    //
    // This stored override lets the user pin the powertrain manually.
    // `nil` = trust the inferred value (default behaviour).
    var fuelTypeOverrideRaw: String?

    /// Whether this vehicle is assumed to have surround-view hardware,
    /// absent a user override. Surround view is a newer-generation
    /// feature, so gate on generation: gen1/gen2 vehicles don't have it,
    /// while gen3+ — and an unknown generation, which we don't want to
    /// hide on a guess — are assumed to. A real per-vehicle flag exists on
    /// Kia (`locationFeature.surroundView`); reading it to tighten this is
    /// a follow-up.
    var autoShowsSurroundView: Bool {
        generation == 0 || generation >= 3
    }

    /// The effective per-vehicle preference: the user's override when
    /// they've set one, otherwise the automatic default.
    ///
    /// Deliberately ignores whether the account's API implements surround
    /// view at all — that's a separate question, and keeping them apart is
    /// what lets the settings toggle read back what it wrote. Mirrors the
    /// shape of `showClimateDuration`.
    var surroundViewEnabled: Bool {
        surroundViewOverride ?? autoShowsSurroundView
    }

    /// Whether to surface surround view for this vehicle. The account's API
    /// must implement it at all; then the per-vehicle preference decides.
    @MainActor
    var showsSurroundView: Bool {
        guard account?.supportsSurroundView == true else { return false }
        return surroundViewEnabled
    }

    /// Effective "show climate duration picker" decision. Reads the
    /// override when pinned, otherwise infers from generation + region:
    /// generation-3+ vehicles honor the duration field globally, and
    /// non-USA vehicles of any generation also honor it. Pre-gen-3 USA
    /// vehicles default off because the API ignores duration there.
    /// Account is optional because newly-created vehicles may not be
    /// wired up yet; treat the absent case as "show" to match the more
    /// common default outside the USA.
    var showClimateDuration: Bool {
        if let override = showClimateDurationOverride { return override }
        if generation >= 3 { return true }
        return account?.regionEnum != .usa
    }

    var fuelType: FuelType { .gas }

    var isChinaKia: Bool {
        account?.brandEnum == .kia && account?.regionEnum == .china
    }

    var reportedAirOn: Bool? {
        isChinaKia ? cabinStatus?.running(for: fuelType) : climateStatus?.airControlOn
    }

    var reportedSetPoint: String? { reportedSetPoint(in: .celsius) }

    func reportedSetPoint(in units: Temperature.Units) -> String? {
        guard reportedAirOn == true else { return nil }
        if account?.brandEnum == .fake, let extreme = debugConfiguration?.simulatedExtreme {
            return extreme == .low ? "最低温" : "最高温"
        }
        let value = isChinaKia ? cabinStatus?.activeSetPoint(for: fuelType) : climateStatus?.temperature
        guard let value, value.isPlausibleForDisplay else { return nil }
        return value.units.format(value.value, to: units)
    }

    var reportedDoors: KiaOpeningPositions? {
        if isChinaKia, let body = cabinStatus?.kiaBody { return body.doors }
        guard let doorOpen else { return nil }
        return .init(frontLeft: doorOpen.frontLeft, frontRight: doorOpen.frontRight,
                     backLeft: doorOpen.backLeft, backRight: doorOpen.backRight)
    }

    var reportedWindows: KiaOpeningPositions? {
        if isChinaKia, let body = cabinStatus?.kiaBody { return body.windows }
        guard let windowOpen else { return nil }
        if isChinaKia, let summary = cabinStatus?.windowsOpen, windowOpen.anyOpen != summary { return nil }
        return .init(frontLeft: windowOpen.frontLeft, frontRight: windowOpen.frontRight,
                     backLeft: windowOpen.backLeft, backRight: windowOpen.backRight)
    }

    var anyReportedWindowOpen: Bool? {
        if isChinaKia, let body = cabinStatus?.kiaBody { return body.windows.anyOpen }
        return reportedWindows?.anyOpen ?? cabinStatus?.windowsOpen
    }

    var maybeMarketOptions: VehicleMarketOptions? = nil
    var marketOptions: VehicleMarketOptions { maybeMarketOptions ?? .generic }

    // Optional vehicle key for Kia vehicles
    @Transient var vehicleKey: String?

    @Relationship(inverse: \BBAccount.vehicles) var account: BBAccount?
    @Relationship(deleteRule: .cascade) var climatePresets: [ClimatePreset]? = []

    var safeClimatePresets: [ClimatePreset] {
        climatePresets ?? []
    }

    init(from vehicle: Vehicle, backgroundColorName: String? = nil) {
        id = UUID()
        vin = vehicle.vin
        regId = vehicle.regId
        model = vehicle.model
        bleFunc = vehicle.bleFunc
        nicknamePlate = vehicle.nicknamePlate
        accountId = vehicle.accountId
        generation = vehicle.generation
        odometer = vehicle.odometer
        modelYear = vehicle.modelYear
        maybeMarketOptions = vehicle.marketOptions

        // Initialize status fields as nil
        lastUpdated = nil
        syncDate = nil
        gasRange = nil
        evStatus = nil
        location = nil
        lockStatus = nil
        climateStatus = nil
        battery12V = nil
        doorOpen = nil
        windowOpen = nil
        trunkOpen = nil
        hoodOpen = nil
        sunroofOpen = nil
        tirePressureWarning = nil

        customName = nil
        isHidden = false
        vehicleKey = vehicle.vehicleKey
        if let color = backgroundColorName {
            self.backgroundColorName = color
        }
    }
}

// MARK: - Status Management

extension BBVehicle {
    @MainActor
    @discardableResult
    func applyFetchedStatus(_ status: VehicleStatus, fetchedAt: Date = .now) -> Bool {
        lastSuccessfulStatusFetch = fetchedAt
        if let syncDate, let incoming = status.syncDate, incoming < syncDate { return false }
        updateStatus(with: status)
        return true
    }

    @MainActor
    func updateStatus(with status: VehicleStatus) {
        if let syncDate, let incoming = status.syncDate, incoming < syncDate { return }
        // Wake up any waiting status change tasks (cancel them so they can restart immediately)
        wakeUpStatusWaiters()

        // Update all fields with the merged status
        lastUpdated = status.lastUpdated
        if isChinaKia || status.syncDate != nil { syncDate = status.syncDate }
        if let online = status.reportedOnline { reportedOnline = online }

        fuelTypeRaw = FuelType.gas.rawValue
        fuelTypeOverrideRaw = nil
        evStatus = nil
        if let range = status.gasRange { gasRange = range }
        if status.location.latitude != 0 || status.location.longitude != 0 { location = status.location }
        if isChinaKia, let body = status.cabinStatus?.kiaBody {
            // Keep legacy projections (including Watch and widgets) on this
            // frame. Missing positions or lock state invalidate older ones.
            lockStatus = body.lockStatus
            doorOpen = status.doorOpen
            windowOpen = status.windowOpen
            trunkOpen = body.trunkOpen
            hoodOpen = body.hoodOpen
            sunroofOpen = body.sunroofOpen
            engineOn = status.engineOn
            climateStatus = status.hasClimateReading == false ? nil : status.climateStatus
        } else {
            if status.lockStatus != .unknown { lockStatus = status.lockStatus }
            if let value = status.doorOpen { doorOpen = value }
            if let value = status.windowOpen { windowOpen = value }
            if let value = status.trunkOpen { trunkOpen = value }
            if let value = status.hoodOpen { hoodOpen = value }
            if let value = status.sunroofOpen { sunroofOpen = value }
            if let value = status.engineOn { engineOn = value }
            if status.hasClimateReading != false { climateStatus = status.climateStatus }
        }
        if let cabin = status.cabinStatus { cabinStatus = cabin }
        if let odometer = status.odometer {
            self.odometer = odometer
        }

        // Update additional status fields
        if isChinaKia { battery12V = nil }
        else if let value = status.battery12V { battery12V = value }
        if let value = status.accessoryOn { accessoryOn = value }
        if let value = status.tirePressureWarning { tirePressureWarning = value }
    }

    // MARK: - Status Change Waiting

    // Simple actor to manage wake-up continuations
    private actor StatusWaitingManager {
        private var wakeUpContinuations: [UUID: CheckedContinuation<Void, Never>] = [:]

        func setWakeUpContinuation(
            for vehicleId: UUID,
            continuation: CheckedContinuation<Void, Never>,
        ) {
            wakeUpContinuations[vehicleId] = continuation
        }

        func wakeUp(vehicleId: UUID) -> Bool {
            if let continuation = wakeUpContinuations.removeValue(forKey: vehicleId) {
                continuation.resume()
                return true
            }
            return false
        }

        func clearWakeUp(for vehicleId: UUID) {
            if let continuation = wakeUpContinuations.removeValue(forKey: vehicleId) {
                // Resume the continuation to prevent leak
                continuation.resume()
            }
        }
    }

    private static let statusWaitingManager = StatusWaitingManager()

    @MainActor
    func waitForStatusChange(
        modelContext: ModelContext,
        condition: @escaping @Sendable (VehicleStatus) -> Bool,
        statusMessageUpdater: (@Sendable (String) -> Void)? = nil,
        maxAttempts: Int = 3,
        initialDelaySeconds: Int = 10,
        retryDelaySeconds: Int = 10,
        initialStatusMessage: String = "Command sent",
    ) async throws {
        if isChinaKia {
            throw APIError(message: "命令已发送，车辆暂未确认。可稍后手动刷新车况。", errorType: .statusVerificationTimeout)
        }
        // Initial delay to allow command to process
        statusMessageUpdater?(initialStatusMessage)
        try await interruptibleSleep(seconds: initialDelaySeconds)

        var currentAttempt = 0

        while currentAttempt < maxAttempts {
            try Task.checkCancellation()

            do {
                if let updatedStatus = try await VehicleRefreshCoordinator.shared.refresh(
                    self, context: modelContext, reason: .remoteCommandCompleted
                ), condition(updatedStatus) {
                    print(
                        "✅ [BBVehicle] Status condition met for vehicle \(displayName)",
                    )
                    return
                }
            } catch let error as APIError where Self.isTransientPollingError(error) {
                // The command was already accepted — a transient failure on
                // the verification fetch (e.g. Hyundai US answering 502
                // "previous request is pending" while the vehicle is still
                // busy with the command itself) isn't a command failure.
                // Count it as an attempt and keep polling.
                print(
                    "⚠️ [BBVehicle] Transient error polling status for \(displayName), will retry: \(error.message)",
                )
            }

            currentAttempt += 1
            if currentAttempt < maxAttempts {
                statusMessageUpdater?(
                    "Waiting for vehicle (\(currentAttempt)/\(maxAttempts))"
                )
                try await interruptibleSleep(seconds: retryDelaySeconds * (1 << min(currentAttempt - 1, 2)))
            }
        }

        // Distinct error type: the command was already accepted upstream —
        // only the confirmation polling timed out. UIs render this as a
        // soft "awaiting confirmation" state, not a failure (issue #83).
        throw APIError(
            message: "The command was sent, but the vehicle hasn't confirmed the change yet. "
                + "It may still complete — refresh in a minute to check.",
            errorType: .statusVerificationTimeout
        )
    }

    /// Errors that shouldn't abort post-command polling: the backend is
    /// busy or briefly unavailable, and the next attempt may well succeed.
    private static func isTransientPollingError(_ error: APIError) -> Bool {
        switch error.errorType {
        case .serverError, .concurrentRequest:
            true
        default:
            false
        }
    }

    @MainActor
    private func interruptibleSleep(seconds: Int) async throws {
        let vehicleId = id

        // Ensure any existing continuation is cleared before setting up a new one
        await Self.statusWaitingManager.clearWakeUp(for: vehicleId)

        try await withThrowingTaskGroup(of: Bool.self) { group in
            // Add timer task
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(seconds) * 1_000_000_000)
                return false // Timer completed normally
            }

            // Add wake-up task
            group.addTask {
                await withCheckedContinuation { continuation in
                    Task {
                        await Self.statusWaitingManager.setWakeUpContinuation(
                            for: vehicleId,
                            continuation: continuation,
                        )
                    }
                }
                return true // Wake-up was triggered
            }

            // Wait for the first task to complete
            let wasWakeUp = try await group.next() ?? false

            // Cancel remaining tasks and ensure continuation cleanup
            group.cancelAll()
            await Self.statusWaitingManager.clearWakeUp(for: vehicleId)

            if wasWakeUp {
                print(
                    "⏰ [BBVehicle] Sleep interrupted by wake-up for vehicle \(self.displayName)",
                )
            }
        }
    }

    @MainActor
    func wakeUpStatusWaiters() {
        Task {
            let wasAwakened = await Self.statusWaitingManager.wakeUp(
                vehicleId: self.id,
            )
            if wasAwakened {
                print(
                    "🔔 [BBVehicle] Waking up status waiter for vehicle \(self.displayName)",
                )
            }
        }
    }

    @MainActor
    func clearPendingStatusWaiters() async {
        await Self.statusWaitingManager.clearWakeUp(for: id)
        print(
            "🧹 [BBVehicle] Cleared pending status waiters for vehicle \(displayName)",
        )
    }
}

// MARK: - UI and Display

extension BBVehicle {
    var displayName: String {
        customName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ?
            customName! : (modelName ?? model)
    }

    // MARK: - Per-vehicle accent colors (resolved)

    /// Refresh button + map pin tint.
    var primaryColor: Color {
        CustomColor.color(forName: primaryColorName, default: "blue")
    }

    /// 3D 车漆色：优先用户在「车辆信息」里设置的真实车色；
    /// 未设置时用中性金属银灰（而不是品牌蓝）——
    /// 蓝色作为默认车漆会压过玻璃深色，让材质分离看不出来。
    var vehiclePaintColor: UIColor {
        // 必须用 UIColor 直接构造（不经 SwiftUI Color 转换，
        // 后者在 SceneKit 里拿不到正确 RGB，导致整屏黑）。
        if let name = primaryColorName, !name.isEmpty {
            switch name {
            case "white":  return UIColor(white: 0.92, alpha: 1)
            case "black":  return UIColor(white: 0.12, alpha: 1)
            case "silver", "gray", "grey": return UIColor(red: 0.72, green: 0.74, blue: 0.78, alpha: 1)
            case "red":    return UIColor(red: 0.78, green: 0.13, blue: 0.15, alpha: 1)
            case "blue":   return UIColor(red: 0.16, green: 0.34, blue: 0.62, alpha: 1)
            default:       return UIColor(red: 0.72, green: 0.74, blue: 0.78, alpha: 1)
            }
        }
        return UIColor(red: 0.72, green: 0.74, blue: 0.78, alpha: 1)
    }

    /// Fuelpump icon + bar tint on the sheet's gas range row.
    var gasColor: Color {
        CustomColor.color(forName: gasColorName, default: "orange")
    }

    /// Color shown when the vehicle is locked.
    var lockColor: Color {
        CustomColor.color(forName: lockColorName, default: "green")
    }

    /// Color shown when the vehicle is unlocked.
    var unlockColor: Color {
        CustomColor.color(forName: unlockColorName, default: "orange")
    }

    /// Climate start action color.
    var startClimateColor: Color {
        CustomColor.color(forName: startClimateColorName, default: "blue")
    }

    /// Color for "Stop" buttons in active states (stop charging,
    /// stop climate). Default: red.
    var stopColor: Color {
        CustomColor.color(forName: stopColorName, default: "gray")
    }

}

// MARK: - Codable Conformance for Export

extension BBVehicle: Encodable {
    enum CodingKeys: String, CodingKey {
        case id, vin, regId, model, accountId, fuelTypeRaw, generation, odometer, marketOptions
        case lastUpdated, syncDate, gasRange, evStatus, location, lockStatus, climateStatus
        case battery12V, doorOpen, windowOpen, trunkOpen, hoodOpen, sunroofOpen, accessoryOn, engineOn, tirePressureWarning
        case customName, isHidden, sortOrder, backgroundColorName, watchBackgroundColorName
        case chargePortTypeRaw, debugConfiguration, debugLiveActivity, enableSeatHeatControls
        case primaryColorName, chargingColorName, gasColorName, lockColorName, unlockColorName, startClimateColorName
        case stopColorName
        case fuelTypeOverrideRaw
        case showClimateDurationOverride
        case climatePresets
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)

        // Core vehicle fields
        try container.encode(id, forKey: .id)
        try container.encode(vin, forKey: .vin)
        try container.encode(regId, forKey: .regId)
        try container.encode(model, forKey: .model)
        try container.encode(accountId, forKey: .accountId)
        try container.encode(fuelTypeRaw, forKey: .fuelTypeRaw)
        try container.encode(generation, forKey: .generation)
        try container.encode(odometer, forKey: .odometer)
        try container.encode(marketOptions, forKey: .marketOptions)

        // Status fields
        try container.encodeIfPresent(lastUpdated, forKey: .lastUpdated)
        try container.encodeIfPresent(syncDate, forKey: .syncDate)
        try container.encodeIfPresent(gasRange, forKey: .gasRange)
        try container.encodeIfPresent(location, forKey: .location)
        try container.encodeIfPresent(lockStatus, forKey: .lockStatus)
        try container.encodeIfPresent(climateStatus, forKey: .climateStatus)
        try container.encodeIfPresent(battery12V, forKey: .battery12V)
        try container.encodeIfPresent(doorOpen, forKey: .doorOpen)
        try container.encodeIfPresent(windowOpen, forKey: .windowOpen)
        try container.encodeIfPresent(trunkOpen, forKey: .trunkOpen)
        try container.encodeIfPresent(hoodOpen, forKey: .hoodOpen)
        try container.encodeIfPresent(sunroofOpen, forKey: .sunroofOpen)
        try container.encodeIfPresent(accessoryOn, forKey: .accessoryOn)
        try container.encodeIfPresent(engineOn, forKey: .engineOn)
        try container.encodeIfPresent(tirePressureWarning, forKey: .tirePressureWarning)

        // UI/Settings fields
        try container.encodeIfPresent(customName, forKey: .customName)
        try container.encode(isHidden, forKey: .isHidden)
        try container.encode(sortOrder, forKey: .sortOrder)
        try container.encode(backgroundColorName, forKey: .backgroundColorName)
        try container.encode(watchBackgroundColorName, forKey: .watchBackgroundColorName)
        try container.encode(chargePortTypeRaw, forKey: .chargePortTypeRaw)
        try container.encodeIfPresent(debugConfiguration, forKey: .debugConfiguration)
        try container.encode(debugLiveActivity, forKey: .debugLiveActivity)
        try container.encode(enableSeatHeatControls, forKey: .enableSeatHeatControls)

        // Per-vehicle accent colors
        try container.encodeIfPresent(primaryColorName, forKey: .primaryColorName)
        try container.encodeIfPresent(gasColorName, forKey: .gasColorName)
        try container.encodeIfPresent(lockColorName, forKey: .lockColorName)
        try container.encodeIfPresent(unlockColorName, forKey: .unlockColorName)
        try container.encodeIfPresent(startClimateColorName, forKey: .startClimateColorName)
        try container.encodeIfPresent(stopColorName, forKey: .stopColorName)

        // Fuel-type override (nil = inferred). Useful in debug exports
        // for diagnosing reports like #41 where the inferred type is
        // wrong and the user has pinned it manually.
        try container.encodeIfPresent(fuelTypeOverrideRaw, forKey: .fuelTypeOverrideRaw)
        try container.encodeIfPresent(showClimateDurationOverride, forKey: .showClimateDurationOverride)

        // Climate presets (relationship)
        try container.encode(safeClimatePresets, forKey: .climatePresets)
    }
}

extension BBVehicle {
    @MainActor var offlinePages: KiaPageCache {
        KiaPageCache(account: accountId, vehicle: vin + "|" + regId)
    }
}
