//
//  VehicleWidgetIntent.swift
//  BetterBlueWidget
//
//  Created by Mark Schmidt on 8/29/25.
//

import AppIntents
import BetterBlueKit
import SwiftData
import SwiftUI
import WidgetKit

struct VehicleWidgetIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource =
        "桌面常用功能"
    static let description = IntentDescription("选择车辆和常用功能")

    @Parameter(
        title: "Vehicle",
        description: "Select which vehicle this widget controls",
    )
    var vehicle: VehicleEntity?

    /// Background override for this widget. "Default" follows the
    /// vehicle's configured background color.
    @Parameter(title: "跟随首页操作", default: true)
    var followHome: Bool

    @Parameter(title: "Background")
    var background: WidgetBackgroundEntity?

    @Parameter(title: "显示油量百分比", default: true)
    var showGasPercentage: Bool

    // Configurable button slots. Optional so widgets configured before
    // these parameters existed keep working — `slotButtons` falls back
    // to the classic Lock/Unlock/Start/Stop set when nothing is set.
    // Each button has an optional color override; "Default" follows the
    // app's per-vehicle action color.
    @Parameter(title: "Button 1", optionsProvider: WidgetActionOptionsProvider(defaultKind: .lock))
    var action1: WidgetActionEntity?

    @Parameter(title: "Button 1 Color")
    var color1: WidgetColorEntity?

    @Parameter(title: "Button 2", optionsProvider: WidgetActionOptionsProvider(defaultKind: .unlock))
    var action2: WidgetActionEntity?

    @Parameter(title: "Button 2 Color")
    var color2: WidgetColorEntity?

    @Parameter(title: "Button 3", optionsProvider: WidgetActionOptionsProvider(defaultKind: .startClimate))
    var action3: WidgetActionEntity?

    @Parameter(title: "Button 3 Color")
    var color3: WidgetColorEntity?

    @Parameter(title: "Button 4", optionsProvider: WidgetActionOptionsProvider(defaultKind: .stopClimate))
    var action4: WidgetActionEntity?

    @Parameter(title: "Button 4 Color")
    var color4: WidgetColorEntity?

    init(vehicle: VehicleEntity?) {
        self.vehicle = vehicle
    }

    init() {
        action1 = .lock
        action2 = .unlock
        action3 = .startClimate
        action4 = .stopClimate
    }

    /// The buttons to render, in slot order: action plus optional color
    /// override. Empty ("None") slots are dropped — the remaining
    /// buttons re-flow into the grid. A widget with no slot configured
    /// at all (added before this feature, or never edited) gets the
    /// classic four buttons.
    var slotButtons: [ConfiguredWidgetButton] {
        let slots: [(WidgetActionEntity?, WidgetColorEntity?)] = [
            (action1, color1), (action2, color2), (action3, color3), (action4, color4)
        ]
        let defaults = UserDefaults(suiteName: AppIdentifiers.appGroup)
        let legacy = slots.allSatisfy { $0.0 == nil }
        let classic: [WidgetActionEntity] = [.lock, .unlock, .startClimate, .stopClimate]
        return slots.enumerated().compactMap { index, slot in
            guard defaults?.object(forKey: "widget.slot.\(index + 1).visible") as? Bool != false else { return nil }
            let (action, color) = slot
            if legacy { return ConfiguredWidgetButton(action: classic[index], colorName: nil) }
            guard let action, action.kind != .none else { return nil }
            return ConfiguredWidgetButton(action: action, colorName: color?.paletteName)
        }
    }

    /// The catalog name of the background to paint: the override's id
    /// when one is set, otherwise the vehicle's own (legacy) background
    /// name. The actual gradient + text color — including the adaptive
    /// "default" — is resolved view-side in `WidgetBackground`, which
    /// can use dynamic colors that swap with the system appearance.
    /// (The retired "vehicle-setting" id, if still stored on an old
    /// widget, falls through to the vehicle's background.)
    func effectiveBackgroundName(for vehicle: VehicleEntity) -> String {
        if let background, background.id != "vehicle-setting" {
            return background.id
        }
        return vehicle.backgroundColorName
    }
}

