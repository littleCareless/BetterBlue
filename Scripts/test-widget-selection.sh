#!/bin/bash
# Compile the production selectors and intent helpers against in-memory
# SwiftData models. No application store, Keychain, network or device APIs.
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
test -x /usr/bin/sandbox-exec

# The app and its extension use different default actor isolation. AppEntity
# can compare captured identities outside the main actor in either target.
{
    echo 'import Foundation'
    sed -n '/struct WidgetVehicleIdentity: /,/^}/p' BetterBlue/Models/ClimatePresetEntity.swift
    cat <<'SWIFT'
nonisolated func compare(_ first: WidgetVehicleIdentity?, _ second: WidgetVehicleIdentity?) -> Bool {
    first == second && first != nil
}
SWIFT
} | xcrun swiftc -swift-version 6 -default-isolation MainActor -warnings-as-errors -typecheck -
echo "PASS widget identity equality under main actor default isolation"

python3 - "$work/Check.swift" <<'PY'
from pathlib import Path
import sys

intent = Path("Widget/VehicleAppIntents.swift").read_text()
widget = Path("Widget/VehicleWidgetIntent.swift").read_text()
view = Path("Widget/VehicleWidgetView.swift").read_text()
lock = Path("Widget/K5LockScreenWidget.swift").read_text()
timeline = Path("Widget/VehicleTimelineProvider.swift").read_text()
preset = Path("BetterBlue/Models/ClimatePreset.swift").read_text()
entity = Path("BetterBlue/Models/ClimatePresetEntity.swift").read_text()
account = Path("BetterBlue/Models/Account.swift").read_text()
app = Path("BetterBlue/BetterBlueApp.swift").read_text()
live = Path("BetterBlue/Utility/LiveActivityManager.swift").read_text()
status = Path("Widget/WidgetCommandStatus.swift").read_text()
def section(text, start, end):
    a = text.index(start)
    return text[a:text.index(end, a)]

# Keep the OS-only callers on the exercised paths.
for kind in ("RefreshVehicleStatus", "GetVehicleStatus", "IsVehicleLocked", "IsClimateOn", "GetVehicleRange",
             "GetDirectionsToVehicle", "GetSurroundViewImage", "RequestSurroundViewCapture",
             "RequestSurroundViewControl", "LockVehicleControl", "UnlockVehicleControl", "StopClimateControl"):
    block = section(intent, "struct "+kind+"Intent:", "\n}")
    assert "WidgetTarget(vehicle.identity)" in block or "resolveControl(vehicle)" in block, kind
assert "let target = try WidgetTarget(vehicle.identity)" in section(intent, "private func resolveControl(", "public func refreshWidgets()")
for kind in ("StartClimateControl", "K5WidgetRemote", "K5ClimateStart"):
    block = section(intent, "struct "+kind+"Intent:", "\n}")
    assert block.index("WidgetClimateRequest(") < block.index("requestConfirmation(") < block.index(".submit("), kind
for bad in ("performVehicleActionWithVin", "fallbackVin:", "fetchBBVehicle(forVin:", "presetID == car.id",
            "fetchChinaMapLocation", "fetchLocation(", "loadVehicles("):
    assert bad not in intent, bad
assert "existingActivity.attributes.vehicleId" in intent and "LiveActivityManager.activity(forVIN: vin, vehicleId: id)" in intent
assert "configuration.vehicle?.current(in: cars)" in lock
assert timeline.count("target(configuration, in: vehicles)") == 2 and "configuration.vehicle?.current(in: vehicles)" in timeline
assert "climatePreset(for: vehicle)" in view and 'URLQueryItem(name: "control", value: control.id)' in view
assert ".widgetURL(vehicle.widgetURL)" in view
assert "preflight: preflight" in section(account, "    func startClimate(", "\n    }")
assert "preflight: { try check() }" in intent
assert "WidgetCommandStatus.clear(vin:" not in intent
for source in (widget, lock, timeline, entity):
    assert all(x not in source for x in ("fetchVehicleStatus(", "fetchAndUpdateVehicleStatus(", "fetchLocation("))

