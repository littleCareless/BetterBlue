//
//  SwiftDataFakeVehicleProvider.swift
//  BetterBlue
//
//  SwiftData implementation of FakeVehicleProvider
//

import BetterBlueKit
import Foundation
import SwiftData

// MARK: - Debug Configuration Model

struct BBDebugConfiguration: Codable {
    var id: UUID = .init()

    // Debug failure modes
    var shouldFailCredentialValidation: Bool = false
    var shouldFailLogin: Bool = false
    var shouldFailVehicleFetch: Bool = false
    var shouldFailStatusFetch: Bool = false
    var shouldFailPinValidation: Bool = false
    /// The vehicle refuses the capture request outright.
    var shouldFailSurroundView: Bool = false
    /// The request is accepted but the images never arrive — the only way
    /// to reach the view's six-minute give-up path without waiting out a
    /// real failure.
    var shouldFailSurroundViewUpload: Bool = false

    // Command-specific failures
    var shouldFailLock: Bool = false
    var shouldFailUnlock: Bool = false
    var shouldFailStartClimate: Bool = false
    var shouldFailStopClimate: Bool = false
    // LO / HI are positions, not Celsius values. Keep the choice with the
    // simulator instead of changing the persisted real-vehicle ClimateStatus.
    var simulatedExtreme: ClimateOptions.KiaExtreme?

    // Custom error messages
    var customCredentialErrorMessage: String = "Invalid credentials"
    var customPinErrorMessage: String = "Invalid PIN"

    init() {}

    /// Written by hand on purpose.
    ///
    /// This struct is persisted as a Codable attribute on `BBVehicle` and
    /// synced through iCloud, so configurations written by older builds
    /// outlive the code that wrote them. Swift's synthesized decoder does
    /// NOT fall back to a property's default value for a missing key — it
    /// throws `keyNotFound` — so adding a single field here would
    /// invalidate every debug configuration already in the store and
    /// silently wipe the toggles a user had set. `decodeIfPresent`
    /// throughout makes new fields additive instead.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        func flag(_ key: CodingKeys) throws -> Bool {
            try container.decodeIfPresent(Bool.self, forKey: key) ?? false
        }

        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()

        shouldFailCredentialValidation = try flag(.shouldFailCredentialValidation)
        shouldFailLogin = try flag(.shouldFailLogin)
        shouldFailVehicleFetch = try flag(.shouldFailVehicleFetch)
        shouldFailStatusFetch = try flag(.shouldFailStatusFetch)
        shouldFailPinValidation = try flag(.shouldFailPinValidation)
        shouldFailSurroundView = try flag(.shouldFailSurroundView)
        shouldFailSurroundViewUpload = try flag(.shouldFailSurroundViewUpload)

        shouldFailLock = try flag(.shouldFailLock)
        shouldFailUnlock = try flag(.shouldFailUnlock)
        shouldFailStartClimate = try flag(.shouldFailStartClimate)
        shouldFailStopClimate = try flag(.shouldFailStopClimate)
        simulatedExtreme = try container.decodeIfPresent(ClimateOptions.KiaExtreme.self, forKey: .simulatedExtreme)

        customCredentialErrorMessage = try container
            .decodeIfPresent(String.self, forKey: .customCredentialErrorMessage) ?? "Invalid credentials"
        customPinErrorMessage = try container
            .decodeIfPresent(String.self, forKey: .customPinErrorMessage) ?? "Invalid PIN"
    }

    func shouldFailCommand(_ command: VehicleCommand) -> Bool {
        switch command {
        case .lock:
            shouldFailLock
        case .unlock:
            shouldFailUnlock
        case .startClimate:
            shouldFailStartClimate
        case .stopClimate:
            shouldFailStopClimate
        case .startCharge, .stopCharge, .setTargetSOC, .setChargingSchedule:
            true
        case .hornAndLights, .flashLights, .openWindows, .closeWindows, .unlockTrunk:
            false
        }
    }
}

/// The fake provider updates ClimateStatus once. It has no rear window
/// heater field and does not run a timer to turn the engine off.
enum SimulatedClimate {
    static let rearHeatingNotice = "模拟车不支持后挡加热。"
    static let notice = rearHeatingNotice + "时长仅供预览，启动后需手动停止。"