/// One rendered button: the action and the widget-local color override
/// (palette name; `nil` = use the app's per-vehicle color).
struct ConfiguredWidgetButton: Sendable {
    let action: WidgetActionEntity
    let colorName: String?

    func color(for vehicle: VehicleEntity) -> Color {
        if let colorName {
            return CustomColor.color(forName: colorName, default: "blue")
        }
        return action.kind.color(for: vehicle)
    }
}

// MARK: - Color / background override entities

/// A palette color choice for a button override. The "Default" entry
/// (id "default") means "no override — use the app's color".
struct WidgetColorEntity: AppEntity, Identifiable, Sendable {
    var id: String
    var displayName: String

    /// Palette name to feed `CustomColor`, or nil for the Default entry.
    var paletteName: String? { id == "default" ? nil : id }

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Color"
    static let defaultQuery = WidgetColorQuery()

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(displayName)")
    }

    static var appDefault: WidgetColorEntity {
        WidgetColorEntity(id: "default", displayName: "Default")
    }

    static var all: [WidgetColorEntity] {
        [.appDefault] + CustomColor.palette.map {
            WidgetColorEntity(id: $0.name, displayName: $0.displayName)
        }
    }
}

struct WidgetColorQuery: EntityQuery {
    func entities(for identifiers: [WidgetColorEntity.ID]) async throws -> [WidgetColorEntity] {
        identifiers.compactMap { id in WidgetColorEntity.all.first { $0.id == id } }
    }

    func suggestedEntities() async throws -> [WidgetColorEntity] {
        WidgetColorEntity.all
    }

    func defaultResult() async -> WidgetColorEntity? {
        .appDefault
    }
}

/// A widget-background choice — the entries mirror the app's background
/// catalog. "Default" is the default and resolves adaptively (white in
/// light mode, dark glass in dark) view-side.
struct WidgetBackgroundEntity: AppEntity, Identifiable, Sendable {
    var id: String
    var displayName: String

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Background"
    static let defaultQuery = WidgetBackgroundQuery()

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(displayName)")
    }

    static var all: [WidgetBackgroundEntity] {
        BBVehicle.availableBackgrounds.map {
            WidgetBackgroundEntity(id: $0.name, displayName: $0.displayName)
        }
    }

    static var defaultBackground: WidgetBackgroundEntity? {
        all.first { $0.id == "default" }
    }
}

struct WidgetBackgroundQuery: EntityQuery {
    func entities(for identifiers: [WidgetBackgroundEntity.ID]) async throws -> [WidgetBackgroundEntity] {
        identifiers.compactMap { id in WidgetBackgroundEntity.all.first { $0.id == id } }
    }

    func suggestedEntities() async throws -> [WidgetBackgroundEntity] {
        WidgetBackgroundEntity.all
    }

    func defaultResult() async -> WidgetBackgroundEntity? {
        .defaultBackground
    }
}

// MARK: - Configurable button actions

/// The command a single configurable button performs. `startClimate`
/// covers both the generic "selected preset" case (presetId == nil) and a
/// specific preset (presetId set) — see `WidgetActionEntity`.
enum WidgetActionKind: String, Sendable {
    case lock
    case unlock
    case startClimate
    case stopClimate
    case none

    var defaultTitle: String {
        switch self {
        case .lock: "Lock"
        case .unlock: "Unlock"
        case .startClimate: "启动默认场景"
        case .stopClimate: "Stop Climate"
        case .none: "None"
        }
    }

    /// Icons match the original widget's button set (`fan`/`fan.slash`
    /// rather than the filled variants) so the design stays unchanged.
    var icon: String {
        switch self {
        case .lock: "lock.fill"
        case .unlock: "lock.open.fill"
        case .startClimate: "fan"
        case .stopClimate: "fan.slash"
        case .none: "circle.dashed"
        }
    }

    /// Resolves the per-vehicle custom color this action should use.
    func color(for vehicle: VehicleEntity) -> Color {
        switch self {
        case .lock: vehicle.lockColor
        case .unlock: vehicle.unlockColor
        case .startClimate: vehicle.startClimateColor
        case .stopClimate: vehicle.stopColor
        case .none: Color.gray
        }
    }
}

