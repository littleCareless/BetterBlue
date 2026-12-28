import AppIntents
import BetterBlueKit
import Foundation
import SwiftData

/// Older widgets stored a vehicle UUID and VIN without the account. Never
/// infer the owner from sort order, visibility, or another copy of that VIN.
nonisolated struct WidgetVehicleIdentity: Equatable, Sendable {
    let vehicleID: UUID
    let vin: String
    let accountID: UUID?
    let isSimulated: Bool?

    func match<Row>(in rows: [Row], identity: (Row) -> Self) -> Row? {
        guard !vin.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let matches = rows.filter { identity($0).vehicleID == vehicleID }
        guard matches.count == 1, let row = matches.first else { return nil }
        let current = identity(row)
        guard current.vin == vin, isSimulated == nil || current.isSimulated == isSimulated else { return nil }
        if let accountID {
            guard accountID == current.accountID else { return nil }
        } else {
            guard rows.filter({ identity($0).vin == vin }).count == 1 else { return nil }
        }
        return row
    }
}

extension BBVehicle {
    var widgetIdentity: WidgetVehicleIdentity {
        WidgetVehicleIdentity(vehicleID: id, vin: vin, accountID: accountId, isSimulated: widgetAccount?.isSimulatedAccount)
    }

    var widgetAccount: BBAccount? {
        guard isLive, let context = modelContext,
              !vin.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let account, !account.isDeleted, account.modelContext === context, account.id == accountId,
              account.safeVehicles.contains(where: { $0 === self }) else { return nil }
        return account
    }
}

struct ClimatePresetEntity: AppEntity, Sendable {
    var id: UUID
    var vehicleVin: String
    var vehicleName: String
    var presetName: String
    var presetIcon: String
    var isSelected: Bool
    var owner: WidgetVehicleIdentity?
    var options: ClimateOptions?

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Climate Preset"
    static let defaultQuery = ClimatePresetQuery()

    var displayRepresentation: DisplayRepresentation {
        if owner?.isSimulated == true {
            return DisplayRepresentation(title: "\(vehicleName) - \(presetName)", subtitle: "模拟车辆")
        }
        return DisplayRepresentation(title: "\(vehicleName) - \(presetName)")
    }

    func belongs(to vehicle: WidgetVehicleIdentity) -> Bool {
        owner == vehicle && vehicleVin == vehicle.vin && vehicle.accountID != nil
    }

    /// AppEntity equality compares only the UUID. A confirmed command also
    /// needs its original owner, display metadata and exact settings.
    func matches(_ current: Self) -> Bool {
        guard id == current.id, vehicleVin == current.vehicleVin, vehicleName == current.vehicleName,
              presetName == current.presetName, presetIcon == current.presetIcon else { return false }
        if owner == nil { return options == nil || options == current.options }
        return owner == current.owner && isSelected == current.isSelected && options == current.options
    }
}

/// Use one local context for both directions of each relationship. Check
/// uniqueness before applying the picker's visibility filter: a hidden row
/// must not make a duplicate identifier appear unambiguous.
@MainActor
struct WidgetSelectionStore {
    let context: ModelContext
    private let vehicles: [BBVehicle]
    private let accounts: [BBAccount]
    private let presets: [ClimatePreset]

    static func open() throws -> Self {
        guard !BBAccount.offlineReview else { throw CancellationError() }
        let container = try appModelContainer ?? createSharedModelContainer(enableCloudKit: false)
        return try Self(context: ModelContext(container))
    }

    init(context: ModelContext) throws {
        self.context = context
        vehicles = try context.fetch(FetchDescriptor<BBVehicle>(sortBy: [SortDescriptor(\.sortOrder)]))
        accounts = try context.fetch(FetchDescriptor<BBAccount>())
        presets = try context.fetch(FetchDescriptor<ClimatePreset>(sortBy: [SortDescriptor(\.sortOrder)]))
    }

    func vehicle(for identity: WidgetVehicleIdentity) -> BBVehicle? {
        guard let car = identity.match(in: vehicles, identity: \.widgetIdentity),
              car.modelContext === context, let account = car.widgetAccount else { return nil }
        let owners = accounts.filter { $0.id == car.accountId }
        guard owners.count == 1, owners.first === account,
              vehicles.filter({ $0.accountId == account.id && $0.vin == car.vin }).count == 1 else { return nil }
        return car
    }

    func cars(includeHidden: Bool) -> [BBVehicle] {
        vehicles.filter { (includeHidden || !$0.isHidden) && vehicle(for: $0.widgetIdentity) === $0 }
    }

    /// A synthetic default exists only when both sides agree there are no
    /// saved scenes. A dangling, duplicate or mislinked scene cannot create it.
    func scenes(for car: BBVehicle) -> [ClimatePresetEntity] {
        guard car.modelContext === context, car.widgetAccount != nil else { return [] }
        let owned = presets.filter { $0.vehicle === car }
        let linked = car.safeClimatePresets
        guard owned.count == linked.count else { return [] }
        if owned.isEmpty {
            guard !presets.contains(where: { $0.id == car.id }) else { return [] }
            return [ClimatePresetEntity(
                id: car.id, vehicleVin: car.vin, vehicleName: car.displayName,
                presetName: "Default", presetIcon: "fan", isSelected: true, owner: car.widgetIdentity
            )]
        }
        return owned.compactMap { preset in
            guard !preset.isDeleted, preset.modelContext === context,
                  linked.filter({ $0 === preset }).count == 1,
                  presets.filter({ $0.id == preset.id }).count == 1,
                  !vehicles.contains(where: { $0.id == preset.id }) else { return nil }
            return ClimatePresetEntity(
                id: preset.id, vehicleVin: car.vin, vehicleName: car.displayName,
                presetName: preset.name, presetIcon: preset.iconName, isSelected: preset.isSelected,
                owner: car.widgetIdentity, options: preset.climateOptions
            )
        }
    }

    func presetEntities(for ids: [UUID]? = nil) -> [ClimatePresetEntity] {
        let entities = cars(includeHidden: ids != nil).flatMap { scenes(for: $0) }
        guard let ids else { return entities }
        return ids.compactMap { id in entities.first { $0.id == id } }
    }

    func defaultPreset() -> ClimatePresetEntity? {
        guard let primary = cars(includeHidden: false).first else { return nil }
        let choices = scenes(for: primary)
        let selected = choices.filter(\.isSelected)
        return selected.count == 1 ? selected.first : (selected.isEmpty ? choices.first : nil)
    }

    func resolve(_ preset: ClimatePresetEntity) -> (BBVehicle, ClimatePresetEntity)? {
        let car: BBVehicle?
        if let owner = preset.owner {
            car = vehicle(for: owner)
        } else {
            // A legacy preset carried just its own UUID and the vehicle VIN.
            let matches = vehicles.filter { $0.vin == preset.vehicleVin }
            guard matches.count == 1, let only = matches.first else { return nil }
            car = vehicle(for: only.widgetIdentity)
        }
        guard let car, let current = scenes(for: car).first(where: { preset.matches($0) }) else { return nil }
        return (car, current)
    }
}

struct ClimatePresetQuery: EntityQuery {
    func entities(for identifiers: [ClimatePresetEntity.ID]) async throws -> [ClimatePresetEntity] {
        try await WidgetSelectionStore.open().presetEntities(for: identifiers)
    }

    func suggestedEntities() async throws -> [ClimatePresetEntity] {
        try await WidgetSelectionStore.open().presetEntities()
    }

    func defaultResult() async -> ClimatePresetEntity? {
        try? await WidgetSelectionStore.open().defaultPreset()
    }
}