# Exclude platform storage. Inject just the decoded summary list in place of
# SecItemCopyMatching and an in-memory dictionary in place of UserDefaults.
views = section(widget, "enum WidgetActionKind:", "#if os(iOS)\nimport Security")
views = views.replace("#if os(iOS)\n        // The extension", "#if os(macOS)\n        // The extension")
summary = section(widget, "struct WidgetVehicleSummary:", "    private static var query:")
summary += "    @MainActor static func read() -> [VehicleEntity]? { Probe.shared }\n}\n"
status = status[:status.index("    private static let suiteName")] + \
    "    private static let defaults: FixtureDefaults? = FixtureDefaults()\n" + status[status.index("    private static func key"):]
status = status.replace("enum WidgetCommandStatus {", "@MainActor enum WidgetCommandStatus {")
parts = [
    "import Foundation\nimport AppIntents\nimport SwiftData\nimport SwiftUI",
    section(preset, "@Model", "// MARK:"),
    entity.replace("import BetterBlueKit", ""),
    Path("BetterBlueKit/Sources/BetterBlueKit/Models/VehiclePresence.swift").read_text(),
    views, summary, status,
    section(intent, "private extension VehicleEntity {", "public func refreshWidgets()"),
    section(intent, "struct LockVehicleControlIntent:", "// MARK: - Surround View"),
    section(intent, "enum IntentError:", "#if os(iOS)"),
    section(intent, "enum K5RemoteAction:", "struct K5DoorLockIntent:"),
    section(view, "extension WidgetActionEntity {", "private func garagePreview"),
    section(app, "struct VehicleHomeLink {", "\n}").rstrip() + "\n}",
    "enum LiveActivityManager {\n" + section(live, "    nonisolated static func matchesActivity(", "\n    }") + "\n    }\n}",
    "extension BBAccount {\n" + section(account, "    var requiresChinaManualRefresh:", "    /// The login behind") + "\n}",
]
# No live activities or dialogs are opened. Run the App Intent bodies directly.
program = "\n".join(parts).replace("LiveActivityIntent", "FixtureActivityIntent")
program = program.replace("try await requestConfirmation(", "try await Probe.confirm(")
Path(sys.argv[1]).write_text(program)
PY

cat >>"$work/Check.swift" <<'SWIFT'

protocol FixtureActivityIntent: AppIntent {}
@MainActor struct WidgetCenter {
    static let shared = Self()
    func reloadAllTimelines() { Probe.reloads += 1 }
}
enum BBLogger {
    enum Category { case intent }
    static func info(_ category: Category, _ message: String) {}
}
enum ChinaDisplayTime { static func compact(_ value: Date) -> String { "fixture" } }
func sendNotification(title: String, body: String) async {}
@MainActor var appModelContainer: ModelContainer?
func createSharedModelContainer(enableCloudKit: Bool) throws -> ModelContainer {
    fatalError("The test must always use the in-memory container")
}
@MainActor final class FixtureDefaults {
    var values = [String: [String: Any]]()
    func set(_ value: [String: Any], forKey key: String) { values[key] = value }
    func dictionary(forKey key: String) -> [String: Any]? { values[key] }
    func removeObject(forKey key: String) { values.removeValue(forKey: key) }
}
enum KiaVehicleHTTP { @TaskLocal static var userControl = false }
enum VehicleCommandOutcome: Sendable { case accepted, confirmed }
enum VehicleCommand: Sendable {
    case lock, unlock, startClimate(ClimateOptions), stopClimate, hornAndLights, flashLights, unlockTrunk, openWindows, closeWindows
}
enum KiaClimateScene { case cool, heat
    func options() -> ClimateOptions { .init() }
}
struct ClimateOptions: Codable, Equatable, Sendable {
    enum Units: String, Codable { case celsius, fahrenheit }
    var preferredUnits = Units.celsius
    var duration = 10, temperature = 22
    var climate = true
    var kiaSceneSummary: String { "\(temperature) °C · \(duration) min" }
}
struct APIError: Error {
    enum Kind { case unknown, statusVerificationTimeout }
    let message: String
    var errorType = Kind.unknown
}
enum Brand: String { case kia, fake, hyundai
    var displayName: String { rawValue }
}
enum Region: String { case china, usa }
enum FuelType: String, Codable, Sendable { case gas, electric }
enum Lock { case locked, unlocked, unknown }
struct Distance {
    struct Units {
        let abbreviation = "km"
        func convert(_ value: Double, to: Units) -> Double { value }
        func format(_ value: Double, to: Units) -> String { "\(Int(value)) km" }
    }
    var units = Units()
    var length: Double
}
struct Fuel { let range: Distance; let percentage: Double }
struct Location { let latitude: Double, longitude: Double }
enum AppSettings {
    static func liveDistanceUnit() -> Distance.Units { .init() }
    @MainActor static func liveTemperatureUnit() -> ClimateOptions.Units { Probe.units }
}
enum CustomColor {
    static func color(forName: String?, default: String) -> Color { .blue }
}
struct Profile {
    var vehicleOption: [String: Profile] = [:]
    var objectValue: [String: Profile]? { nil }
    var intValue: Int? { nil }
    var supportsWindowOpenClose: Bool? { nil }
}