/// One selectable option in a button slot. Modeled as an `AppEntity`
/// (rather than a static `AppEnum`) so the picker can offer dynamic
/// options — specifically, one "Start Climate – <Preset>" entry per
/// climate preset the user has created.
struct WidgetActionEntity: AppEntity, Identifiable, Sendable {
    /// Stable identifier. Fixed actions use their kind raw value
    /// ("lock", "startClimate", …); preset-specific start-climate
    /// actions use "preset:<presetId>".
    var id: String
    var kindRaw: String
    var title: String
    var iconName: String

    // Populated only for a preset-specific start-climate action.
    var presetId: UUID?
    var presetVin: String?
    var presetVehicleName: String?
    var presetName: String?
    var presetIcon: String?

    var kind: WidgetActionKind { WidgetActionKind(rawValue: kindRaw) ?? .none }

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Vehicle Action"
    static let defaultQuery = WidgetActionQuery()

    var displayRepresentation: DisplayRepresentation {
        if let presetVehicleName, presetId != nil {
            return DisplayRepresentation(
                title: "\(title)",
                subtitle: LocalizedStringResource(stringLiteral: presetVehicleName),
                image: .init(systemName: iconName)
            )
        }
        return DisplayRepresentation(title: "\(title)", image: .init(systemName: iconName))
    }

    // MARK: Fixed-action factories

    static func fixed(_ kind: WidgetActionKind) -> WidgetActionEntity {
        WidgetActionEntity(
            id: kind.rawValue,
            kindRaw: kind.rawValue,
            title: kind.defaultTitle,
            iconName: kind.icon
        )
    }

    static var lock: WidgetActionEntity { fixed(.lock) }
    static var unlock: WidgetActionEntity { fixed(.unlock) }
    static var startClimate: WidgetActionEntity { fixed(.startClimate) }
    static var stopClimate: WidgetActionEntity { fixed(.stopClimate) }
    static var none: WidgetActionEntity { fixed(.none) }

    /// Builds the full option list: the fixed commands plus one
    /// start-climate entry per known preset.
    static func allOptions(presets: [ClimatePresetEntity]) -> [WidgetActionEntity] {
        var options: [WidgetActionEntity] = [
            .lock,
            .unlock,
            .startClimate,
            .stopClimate,
        ]
        for preset in presets {
            options.append(WidgetActionEntity(
                id: "preset:\(preset.id.uuidString)",
                kindRaw: WidgetActionKind.startClimate.rawValue,
                title: "智能场景 · \(preset.presetName)",
                iconName: preset.presetIcon,
                presetId: preset.id,
                presetVin: preset.vehicleVin,
                presetVehicleName: preset.vehicleName,
                presetName: preset.presetName,
                presetIcon: preset.presetIcon
            ))
        }
        options.append(.none)
        return options
    }
}

struct WidgetActionQuery: EntityQuery {
    func entities(for identifiers: [WidgetActionEntity.ID]) async throws -> [WidgetActionEntity] {
        let presets = (try? await ClimatePresetEntity.defaultQuery.suggestedEntities()) ?? []
        let all = WidgetActionEntity.allOptions(presets: presets)
        // Preserve the caller's requested ordering.
        return identifiers.compactMap { id in all.first { $0.id == id } }
    }

    func suggestedEntities() async throws -> [WidgetActionEntity] {
        let presets = (try? await ClimatePresetEntity.defaultQuery.suggestedEntities()) ?? []
        return WidgetActionEntity.allOptions(presets: presets)
    }
}

/// Per-slot options provider whose only job beyond listing the shared
/// options is supplying a slot-specific `defaultResult()`. The entity's
/// `defaultQuery` can only provide ONE default for every parameter of
/// the type, but each button slot wants a different pre-fill (Lock,
/// Unlock, …) — and `defaultResult` is also what the widget's Edit
/// screen displays, so without it the slots read as bare "Button 2" /
/// "Button 3" placeholders even though the widget renders defaults.
struct WidgetActionOptionsProvider: DynamicOptionsProvider {
    let defaultKind: WidgetActionKind