    static func options(_ saved: ClimateOptions) -> ClimateOptions {
        var supported = saved
        supported.rearDefrostEnabled = false
        return supported
    }

    static func startSummary(_ options: ClimateOptions) -> String {
        guard options.climate else { return "仅启动发动机" }
        let target = switch options.kiaExtreme {
        case .low: "最低温度"
        case .high: "最高温度"
        case nil: options.temperature.units.format(options.temperature.value, to: .celsius)
        }
        var items = [target]
        if options.defrost { items.append("前挡除霜") }
        if options.steeringWheel != 0 { items.append("方向盘加热") }
        return items.joined(separator: " · ")
    }
}

// MARK: - SwiftData Vehicle Provider

@MainActor
public class SwiftDataFakeVehicleProvider: FakeVehicleProvider {
    private let modelContext: ModelContext

    public init(modelContext: ModelContext) {
        self.modelContext = modelContext
        BBLogger.info(.fakeAPI, "SwiftDataFakeVehicleProvider: Initialized with SwiftData context")
    }

    private func ownedSimulations(_ accountId: UUID) throws -> [BBVehicle] {
        let accountPredicate = #Predicate<BBVehicle> { vehicle in
            vehicle.accountId == accountId
        }

        let descriptor = FetchDescriptor<BBVehicle>(predicate: accountPredicate)
        return try modelContext.fetch(descriptor).filter { vehicle in
            guard !vehicle.isDeleted, let owner = vehicle.account, !owner.isDeleted else { return false }
            return owner.id == accountId && owner.brandEnum == .fake
        }
    }

    public func getFakeVehicles(for _: String, accountId: UUID) async throws -> [Vehicle] {
        let existingVehicles = try ownedSimulations(accountId)

        BBLogger.debug(.fakeAPI, "SwiftDataFakeVehicleProvider: Found \(existingVehicles.count) existing fake vehicles for account")
        return existingVehicles.map { $0.toVehicle() }
    }

    public func getVehicleStatus(for vin: String, accountId: UUID) async throws -> VehicleStatus {
        guard let bbVehicle = getBBVehicle(for: vin, accountId: accountId) else {
            throw APIError.logError("Fake vehicle not found: \(vin)", apiName: "FakeAPI")
        }

        // Update lastUpdated to simulate a fresh fetch from the server
        let now = Date()
        bbVehicle.lastUpdated = now
        bbVehicle.syncDate = now
        try modelContext.save()

        return createVehicleStatus(from: bbVehicle)
    }

    public func executeCommand(_ command: VehicleCommand, for vin: String, accountId: UUID) async throws {
        guard let bbVehicle = getBBVehicle(for: vin, accountId: accountId) else {
            throw APIError.logError("Fake vehicle not found for command: \(vin)", apiName: "FakeAPI")
        }

        // Update the BBVehicle directly based on the command
        switch command {
        case .lock:
            BBLogger.info(.fakeAPI, "FakeAPI: Locking fake vehicle '\(bbVehicle.vin)'")
            bbVehicle.lockStatus = .locked
        case .unlock:
            BBLogger.info(.fakeAPI, "FakeAPI: Unlocking fake vehicle '\(bbVehicle.vin)'")
            bbVehicle.lockStatus = .unlocked
        case let .startClimate(options):
            // Older saved scenes can bypass the scene editor.
            // Reject an unsupported request before changing any local state.
            guard !options.climate || !options.rearDefrostEnabled else {
                throw APIError.featureNotSupported(
                    SimulatedClimate.rearHeatingNotice + "请点「编辑温度、除霜与时长」，再选「仅本次启动」模拟其余设置。",
                    apiName: "FakeAPI"
                )
            }
            bbVehicle.engineOn = true
            BBLogger.info(.fakeAPI, "FakeAPI: \(SimulatedClimate.startSummary(options))")
            setSimulatedTarget(options.climate ? options.kiaExtreme : nil, for: bbVehicle)
            bbVehicle.climateStatus = VehicleStatus.ClimateStatus(
                defrostOn: options.defrost,
                airControlOn: options.climate,
                steeringWheelHeatingOn: options.steeringWheel != 0,
                temperature: options.temperature,
            )
        case .stopClimate:
            bbVehicle.engineOn = false
            setSimulatedTarget(nil, for: bbVehicle)
            BBLogger.info(.fakeAPI, "FakeAPI: Stopping climate for fake vehicle '\(bbVehicle.vin)'")
            if let currentClimate = bbVehicle.climateStatus {
                bbVehicle.climateStatus = VehicleStatus.ClimateStatus(
                    defrostOn: false,
                    airControlOn: false,
                    steeringWheelHeatingOn: false,
                    temperature: currentClimate.temperature,
                )
            }
        case .startCharge, .stopCharge, .setTargetSOC, .setChargingSchedule:
            throw APIError.logError("燃油车型不支持该操作", apiName: "FakeAPI")
        case .hornAndLights:
            BBLogger.info(.fakeAPI, "FakeAPI: Horn+light for '\(bbVehicle.vin)'")
        case .flashLights:
            BBLogger.info(.fakeAPI, "FakeAPI: Flash lights for '\(bbVehicle.vin)'")
        case .openWindows:
            bbVehicle.windowOpen = .init(frontLeft: true, frontRight: true, backLeft: true, backRight: true)
            BBLogger.info(.fakeAPI, "FakeAPI: Open windows for '\(bbVehicle.vin)'")
        case .closeWindows:
            bbVehicle.windowOpen = .init(frontLeft: false, frontRight: false, backLeft: false, backRight: false)
            BBLogger.info(.fakeAPI, "FakeAPI: Close windows for '\(bbVehicle.vin)'")
        case .unlockTrunk:
            BBLogger.info(.fakeAPI, "FakeAPI: Unlock trunk for '\(bbVehicle.vin)'")

        }

        let now = Date()
        bbVehicle.lastUpdated = now
        bbVehicle.syncDate = now
        bbVehicle.lastSuccessfulStatusFetch = now

        // Save changes to SwiftData
        try modelContext.save()
        BBLogger.debug(.fakeAPI, "SwiftDataFakeVehicleProvider: Saved vehicle status changes to SwiftData")
    }

    private func setSimulatedTarget(_ extreme: ClimateOptions.KiaExtreme?, for vehicle: BBVehicle) {
        guard vehicle.debugConfiguration?.simulatedExtreme != extreme else { return }
        var config = vehicle.debugConfiguration ?? BBDebugConfiguration()
        config.simulatedExtreme = extreme
        vehicle.debugConfiguration = config
    }

    public func shouldFailCredentialValidation(accountId: UUID) async throws -> Bool {
        let vehicles = try ownedSimulations(accountId)

        return vehicles.compactMap(\.debugConfiguration).contains { $0.shouldFailCredentialValidation }
    }

    public func shouldFailLogin(accountId: UUID) async throws -> Bool {
        let vehicles = try ownedSimulations(accountId)

        return vehicles.compactMap(\.debugConfiguration).contains { $0.shouldFailLogin }
    }

    public func shouldFailVehicleFetch(accountId: UUID) async throws -> Bool {
        let vehicles = try ownedSimulations(accountId)

        return vehicles.compactMap(\.debugConfiguration).contains { $0.shouldFailVehicleFetch }
    }

    public func shouldFailStatusFetch(for vin: String, accountId: UUID) async throws -> Bool {
        guard let bbVehicle = getBBVehicle(for: vin, accountId: accountId),
              let debugConfig = bbVehicle.debugConfiguration
        else {
            return false
        }
        return debugConfig.shouldFailStatusFetch
    }

    public func shouldFailPinValidation(for vin: String, accountId: UUID) async throws -> Bool {
        guard let bbVehicle = getBBVehicle(for: vin, accountId: accountId),
              let debugConfig = bbVehicle.debugConfiguration
        else {
            return false
        }
        return debugConfig.shouldFailPinValidation
    }

    public func shouldFailCommand(_ command: VehicleCommand, for vin: String, accountId: UUID) async throws -> Bool {
        guard let bbVehicle = getBBVehicle(for: vin, accountId: accountId),
              let debugConfig = bbVehicle.debugConfiguration
        else {
            return false
        }
        return debugConfig.shouldFailCommand(command)
    }

    // MARK: - Surround View

    public func requestSurroundViewCapture(for vin: String, accountId: UUID) async throws {
        guard getBBVehicle(for: vin, accountId: accountId) != nil else {
            throw APIError.logError("Fake vehicle not found for surround view: \(vin)", apiName: "FakeAPI")
        }
        try throwIfSurroundViewDisabled(for: vin, accountId: accountId)

        // Both real Canada endpoints post the PIN, so a PIN refusal is
        // the most faithful failure to simulate here.
        if try await shouldFailPinValidation(for: vin, accountId: accountId) {
            throw APIError.invalidPin(
                try await getCustomPinErrorMessage(for: vin, accountId: accountId),
                apiName: "FakeAPI"
            )
        }

        let config = getBBVehicle(for: vin, accountId: accountId)?.debugConfiguration
        FakeSurroundViewStore.shared.requestCapture(
            vin: vin,
            neverCompletes: config?.shouldFailSurroundViewUpload ?? false
        )
    }

    public func getSurroundViewCaptures(for vin: String, accountId: UUID) async throws -> [SurroundViewCapture] {
        guard getBBVehicle(for: vin, accountId: accountId) != nil else {
            throw APIError.logError("Fake vehicle not found for surround view: \(vin)", apiName: "FakeAPI")
        }
        try throwIfSurroundViewDisabled(for: vin, accountId: accountId)

        return FakeSurroundViewStore.shared.captures(vin: vin)
    }

    /// Honors the debug toggle so the view's error path can be exercised
    /// without a real vehicle refusing the request.
    private func throwIfSurroundViewDisabled(for vin: String, accountId: UUID) throws {
        guard let config = getBBVehicle(for: vin, accountId: accountId)?.debugConfiguration,
              config.shouldFailSurroundView else {
            return
        }
        // Typed like the real refusal (Hyundai's BLODS 502) so fake mode
        // exercises the same "no cameras on this vehicle" UI state.
        throw APIError.featureNotSupported(
            "Your vehicle doesn't support surround view — it doesn't have the surround-view camera system.",
            apiName: "FakeAPI"
        )
    }

    public func getCustomCredentialErrorMessage(accountId: UUID) async throws -> String {
        let vehicles = try ownedSimulations(accountId)

        return vehicles.compactMap(\.debugConfiguration).first?.customCredentialErrorMessage ?? "Invalid credentials"
    }

    public func getCustomPinErrorMessage(for vin: String, accountId: UUID) async throws -> String {
        guard let bbVehicle = getBBVehicle(for: vin, accountId: accountId),
              let debugConfig = bbVehicle.debugConfiguration
        else {
            return "Invalid PIN"
        }
        return debugConfig.customPinErrorMessage
    }

    private func getBBVehicle(for vin: String, accountId: UUID) -> BBVehicle? {
        try? ownedSimulations(accountId).first { $0.vin == vin }
    }

    private func createVehicleStatus(from bbVehicle: BBVehicle) -> VehicleStatus {
        var status = VehicleStatus(
            vin: bbVehicle.vin,
            gasRange: bbVehicle.gasRange,
            evStatus: nil,
            location: bbVehicle.location ?? VehicleStatus.Location(latitude: 0, longitude: 0),
            lockStatus: bbVehicle.lockStatus ?? .unknown,
            climateStatus: bbVehicle.climateStatus ?? VehicleStatus.ClimateStatus(
                defrostOn: false,
                airControlOn: false,
                steeringWheelHeatingOn: false,
                temperature: Temperature(value: 70, units: .fahrenheit)
            ),
            odometer: bbVehicle.odometer,
            syncDate: bbVehicle.syncDate ?? Date(),
            battery12V: bbVehicle.battery12V,
            doorOpen: bbVehicle.doorOpen,
            windowOpen: bbVehicle.windowOpen,
            trunkOpen: bbVehicle.trunkOpen,
            hoodOpen: bbVehicle.hoodOpen,
            sunroofOpen: bbVehicle.sunroofOpen,
            tirePressureWarning: bbVehicle.tirePressureWarning,
            engineOn: bbVehicle.engineOn
        )

        // Set lastUpdated separately since it's not part of the constructor
        status.lastUpdated = bbVehicle.lastUpdated ?? Date()

        return status
    }

    // Deterministic hash function that returns the same value across app launches and platforms
    private func deterministicHash(of string: String) -> Int {
        var hash = 5381
        for char in string.utf8 {
            hash = ((hash << 5) &+ hash) &+ Int(char)
        }
        return hash
    }
}