@Model final class BBVehicle {
    var id = UUID()
    var vin: String
    var accountId: UUID
    var regId = "local-registration"
    var displayName = "本地车辆"
    var isHidden = false
    var sortOrder = 0
    var reading = 0
    @Relationship(inverse: \BBAccount.vehicles) var account: BBAccount?
    @Relationship(deleteRule: .cascade) var climatePresets: [ClimatePreset]? = []
    var safeClimatePresets: [ClimatePreset] { climatePresets ?? [] }
    var isLive: Bool { !isDeleted && modelContext != nil }
    var isChinaKia: Bool { account?.brandEnum == .kia && account?.regionEnum == .china }
    var engineOn: Bool? { false }
    var fuelType: FuelType { .gas }
    var lastUpdated: Date? { nil }
    var syncDate: Date? { nil }
    var gasRange: Fuel? { Fuel(range: .init(length: Double(reading)), percentage: 20) }
    var odometer: Distance { .init(length: 0) }
    var lockStatus: Lock? { .locked }
    struct Climate { var airControlOn: Bool }
    var climateStatus: Climate? { nil }
    var reportedAirOn: Bool? { nil }
    func reportedSetPoint(in unit: ClimateOptions.Units) -> String? { nil }
    var location: Location? { nil }
    var primaryColorName: String? { nil }
    var lockColorName: String? { nil }
    var unlockColorName: String? { nil }
    var startClimateColorName: String? { nil }
    var gasColorName: String? { nil }
    var stopColorName: String? { nil }
    var backgroundColorName: String { "default" }
    static var availableBackgrounds: [(name: String, gradient: [Color])] { [("default", [.blue])] }