    func results() async throws -> [WidgetActionEntity] {
        let presets = (try? await ClimatePresetEntity.defaultQuery.suggestedEntities()) ?? []
        return WidgetActionEntity.allOptions(presets: presets)
    }

    func defaultResult() async -> WidgetActionEntity? {
        .fixed(defaultKind)
    }
}

struct GarageControl: Codable, Equatable, Sendable {
    let id: String
    let title: String
    let icon: String

    static let defaults = [
        Self(id: "engine", title: "引擎", icon: "power"),
        Self(id: "doors", title: "车门锁", icon: "lock"),
        Self(id: "windows", title: "车窗", icon: "car.window.right"),
        Self(id: "hornLight", title: "闪灯鸣笛", icon: "light.beacon.max")
    ]
}

struct VehicleEntity: AppEntity {
    var homeControls: [GarageControl] = GarageControl.defaults
    static let typeDisplayRepresentation: TypeDisplayRepresentation =
        "Vehicle"
    static let defaultQuery = VehicleQuery()

    var id: UUID
    var displayName: String
    var vin: String
    var fuelType: FuelType
    @Property(title: "Range")
    var rangeText: String
    var backgroundColorName: String
    var primaryColorName: String?
    var gasColorName: String?
    var lockColorName: String?
    var unlockColorName: String?
    var startClimateColorName: String?
    var stopColorName: String?
    var timestamp: Date
    var presets: [ClimatePresetEntity] = []

    // MARK: - Operational state (for Shortcuts conditionals)
    //
    // Each property is annotated with `@Property(title:)` so it shows
    // up with a localized label in the "Get Details of Vehicle"
    // picker in the Shortcuts editor. Without that annotation Apple
    // surfaces them with the raw camelCase name (or, on some OS
    // versions, hides them entirely under "Other Details").
    //
    @Property(title: "Is Locked")
    var isLocked: Bool?

    @Property(title: "Is Climate On")
    var isClimateOn: Bool?

    /// Engine running at last report; drives presence grading
    /// (engine-on readings go stale far sooner than parked ones).
    var engineOn: Bool?

    @Property(title: "Last Updated")
    var lastUpdated: Date?

    /// Vehicle's last reported latitude. Surfaced as a Number in
    /// Shortcuts so users can pipe it into Maps actions or do
    /// distance math against another coordinate.
    ///
    /// Originally tried to combine lat + lon into a single
    /// `CLPlacemark`-typed Location magic variable, but the only
    /// from-coords constructor (`MKPlacemark`) is deprecated in
    /// iOS / watchOS 26, and the App Intents framework's
    /// `_IntentValue` list doesn't include the replacement
    /// (`MKMapItem`) or even `CLLocation`. So separate Doubles
    /// it is until Apple updates App Intents.
    @Property(title: "Latitude")
    var latitude: Double?

    /// Vehicle's last reported longitude. See `latitude`.
    @Property(title: "Longitude")
    var longitude: Double?

    @Property(title: "Brand")
    var brand: String?

    /// Formatted gas range (e.g. "300 mi"). `nil` for pure EVs.
    @Property(title: "Gas Range")
    var gasRange: String?

    /// Gas range as a raw number in the user's preferred distance
    /// unit. `nil` for pure EVs.
    @Property(title: "Gas Range Value")
    var gasRangeValue: Double?

    /// Gas tank fill level (0–100). `nil` for pure EVs.
    @Property(title: "Gas Fuel Percentage")
    var gasFuelPercentage: Double?

    /// Whichever the legacy `Range` text uses — "mi" or "km" —
    /// reflecting the user's preferred distance unit at the moment
    /// this entity was built. Surfaced so a Shortcut can label a
    /// computed numeric range (or the odometer) without guessing.
    @Property(title: "Range Unit")
    var rangeUnit: String?

    /// Odometer as a whole number in the user's preferred distance
    /// unit (`Range Unit`), for logging mileage from a Shortcut.
    /// `nil` when the API hasn't reported one — a zero odometer
    /// means "not reported", not a brand-new car.
    @Property(title: "Odometer")
    var odometer: Double?