    init(_ vin: String, _ owner: BBAccount) { self.vin = vin; self.accountId = owner.id }
    func applyFetchedStatus(_ incoming: Int) -> Bool {
        guard incoming >= reading else { return false }
        reading = incoming
        return true
    }
}
@MainActor enum Probe {
    static var shared: [VehicleEntity]?
    static var units = ClimateOptions.Units.celsius
    static var writes: [(UUID, UUID, ClimateOptions?)] = []
    static var beforeWrite: (() throws -> Void)?
    static var reads: [(UUID, UUID, Bool, Bool, Bool)] = []
    static var snapshot = 500
    static var deny = false
    static var attempts = 0, reloads = 0, confirmations = 0
    static var onConfirm: (() throws -> Void)?
    enum Action { case run }
    static func confirm(actionName: Action, dialog: IntentDialog) async throws {
        confirmations += 1
        try onConfirm?()
    }
}
@Model final class BBAccount {
    static let offlineReview = false
    var id = UUID()
    var username = "fixture"
    var brand = "kia"
    var region = "china"
    var simulated = false
    var password: String { "" }
    var pin: String { "" }
    var loginKey: String { brand + region + username }
    @Relationship(deleteRule: .cascade) var vehicles: [BBVehicle]? = []
    var safeVehicles: [BBVehicle] { vehicles ?? [] }
    var brandEnum: Brand { Brand(rawValue: brand) ?? .hyundai }
    var regionEnum: Region { Region(rawValue: region) ?? .usa }
    var isSimulatedAccount: Bool { simulated || brandEnum == .fake }
    var canUseChinaServices: Bool { brandEnum == .kia && regionEnum == .china && !isSimulatedAccount }
    var chinaTransmissionMessage: String { "fixture" }
    init() {}
    @MainActor func initialize(modelContext: ModelContext) async throws {}
    @MainActor func lowBeamAndHorn(_ car: BBVehicle, modelContext: ModelContext) async throws { fatalError() }
    @MainActor func fetchChinaVehicleProfile(vin: String, modelContext: ModelContext) async throws -> Profile { fatalError() }
    @MainActor func fetchAndUpdateVehicleStatus(for car: BBVehicle, modelContext: ModelContext, cached: Bool,
                                                 forceVehicleListRefresh: Bool) async throws {
        fatalError("China refresh attempted vehicle list or coordinator")
    }
    @MainActor func fetchVehicleStatus(for car: BBVehicle, modelContext: ModelContext, cached: Bool,
                                       bypassLocalCache: Bool, singleAttempt: Bool) async throws -> Int {
        Probe.reads.append((id, car.id, cached, bypassLocalCache, singleAttempt))
        guard !Probe.deny else { throw CancellationError() }
        if !canUseChinaServices && requiresChinaManualRefresh {
            brand = "kia"; region = "china"
            try modelContext.save()
        }
        return Probe.snapshot
    }
    @MainActor func sendCommand(for car: BBVehicle, command: VehicleCommand, modelContext: ModelContext,
                                preflight: (@MainActor () throws -> Void)?) async throws -> VehicleCommandOutcome {
        try Probe.beforeWrite?()
        try preflight?()
        precondition(KiaVehicleHTTP.userControl)
        Probe.writes.append((id, car.id, nil))
        return .accepted
    }
    @MainActor func startClimate(_ car: BBVehicle, options: ClimateOptions?, modelContext: ModelContext,
                                presetName: String?, presetIcon: String?,
                                preflight: (@MainActor () throws -> Void)?) async throws -> VehicleCommandOutcome {
        Probe.attempts += 1
        precondition(options != nil && presetName != nil && presetIcon != nil && preflight != nil)
        precondition(KiaVehicleHTTP.userControl && car.account === self)
        try preflight?()
        await Task.yield()
        try Probe.beforeWrite?()
        try preflight?()
        Probe.writes.append((id, car.id, options))
        return .accepted
    }
}
SWIFT
cat >>"$work/Check.swift" <<'SWIFT'

@main struct Checks {
    @MainActor static func main() async throws {
        let db = try ModelContainer(for: BBVehicle.self, BBAccount.self, ClimatePreset.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        appModelContainer = db
        let context = db.mainContext
        func add(_ vin: String, _ order: Int, fake: Bool = false) -> BBVehicle {
            let owner = BBAccount()
            owner.username = "synthetic-\(order)"
            if fake { owner.brand = "fake" }
            context.insert(owner)
            let car = BBVehicle(vin, owner)
            car.sortOrder = order
            car.reading = order * 10
            context.insert(car)
            car.account = owner
            return car
        }
        func saveScene(_ car: BBVehicle, _ value: Int) -> ClimatePreset {
            let preset = ClimatePreset(name: "本地场景", iconName: "wind", climateOptions: .init(temperature: value),
                                       isSelected: true, vehicle: car)
            context.insert(preset)
            return preset
        }
        func blocked(_ action: () throws -> Void, line: UInt = #line) {
            do { try action(); fatalError("Unexpected success at \(line)") }
            catch is IntentError {}
            catch { fatalError("Unexpected error at \(line): \(error)") }
        }
        func denied(_ action: () async throws -> Void, line: UInt = #line) async {
            let count = Probe.writes.count
            do { try await action(); fatalError("Unexpected success at \(line)") }
            catch is IntentError {}
            catch { fatalError("Unexpected error at \(line): \(error)") }
            precondition(Probe.writes.count == count)
        }

        let car = add("SAME-VIN", 3), other = add("SAME-VIN", 2), fake = add("SAME-VIN", 1, fake: true)
        let unique = add("UNIQUE", 4)
        let scene = saveScene(car, 21), otherScene = saveScene(other, 26)
        try context.save()
        let store = try WidgetSelectionStore(context: context)
        let all = store.presetEntities()
        let entity = VehicleEntity(from: car, with: .init(), allPresets: all)
        let otherEntity = VehicleEntity(from: other, with: .init(), allPresets: all)
        let fakeEntity = VehicleEntity(from: fake, with: .init(), allPresets: all)
        let lone = VehicleEntity(from: unique, with: .init(), allPresets: all)
        let preset = entity.selectedPreset!, otherPreset = otherEntity.selectedPreset!, synthetic = lone.selectedPreset!
        let offered = try await VehicleQuery().suggestedEntities()
        precondition(offered.map(\.id) == [fake.id, other.id, car.id, unique.id])
        precondition(entity.current(in: offered)?.id == car.id)
        precondition(entity.current(in: [otherEntity]) == nil)
        precondition(entity.current(in: [entity, entity]) == nil)
        precondition(entity.presets.count == 1 && preset.id == scene.id && otherPreset.id == otherScene.id)
        precondition(fakeEntity.selectedPreset?.id == fake.id && synthetic.id == unique.id)
        precondition(store.defaultPreset()?.owner == fake.widgetIdentity)
        precondition(store.vehicle(for: car.widgetIdentity) === car)
        precondition(store.vehicle(for: fake.widgetIdentity) === fake)
        let cached = try WidgetTarget(entity.identity)
        precondition(cached.entity.rangeText == "30 km" && cached.account.id == car.accountId)
        let query = GetVehicleStatusIntent()
        query.vehicle = entity
        let lastReport = try await query.perform()
        precondition(lastReport.value?.identity == car.widgetIdentity && lastReport.value?.rangeText == "30 km")
        precondition(Probe.reads.isEmpty && Probe.writes.isEmpty)
        let lockIntent = LockVehicleControlIntent()
        lockIntent.vehicle = entity
        _ = try await lockIntent.perform()
        precondition(Probe.writes.last?.0 == car.accountId && Probe.writes.last?.1 == car.id)
        precondition(WidgetCommandStatus.beginCommand("Lock", for: car.widgetIdentity))
        precondition(!WidgetCommandStatus.beginCommand("Lock", for: car.widgetIdentity))
        precondition(WidgetCommandStatus.beginCommand("Lock", for: fake.widgetIdentity))
        WidgetCommandStatus.clear(for: fake.widgetIdentity)
        precondition(WidgetCommandStatus.latest(for: car.widgetIdentity) != nil)
        print("PASS same VIN, distinct accounts, simulated rows, sort order, reads, control and duplicate suppression")

        var wrong = entity
        wrong.accountID = other.accountId
        precondition(wrong.current(in: offered) == nil)
        blocked { _ = try WidgetTarget(wrong.identity) }
        wrong = entity; wrong.vin = "OTHER"
        blocked { _ = try WidgetTarget(wrong.identity) }
        wrong = entity; wrong.isSimulated = true
        blocked { _ = try WidgetTarget(wrong.identity) }
        wrong = entity; wrong.id = UUID()
        blocked { _ = try WidgetTarget(wrong.identity) }
        wrong = entity; wrong.accountID = nil; wrong.isSimulated = nil
        blocked { _ = try WidgetTarget(wrong.identity) }
        var legacy = lone
        legacy.accountID = nil; legacy.isSimulated = nil
        precondition(store.vehicle(for: legacy.identity) === unique)
        var oldPreset = preset
        oldPreset.owner = nil; oldPreset.options = nil
        blocked { _ = try WidgetClimateRequest(oldPreset) }
        var oldDefault = synthetic
        oldDefault.owner = nil
        _ = try WidgetClimateRequest(oldDefault)
        let savedAccount = car.accountId
        car.accountId = other.accountId
        precondition(store.vehicle(for: entity.identity) == nil)
        car.accountId = savedAccount
        let originalOwner = car.account!
        car.account = nil
        precondition(store.vehicle(for: entity.identity) == nil)
        car.account = originalOwner
        let otherID = other.id
        other.id = car.id
        precondition(store.vehicle(for: entity.identity) == nil)
        other.id = otherID
        let otherOwner = other.account!, otherAccountID = otherOwner.id
        otherOwner.id = savedAccount
        precondition(store.vehicle(for: entity.identity) == nil)
        otherOwner.id = otherAccountID
        car.isHidden = true
        try context.save()
        let visible = try await VehicleQuery().suggestedEntities()
        let hidden = try await VehicleQuery().entities(for: [car.id])
        precondition(!visible.contains { $0.id == car.id } && hidden.first?.id == car.id)
        precondition(!store.presetEntities().contains { $0.id == scene.id })
        precondition(store.presetEntities(for: [scene.id]).first?.owner == entity.identity)
        _ = try WidgetClimateRequest(preset)
        blocked { _ = try WidgetClimateRequest(preset, vehicle: entity) }
        car.isHidden = false
        try context.save()
        print("PASS identity conflicts, missing owner, duplicate UUIDs, hidden rules and unique legacy selections")

        let summary = WidgetVehicleSummary(car, controls: GarageControl.defaults)
        let data = try JSONEncoder().encode(summary)
        let decoded = try JSONDecoder().decode(WidgetVehicleSummary.self, from: data)
        precondition(decoded.entity.identity == car.widgetIdentity)
        var json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        precondition(json["username"] == nil && json["location"] == nil && json["options"] == nil)
        json.removeValue(forKey: "accountID")
        json.removeValue(forKey: "isSimulated")
        let old = try JSONDecoder().decode(WidgetVehicleSummary.self, from: JSONSerialization.data(withJSONObject: json))
        precondition(old.entity.current(in: offered) == nil && old.entity.current(in: [entity])?.id == car.id)
        appModelContainer = nil
        Probe.shared = [otherEntity, decoded.entity]
        let published = try await VehicleQuery().suggestedEntities()
        precondition(entity.current(in: published)?.identity == entity.identity)
        Probe.shared = [entity, entity]
        let duplicated = try await VehicleQuery().entities(for: [car.id])
        precondition(duplicated.isEmpty)
        appModelContainer = db
        let url = entity.widgetURL!.appending(queryItems: [URLQueryItem(name: "control", value: "doors")])
        let parts = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        let items = Dictionary(uniqueKeysWithValues: parts.queryItems!.map { ($0.name, $0.value!) })
        precondition(parts.path == "/SAME-VIN" && items == ["control": "doors", "vehicleID": car.id.uuidString,
                                                           "accountID": car.accountId.uuidString])
        precondition(legacy.widgetURL == nil && VehicleHomeLink(url)?.resolve(in: context) === car)
        precondition(LiveActivityManager.matchesActivity(vin: car.vin, vehicleId: car.id,
                                                          declared: "", reported: car.vin, id: car.id))
        precondition(!LiveActivityManager.matchesActivity(vin: car.vin, vehicleId: car.id,
                                                           declared: car.vin, reported: "OTHER", id: car.id))
        precondition(!LiveActivityManager.matchesActivity(vin: car.vin, vehicleId: car.id,
                                                           declared: car.vin, reported: car.vin, id: other.id))
        print("PASS old and new display summaries, duplicate snapshots, scoped return URL and original control")

        let button = WidgetActionEntity.allOptions(presets: all).first { $0.presetId == scene.id }!
        precondition(button.climatePreset(for: entity)?.id == scene.id)
        precondition(entity.accepts(preset, in: offered) && !otherEntity.accepts(preset, in: offered))
        precondition(!entity.accepts(oldPreset, in: offered) && lone.accepts(oldDefault, in: offered))
        var editedVehicle = entity
        editedVehicle.presets[0].presetName = "renamed"
        precondition(button.climatePreset(for: editedVehicle) == nil && !editedVehicle.accepts(preset, in: offered))
        precondition(button.climatePreset(for: otherEntity) == nil && button.climatePreset(for: fakeEntity) == nil)
        precondition(WidgetActionEntity.startClimate.climatePreset(for: entity)?.id == scene.id)
        var malformed = button
        malformed.presetId = nil
        precondition(malformed.climatePreset(for: entity) == nil)
        blocked { _ = try WidgetClimateRequest(otherPreset, vehicle: entity) }
        blocked { _ = try WidgetClimateRequest(fakeEntity.selectedPreset) }
        blocked { _ = try WidgetClimateRequest(nil, vehicle: entity) }
        await denied { _ = try await K5RemoteAction.climate.submit(entity) }
        await denied { _ = try await K5RemoteAction.lock.submit(fakeEntity) }
        let approval = try WidgetClimateRequest(preset, vehicle: entity)
        await denied { _ = try await K5RemoteAction.climate.submit(otherEntity, climate: approval) }
        _ = try await K5RemoteAction.climate.submit(entity, climate: approval)
        precondition(Probe.writes.last?.0 == savedAccount && Probe.writes.last?.1 == car.id &&
                     Probe.writes.last?.2 == scene.climateOptions)
        _ = try await WidgetClimateRequest(synthetic).submit()
        precondition(Probe.writes.last?.1 == unique.id && Probe.writes.last?.2 == ClimateOptions())
        let start = button.makeIntent(for: entity) as! StartClimateControlIntent
        let siri = K5ClimateStartIntent()
        siri.message = entity
        siri.subMessage = preset
        let screen = K5WidgetRemoteIntent(vehicle: entity, action: .climate, scene: preset)
        _ = try await start.perform()
        _ = try await screen.perform()
        _ = try await siri.perform()
        precondition(Probe.confirmations == 3 && Probe.writes.suffix(3).allSatisfy {
            $0.0 == savedAccount && $0.1 == car.id && $0.2 == scene.climateOptions
        })
        Probe.onConfirm = { scene.iconName = "snowflake"; try context.save() }
        await denied { _ = try await screen.perform() }
        Probe.onConfirm = nil
        scene.iconName = preset.presetIcon
        try context.save()
        let cross = K5WidgetRemoteIntent(vehicle: otherEntity, action: .climate, scene: preset)
        await denied { _ = try await cross.perform() }
        precondition(Probe.confirmations == 4)
        print("PASS direct Control Center, Lock Screen and Siri paths with a synthetic confirmation")
        print("PASS scoped buttons, cross-vehicle and missing scene refusals, exact selected and synthetic options")

        let before = try WidgetClimateRequest(synthetic)
        let newScene = saveScene(unique, 25)
        try context.save()
        blocked { _ = try WidgetClimateRequest(synthetic) }
        blocked { _ = try WidgetClimateRequest(synthetic, vehicle: lone) }
        let attempts = Probe.attempts
        await denied { _ = try await before.submit() }
        precondition(Probe.attempts == attempts)
        context.delete(newScene)
        try context.save()
        let stale = try WidgetClimateRequest(preset)
        scene.climateOptions.temperature = 24
        try context.save()
        blocked { _ = try WidgetClimateRequest(preset) }
        await denied { _ = try await stale.submit() }
        scene.climateOptions.temperature = 21
        try context.save()
        func interrupt(_ selected: ClimatePresetEntity, _ changes: @escaping () throws -> Void) async throws {
            let request = try WidgetClimateRequest(selected)
            let prior = Probe.attempts
            Probe.beforeWrite = changes
            await denied { _ = try await request.submit() }
            Probe.beforeWrite = nil
            precondition(Probe.attempts == prior + 1)
        }
        try await interrupt(preset) { scene.name = "edited" }
        scene.name = preset.presetName
        try context.save()
        try await interrupt(preset) { originalOwner.username = "replaced"; try context.save() }
        originalOwner.username = "synthetic-3"
        try context.save()
        try await interrupt(preset) { car.regId = "changed"; try context.save() }
        car.regId = "local-registration"
        try context.save()
        try await interrupt(synthetic) { Probe.units = .fahrenheit }
        Probe.units = .celsius
        try await interrupt(synthetic) { _ = saveScene(unique, 18); try context.save() }
        let duplicate = saveScene(other, 23)
        duplicate.id = scene.id
        try context.save()
        blocked { _ = try WidgetClimateRequest(preset) }
        context.delete(duplicate)
        try context.save()
        try await interrupt(preset) { context.delete(scene); try context.save() }
        blocked { _ = try WidgetClimateRequest(preset) }
        let removed = try await WidgetActionQuery().entities(for: [button.id])
        precondition(removed.count == 1 && removed[0].climatePreset(for: entity) == nil)
        print("PASS invalid default, edited, deleted and duplicate scenes, changed login, registration and preflight")

        let web = add("WEB-LOGIN", 8)
        web.account!.username = "china-A12bC34d"
        web.account!.brand = "hyundai"
        web.account!.region = "usa"
        try context.save()
        precondition(!web.isChinaKia && web.account!.requiresChinaManualRefresh)
        for current in [web, other] {
            let count = Probe.reads.count
            let refresh = RefreshVehicleStatusIntent()
            refresh.vehicle = try WidgetTarget(current.widgetIdentity).entity
            let result = try await refresh.perform()
            precondition(result.value?.id == current.id && result.value?.rangeText == "500 km")
            let read = Probe.reads.last!
            precondition(Probe.reads.count == count + 1 && read.0 == current.accountId && read.1 == current.id &&
                         read.2 && read.3 && read.4)
        }
        for denial in [true, false] {
            Probe.deny = denial
            Probe.snapshot = 1
            let count = Probe.reads.count
            let reloads = Probe.reloads
            let refresh = RefreshVehicleStatusIntent()
            refresh.vehicle = otherEntity
            do { _ = try await refresh.perform(); fatalError("Silent refresh refusal") }
            catch let error as IntentError { precondition(error.localizedDescription.contains("未刷新")) }
            precondition(Probe.reads.count == count + 1 && Probe.reloads == reloads)
        }
        let simulatedWeb = add("FAKE-LOGIN", 9, fake: true)
        simulatedWeb.account!.username = "china-1a2b3c4d"
        try context.save()
        let count = Probe.reads.count
        await denied { _ = try await WidgetTarget(simulatedWeb.widgetIdentity).refresh() }
        precondition(Probe.reads.count == count)
        context.delete(car)
        try context.save()
        blocked { _ = try WidgetTarget(entity.identity) }
        print("PASS explicit legacy and China cached snapshots, rejection, older report, no simulated cloud read or fallback")
    }
}
SWIFT

swiftc -parse-as-library -swift-version 6 "$work/Check.swift" -o "$work/check"
/usr/bin/sandbox-exec -p '(version 1) (allow default) (deny network-outbound (remote ip "*:*"))' \
    /usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin HOME="$work" TMPDIR="$work/" "$work/check"