    var primaryColor: Color { CustomColor.color(forName: primaryColorName, default: "blue") }
    var gasColor: Color { CustomColor.color(forName: gasColorName, default: "orange") }
    var lockColor: Color { CustomColor.color(forName: lockColorName, default: "green") }
    var unlockColor: Color { CustomColor.color(forName: unlockColorName, default: "orange") }
    var startClimateColor: Color { CustomColor.color(forName: startClimateColorName, default: "blue") }
    var stopColor: Color { CustomColor.color(forName: stopColorName, default: "gray") }

    var selectedPreset: ClimatePresetEntity? {
        presets.first(where: \.isSelected)
    }

    var displayRepresentation: DisplayRepresentation {
        // Subtitle gives the Shortcuts magic-variable chip useful
        // at-a-glance info — range + battery for EVs, range alone
        // for ICE. Without a subtitle, the chip is just the name.
        var subtitleParts: [String] = []
        if !rangeText.isEmpty, rangeText != "--" {
            subtitleParts.append(rangeText)
        }
        if let fuel = gasFuelPercentage {
            subtitleParts.append("\(Int(fuel))%")
        }
        let subtitle = subtitleParts.isEmpty ? nil : subtitleParts.joined(separator: " · ")
        return DisplayRepresentation(
            title: "\(displayName)",
            subtitle: subtitle.map { LocalizedStringResource(stringLiteral: $0) }
        )
    }

    // Get the gradient colors for the selected background
    var backgroundGradient: [Color] {
        guard let background = BBVehicle.availableBackgrounds.first(where: {
            $0.name == backgroundColorName
        }) else {
            return BBVehicle.availableBackgrounds[0].gradient
        }
        return background.gradient
    }

    init(
        id: UUID,
        displayName: String,
        vin: String,
        fuelType: FuelType,
        rangeText: String,
        gasFuelPercentage: Double?,
        timestamp: Date,
        backgroundColorName: String = "default",
        primaryColorName: String? = nil,
        gasColorName: String? = nil,
        lockColorName: String? = nil,
        unlockColorName: String? = nil,
        startClimateColorName: String? = nil,
        stopColorName: String? = nil,
        presets: [ClimatePresetEntity] = []
    ) {
        // Non-wrapped properties first — `@Property` setters (used
        // below for rangeText/gasFuelPercentage) require self to be
        // fully initialized.
        self.id = id
        self.displayName = displayName
        self.vin = vin
        self.fuelType = fuelType
        self.timestamp = timestamp
        self.backgroundColorName = backgroundColorName
        self.primaryColorName = primaryColorName
        self.gasColorName = gasColorName
        self.lockColorName = lockColorName
        self.unlockColorName = unlockColorName
        self.startClimateColorName = startClimateColorName
        self.stopColorName = stopColorName
        self.presets = presets

        // Wrapped properties — safe to set now that self is initialized.
        self.rangeText = rangeText
        self.gasFuelPercentage = gasFuelPercentage
    }

    init(from bbVehicle: BBVehicle, with unit: Distance.Units, allPresets: [ClimatePresetEntity]) {
        // STEP 1: assign every non-wrapped stored property. The
        // `@Property`-wrapped fields below have setters that go
        // through the wrapper, which requires `self` to be fully
        // initialized — so we have to finish the plain stored
        // properties before touching the wrapped ones.
        #if os(iOS)
        if FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: AppIdentifiers.appGroup) != nil,
           let data = UserDefaults(suiteName: AppIdentifiers.appGroup)?.data(forKey: "vehicle-widget.controls.v1"),
           let summaries = try? JSONDecoder().decode([WidgetVehicleSummary].self, from: data),
           let controls = summaries.first(where: { $0.id == bbVehicle.id })?.controls, controls.count == 4 {
            homeControls = controls
        }
        #endif
        id = bbVehicle.id
        displayName = bbVehicle.displayName
        vin = bbVehicle.vin
        fuelType = bbVehicle.fuelType
        backgroundColorName = bbVehicle.backgroundColorName
        primaryColorName = bbVehicle.primaryColorName
        gasColorName = bbVehicle.gasColorName
        lockColorName = bbVehicle.lockColorName
        unlockColorName = bbVehicle.unlockColorName
        startClimateColorName = bbVehicle.startClimateColorName
        stopColorName = bbVehicle.stopColorName
        timestamp = bbVehicle.lastUpdated ?? Date()

        let resolvedGas: (text: String?, value: Double?, percent: Double?) = {
            guard bbVehicle.modelContext != nil,
                  let gas = bbVehicle.gasRange,
                  gas.range.length > 0 else {
                return (nil, nil, nil)
            }
            let value = gas.range.units.convert(gas.range.length, to: unit)
            let text = gas.range.units.format(gas.range.length, to: unit)
            return (text, value, gas.percentage)
        }()

        presets = allPresets.filter { preset in preset.vehicleVin == vin }

        // STEP 2: now self is fully initialized — safe to assign
        // through `@Property` wrapped setters.
        rangeText = resolvedGas.text ?? "暂无续航数据"
        lastUpdated = bbVehicle.isChinaKia ? bbVehicle.syncDate : bbVehicle.lastUpdated
        brand = bbVehicle.account?.brandEnum.displayName

        gasRange = resolvedGas.text
        gasRangeValue = resolvedGas.value
        gasFuelPercentage = bbVehicle.gasRange?.percentage
        rangeUnit = unit.abbreviation
        if bbVehicle.modelContext != nil, bbVehicle.odometer.length > 0 {
            odometer = bbVehicle.odometer.units.convert(bbVehicle.odometer.length, to: unit).rounded()
        }

        switch bbVehicle.lockStatus {
        case .locked: isLocked = true
        case .unlocked: isLocked = false
        case .unknown, nil: isLocked = nil
        }
        isClimateOn = bbVehicle.reportedAirOn
        engineOn = bbVehicle.engineOn
        if let loc = bbVehicle.location {
            latitude = loc.latitude
            longitude = loc.longitude
        }
    }
}

struct VehicleQuery: EntityQuery {
    func entities(
        for identifiers: [UUID],
    ) async throws -> [VehicleEntity] {
        #if os(iOS)
        if let shared = WidgetVehicleSummary.read() { return shared.filter { identifiers.contains($0.id) } }
        #endif
        let presets = try await ClimatePresetEntity.defaultQuery.suggestedEntities()
        return try await MainActor.run {
            let modelContainer = try createSharedModelContainer(enableCloudKit: false)
            let context = ModelContext(modelContainer)

            let vehicles = try context.fetch(FetchDescriptor<BBVehicle>())
            // Live UserDefaults read — see `AppSettings.liveDistanceUnit`.
            let unit = AppSettings.liveDistanceUnit()

            return vehicles
                .filter { identifiers.contains($0.id) }
                .map { VehicleEntity(from: $0, with: unit, allPresets: presets) }
        }
    }

    func suggestedEntities() async throws -> [VehicleEntity] {
        #if os(iOS)
        if let shared = WidgetVehicleSummary.read() { return shared }
        #endif
        let presets = try await ClimatePresetEntity.defaultQuery.suggestedEntities()
        return try await MainActor.run {
            let modelContainer = try createSharedModelContainer(enableCloudKit: false)
            let context = ModelContext(modelContainer)

            let descriptor = FetchDescriptor<BBVehicle>(
                predicate: #Predicate { !$0.isHidden },
                sortBy: [SortDescriptor(\.sortOrder)],
            )

            let vehicles = try context.fetch(descriptor)
            let unit = AppSettings.liveDistanceUnit()

            return vehicles.map { VehicleEntity(from: $0, with: unit, allPresets: presets) }
        }
    }

    /// Pre-fills every vehicle parameter (widgets, Control Center
    /// controls, Shortcuts) with the user's primary vehicle — the first
    /// non-hidden one by sort order — instead of an empty "Vehicle"
    /// placeholder. With a single vehicle it is therefore always the
    /// default; with several, the user picks the default by reordering
    /// vehicles in Settings. Without this, an unconfigured control run
    /// from Spotlight/Control Center just errors with "edit this
    /// control and select a vehicle".
    func defaultResult() async -> VehicleEntity? {
        try? await suggestedEntities().first
    }
}

#if os(iOS)
import Security

// Personal Team builds lack App Groups. Share display data only, never credentials or location.
struct WidgetVehicleSummary: Codable, Equatable, Sendable {
    let id: UUID
    let name, vin, range, background: String
    let fuel: FuelType
    let percent: Double?
    let updated: Date?
    let locked, climate: Bool?
    let engine: Bool?

    let controls: [GarageControl]?

    init(_ vehicle: BBVehicle, controls: [GarageControl]) {
        self.controls = controls
        let value = VehicleEntity(from: vehicle, with: AppSettings.liveDistanceUnit(), allPresets: [])
        id = value.id
        name = value.displayName
        vin = value.vin
        range = value.rangeText
        background = value.backgroundColorName
        fuel = value.fuelType
        percent = value.gasFuelPercentage
        updated = value.lastUpdated
        locked = value.isLocked
        climate = value.isClimateOn
        engine = value.engineOn
    }

    var entity: VehicleEntity {
        var value = VehicleEntity(id: id, displayName: name, vin: vin, fuelType: fuel,
                                  rangeText: range, gasFuelPercentage: percent,
                                  timestamp: updated ?? .distantPast, backgroundColorName: background)
        if let controls, controls.count == 4 { value.homeControls = controls }
        value.lastUpdated = updated
        value.isLocked = locked
        value.isClimateOn = climate
        value.engineOn = engine
        value.gasRange = range
        return value
    }

    private static var query: [String: Any]? {
        guard FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: AppIdentifiers.appGroup) == nil,
              let group = Bundle.main.object(forInfoDictionaryKey: "BBWidgetKeychainGroup") as? String,
              !group.contains("$(") else { return nil }
        return [kSecClass as String: kSecClassGenericPassword, kSecAttrAccessGroup as String: group,
                kSecAttrService as String: "vehicle-widget.v1", kSecAttrAccount as String: "visible"]
    }

    // Keep the preference independent of vehicle selection and snapshot updates.
    private static var themeQuery: [String: Any]? {
        guard var request = query else { return nil }
        request[kSecAttrService as String] = "widget-appearance.v1"
        return request
    }

    static func readTheme() -> String? {
        guard var request = themeQuery else {
            return UserDefaults(suiteName: AppIdentifiers.appGroup)?.string(forKey: "profileAppearance")
        }
        request[kSecReturnData as String] = true
        var value: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &value) == errSecSuccess,
              let data = value as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func publishTheme(_ mode: String) {
        writes.async {
            guard readTheme() != mode else { return }
            if var request = themeQuery {
                guard store(Data(mode.utf8), in: &request) else { return }
            } else {
                UserDefaults(suiteName: AppIdentifiers.appGroup)?.set(mode, forKey: "profileAppearance")
            }
            WidgetCenter.shared.reloadTimelines(ofKind: "BetterBlueWidget")
        }
    }

    static func read() -> [VehicleEntity]? {
        guard var request = query else { return nil }
        request[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return (try? JSONDecoder().decode([Self].self, from: data))?.map(\.entity)
    }

    private static let writes = DispatchQueue(label: "vehicle-widget.summary", qos: .utility)

    static func publish(_ values: [Self]) {
        writes.async { write(values) }
    }

    private static func write(_ values: [Self]) {
        guard let data = try? JSONEncoder().encode(values) else { return }
        guard var request = query else {
            if let shared = UserDefaults(suiteName: AppIdentifiers.appGroup) {
                shared.set(data, forKey: "vehicle-widget.controls.v1")
                WidgetCenter.shared.reloadAllTimelines()
            }
            return
        }
        if store(data, in: &request) { WidgetCenter.shared.reloadAllTimelines() }
    }

    private static func store(_ data: Data, in request: inout [String: Any]) -> Bool {
        let attributes: [String: Any] = [kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        var status = SecItemUpdate(request as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            request.merge(attributes) { _, new in new }
            status = SecItemAdd(request as CFDictionary, nil)
        }
        if status != errSecSuccess { BBLogger.error(.app, "Widget storage write failed: \(status)") }
        return status == errSecSuccess
    }
}
#endif
