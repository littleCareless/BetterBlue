#!/bin/bash
# Compile production ownership checks with synthetic SwiftData rows and local
# doubles for ActivityKit, location, weather and status reads. No app or Kit.
set -euo pipefail
cd "$(dirname "$0")/.."
test -x /usr/bin/sandbox-exec || { echo 'Requires macOS sandbox-exec' >&2; exit 1; }
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

offline() {
    /usr/bin/sandbox-exec -p '(version 1) (allow default) (deny network*)' \
        /usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin HOME="$work" \
        CFFIXED_USER_HOME="$work" TMPDIR="$work/" "$@"
}

offline /usr/bin/python3 -I -B - "$work/Check.swift" <<'PY'
import ctypes
import os
from pathlib import Path
import sys

# Query the applied policy. Never try a connection, even to loopback.
check = ctypes.CDLL("/usr/lib/libsandbox.dylib").sandbox_check
check.argtypes = (ctypes.c_int, ctypes.c_char_p, ctypes.c_int)
for operation in (b"network-outbound", b"network-inbound"):
    if check(os.getpid(), operation, 0) != 1:
        sys.exit("Network denial could not be verified")

def block(source, marker):
    start = source.index(marker)
    indent = marker[:len(marker) - len(marker.lstrip())]
    end = source.index("\n" + indent + "}", start)
    return source[start:end + len(indent) + 2]

watch = Path("WatchWidget/WatchComplications.swift").read_text()
page = Path("BetterBlueWatch Watch App/WatchVehicleView.swift").read_text()
settings = Path("BetterBlueWatch Watch App/WatchVehicleSettingsView.swift").read_text()
live = Path("BetterBlue/Utility/LiveActivityManager.swift").read_text()
weather = Path("BetterBlue/Utility/WeatherManager.swift").read_text()
account = Path("BetterBlue/Models/Account.swift").read_text()
vehicle = Path("BetterBlue/Models/Vehicle.swift").read_text()
utility = Path("BetterBlue/Utility/VehicleUtility.swift").read_text()

# Both callers must resolve against the full list, including hidden rows.
entry = block(watch, "    static func entry(in ")
assert "WatchVehicleSelection.resolve(selected, among: vehicles)" in entry
assert "predicate:" not in entry and ".filter" not in entry
assert r"@Query(sort: \BBVehicle.sortOrder) private var allVehicles:" in settings
assert "WatchVehicleSelection.resolve(saved, among: allVehicles)" in settings
assert ".tag(WatchVehicleSelection.key(v))" in settings
assert "vehicleId: target.vehicleId" in block(live, "    func handleWakeupPush()")
assert "WatchVehicleIdentity(currentVehicle, account)" in page

parts = [
    "import Foundation\nimport SwiftData",
    "extension BBVehicle {",
    next(line for line in utility.splitlines() if "var isLive: Bool" in line),
    block(utility, "    struct BindingIdentity:"),
    block(vehicle, "    @MainActor var offlinePages:"),
    "}",
    "@MainActor extension BBAccount {",
    block(account, "    var canUseChinaServices:"),
    block(account, "    var requiresChinaManualRefresh:"),
    block(account, "    private var hasChinaWebLoginIdentity:"),
    block(account, "    var loginKey:"),
    block(account, "    static func loginKey("),
    "}",
    block(watch, "@MainActor\nenum WatchVehicleSelection"),
    block(page, "private struct WatchVehicleIdentity:"),
    """@MainActor private struct WatchPage {
        let currentVehicle: BBVehicle
        let account: BBAccount
        let identity: WatchVehicleIdentity
        let modelContext: ModelContext
        var isVisible = true""",
    block(page, "    private var isCurrent:"),
    block(page, "    private func checkTarget()"),
    """    func accepts() -> Bool {
        do { try checkTarget(); return true }
        catch is CancellationError { return false }
        catch { fatalError("Unexpected target error") }
    }
}""",
    "@MainActor final class LiveActivityManager {",
    block(live, "    nonisolated static func activity(forVIN"),
    block(live, "    nonisolated static func matchesActivity("),
    block(live, "    struct VehicleSnapshot:"),
    block(live, "    private static func isUnrecoverableWakeupError("),
    "    private struct SkippedStatusRefresh: Error {}",
    block(live, "    private func updateVehicleStatus("),
    "}",
    "@MainActor final class WeatherManager {",
    block(weather, "    struct Scope:"),
    """    private var selected: Scope?
    private var snapshot: KiaWeatherSnapshot?
    private var debugOverride: KiaWeatherType?
    private var activeTask: Task<Void, Never>?
    private let log = AppLogger()
    private(set) var isRefreshing = false
    func finish() async { await activeTask?.value }
    private func resolveCoordinate(vehicle: BBVehicle?) async -> (latitude: Double, longitude: Double)? {
        Probe.beforeCoordinate?()
        return (0, 0)
    }""",
    block(weather, "    func select("),
    block(weather, "    private var effectiveWeather:"),
    block(weather, "    func renderWeather("),
    block(weather, "    func badgeText("),
    block(weather, "    func badgeSymbol("),
    block(weather, "    func cancel("),
    block(weather, "    func refresh("),
    "}",
]
code = "\n".join(parts)
for prohibited in ("URLSession", "Keychain", "UserDefaults.", "createSharedModelContainer(",
                   "CLLocationManager", "import BetterBlueKit", "SecItem", "FileManager."):
    if prohibited in code:
        sys.exit("Unexpected dependency in extracted code: " + prohibited)
Path(sys.argv[1]).write_text(code + "\n")
PY

cat >>"$work/Check.swift" <<'SWIFT'

enum Brand: String { case kia, hyundai, fake }
enum Region: String { case china, usa }
@MainActor enum BetterBlueApp { static var offlineReview = false }
@Model final class BBAccount {
    var id = UUID()
    var username = "fixture"
    var brand = "kia"
    var region = "china"
    var password: String { "" }
    var pin: String { "" }
    var brandEnum: Brand { Brand(rawValue: brand)! }
    var regionEnum: Region { Region(rawValue: region)! }
    var isSimulatedAccount: Bool { brandEnum == .fake }
    @MainActor static var offlineReview: Bool { BetterBlueApp.offlineReview }
    @Relationship(deleteRule: .cascade) var vehicles: [BBVehicle]? = []
    init() {}

    enum Device { case liveActivity }
    @MainActor func initialize(modelContext: ModelContext, deviceType: Device) async throws {
        Probe.starts.append(id)
        Probe.afterInitialize?(self)
    }
    @MainActor func fetchChinaWeather(lat: Double, lon: Double) async -> KiaWeatherSnapshot? {
        Probe.weatherReads.append(id)
        Probe.beforeWeatherReply?()
        return KiaWeatherSnapshot(weatherType: .snowy)
    }
}

@Model final class BBVehicle {
    var id = UUID()
    var accountId: UUID
    var vin: String
    var regId = "registration"
    var displayName = "fixture"
    var chargingColorName: String?
    var isHidden = false
    @Relationship(inverse: \BBAccount.vehicles) var storedAccount: BBAccount?
    // SwiftData forbids persisting a relationship across contexts. Present
    // a stale reference only to the extracted guards, never to its store.
    @Transient var staleOwner: BBAccount?
    var account: BBAccount? { staleOwner ?? storedAccount }
    init(_ vin: String, _ owner: BBAccount) { self.vin = vin; accountId = owner.id }
}

struct AppLogger {
    static let liveActivity = Self()
    func error(_ text: String) {}
    func debug(_ text: String) {}
}
struct APIError: Error {
    enum Kind { case invalidCredentials, invalidVehicleSession, failedRetryLogin, serverError }
    let errorType: Kind
}
struct VehicleStatus: Sendable { let vin: String }
struct VehicleActivityAttributes: Sendable { let vin: String; let vehicleId: UUID }
struct Activity<Attributes: Sendable>: Sendable {
    struct State: Sendable { let status: VehicleStatus }
    struct Content: Sendable { let state: State }
    let attributes: Attributes
    let content: Content
    static var activities: [Activity<VehicleActivityAttributes>] { Cards.active }
}
enum Cards {
    @TaskLocal static var active: [Activity<VehicleActivityAttributes>] = []
}
@MainActor enum Probe {
    static var starts: [UUID] = [], statusReads: [UUID] = [], weatherReads: [UUID] = []
    static var afterInitialize: ((BBAccount) -> Void)?
    static var beforeStatusReply: ((BBVehicle) -> Void)?
    static var beforeCoordinate: (() -> Void)?
    static var beforeWeatherReply: (() -> Void)?
    static var cache: [KiaPageCache: KiaWeatherSnapshot] = [:]
    static var saves = 0
}
@MainActor struct VehicleRefreshCoordinator {
    static let shared = Self()
    enum Reason { case systemUpdate }
    func refresh(_ car: BBVehicle, context: ModelContext, reason: Reason, cached: Bool) async throws -> VehicleStatus? {
        Probe.statusReads.append(car.id)
        Probe.beforeStatusReply?(car)
        return VehicleStatus(vin: car.vin)
    }
}

enum KiaWeatherType: String {
    case sunny, cloudy, rainy, snowy, foggy, hazy
    func sfSymbol(isNight: Bool) -> String { rawValue }
}
enum VehicleRenderBridge { typealias Weather = KiaWeatherType }
struct KiaWeatherSnapshot {
    let weatherType: KiaWeatherType
    var conditionText: String { weatherType.rawValue }
    var formattedTemp: String? { nil }
    static func isNight() -> Bool { false }
}
struct KiaPageCache: Hashable {
    let account: UUID
    let vehicle: String
    struct Entry { let value: KiaWeatherSnapshot }
    @MainActor func load(_ key: String, as type: KiaWeatherSnapshot.Type) -> Entry? {
        precondition(key == "weather")
        return Probe.cache[self].map(Entry.init)
    }
    @MainActor func save(_ value: KiaWeatherSnapshot, as key: String) {
        precondition(key == "weather")
        Probe.saves += 1
        Probe.cache[self] = value
    }
}

private extension LiveActivityManager {
    enum Outcome: Equatable { case orphan, skipped, refreshed(UUID) }
    func wake(_ db: ModelContainer, _ vin: String, _ id: UUID?) async throws -> Outcome {
        do {
            guard let (status, row) = try await updateVehicleStatus(vin: vin, vehicleId: id, container: db)
            else { return .orphan }
            precondition(status.vin == row.vin)
            return .refreshed(row.id)
        } catch is SkippedStatusRefresh { return .skipped }
    }
    static func checkErrors() {
        for type in [APIError.Kind.invalidCredentials, .failedRetryLogin] {
            precondition(isUnrecoverableWakeupError(APIError(errorType: type)))
        }
        for type in [APIError.Kind.invalidVehicleSession, .serverError] {
            precondition(!isUnrecoverableWakeupError(APIError(errorType: type)))
        }
        precondition(!isUnrecoverableWakeupError(CancellationError()))
    }
}

@main @MainActor struct Checks {
    static var total = 0
    static var failures = 0
    static func check(_ ok: Bool, _ message: String) {
        total += 1
        if !ok { failures += 1; print("FAIL \(message)") }
    }

    static func main() async throws {
        let db = try ModelContainer(for: BBAccount.self, BBVehicle.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let context = db.mainContext
        context.autosaveEnabled = false
        func add(_ vin: String, _ name: String) -> BBVehicle {
            let owner = BBAccount()
            owner.username = name
            context.insert(owner)
            let car = BBVehicle(vin, owner)
            context.insert(car)
            car.storedAccount = owner
            return car
        }
        let a = add("SAME-VIN", "first"), b = add("SAME-VIN", "second"), single = add("UNIQUE", "third")
        try context.save()
        let owner = a.account!, other = b.account!
        let binding = BBVehicle.BindingIdentity(a, in: context)!
        check(binding.matches(a, in: context) && !binding.matches(b, in: context), "same VIN, different binding")
        typealias Pick = WatchVehicleSelection
        let aKey = Pick.key(a), bKey = Pick.key(b)
        check(aKey == "v2|\(owner.id.uuidString)|\(a.id.uuidString)" && aKey != bKey, "Watch key format")
        for rows in [[a, b], [b, a]] {
            check(Pick.resolve(aKey, among: rows) === a && Pick.resolve(bKey, among: rows) === b, "Watch same VIN")
            check(Pick.resolve(a.vin, among: rows) == nil, "Watch ambiguous legacy VIN")
        }
        check(Pick.resolve(single.vin, among: [b, single]) === single, "Watch unique legacy VIN")
        check(Pick.resolve(aKey, among: [a, a]) == nil, "Watch duplicate scoped key")
        for stale in [aKey, "MISSING", "v2|broken", "v2|\(owner.id)|\(b.id)"] {
            check(Pick.resolve(stale, among: [b, single]) == nil, "Watch stale selection must not fall back")
        }
        a.isHidden = true
        check(Pick.resolve(aKey, among: [a, b]) == nil && Pick.resolve(a.vin, among: [a, b]) == nil,
              "Watch hidden explicit choice and hidden legacy duplicate")
        check(Pick.resolve(nil, among: [a, b]) === b && Pick.resolve("", among: [a]) == nil,
              "Watch automatic selection skips hidden rows")
        a.isHidden = false
        let identity = WatchVehicleIdentity(a, owner)
        var page = WatchPage(currentVehicle: a, account: owner, identity: identity, modelContext: context)
        check(page.accepts(), "Watch current session")
        let cancelled = Task { @MainActor [page] in page.accepts() }
        cancelled.cancel()
        check(!(await cancelled.value), "Watch cancelled session")
        page.isVisible = false
        check(!page.accepts(), "Watch session after disappearance")
        page.isVisible = true
        a.isHidden = true
        check(!page.accepts() && !binding.matches(a, in: context), "hidden during confirmation")
        a.isHidden = false
        a.accountId = other.id
        check(!page.accepts() && !Pick.available(a) && !binding.matches(a, in: context), "account ID mismatch")
        a.accountId = owner.id
        a.staleOwner = other
        check(!page.accepts() && !Pick.available(a), "Watch replaced account relationship")
        a.staleOwner = nil
        a.regId = "changed"
        check(!page.accepts() && !binding.matches(a, in: context), "changed registration")
        a.regId = b.regId
        owner.username = "new-login"
        check(!page.accepts() && !binding.matches(a, in: context), "changed login")
        owner.username = "first"
        owner.brand = "fake"
        check(!page.accepts(), "Watch simulated identity switch")
        owner.brand = "kia"
        check(page.accepts(), "Watch valid session restored")
        let removedBinding = BBVehicle.BindingIdentity(single, in: context)!
        let oldKey = Pick.key(single)
        context.delete(single)
        check(!Pick.available(single) && !removedBinding.matches(single, in: context), "pending deletion")
        try context.save()
        check(!Pick.available(single) && Pick.resolve(oldKey, among: [a, b]) == nil &&
              !removedBinding.matches(single, in: context), "removed row")
        try await weatherChecks(db, a, b)
        activityChecks(a, b)
        try await wakeupChecks(db, a, b)
        guard failures == 0 else { print("FAILED \(failures) ownership checks"); exit(1) }
        print("PASS Watch pinned, automatic and legacy selections, removal and current session")
        print("PASS vehicle binding across account, login, VIN, registration, row ID and context changes")
        print("PASS push cards, wakeups, empty VIN, duplicate IDs and session errors")
        print("PASS weather scope, cached snapshots and identity changes during asynchronous reads")
        print("PASS \(total) ownership checks under verified network denial")
    }

    static func activityChecks(_ a: BBVehicle, _ b: BBVehicle) {
        typealias Live = LiveActivityManager
        typealias Card = Activity<VehicleActivityAttributes>
        func card(_ id: UUID, _ declared: String, _ reported: String) -> Card {
            Card(attributes: .init(vin: declared, vehicleId: id),
                 content: .init(state: .init(status: .init(vin: reported))))
        }
        let vin = a.vin
        let empty = card(a.id, "", ""), filled = card(a.id, "", vin), other = card(b.id, vin, vin)
        Cards.$active.withValue([empty]) {
            check(Live.activity(forVIN: "", vehicleId: a.id) != nil, "push card with both VINs empty")
            check(Live.activity(forVIN: vin, vehicleId: a.id) != nil, "first update of push card")
            check(Live.activity(forVIN: "", vehicleId: b.id) == nil && Live.activity(forVIN: vin) == nil &&
                  Live.activity(forVIN: "") == nil, "empty card requires exact UUID")
        }
        Cards.$active.withValue([other, filled]) {
            check(Live.activity(forVIN: vin, vehicleId: a.id)?.attributes.vehicleId == a.id, "reported VIN by UUID")
            check(Live.activity(forVIN: "", vehicleId: b.id)?.attributes.vehicleId == b.id, "empty query with UUID")
            check(Live.activity(forVIN: vin) == nil && Live.activity(forVIN: vin, vehicleId: UUID()) == nil,
                  "same VIN never overrides a missing UUID or a duplicate")
        }
        Cards.$active.withValue([filled, filled]) {
            check(Live.activity(forVIN: vin, vehicleId: a.id) == nil, "duplicate activity UUID")
        }
        for (declared, reported) in [(vin, "OTHER"), ("OTHER", vin), ("", "OTHER"), ("OTHER", "")] {
            check(!Live.matchesActivity(vin: vin, vehicleId: a.id, declared: declared, reported: reported, id: a.id),
                  "conflicting activity VINs")
        }
        check(Live.matchesActivity(vin: vin, vehicleId: nil, declared: vin, reported: "", id: a.id),
              "unambiguous declared VIN")
        Live.checkErrors()
    }

    static func weatherChecks(_ db: ModelContainer, _ a: BBVehicle, _ b: BBVehicle) async throws {
        typealias Scope = WeatherManager.Scope
        let context = db.mainContext, owner = a.account!, other = b.account!
        let baseline = Scope(a)!
        let binding = BBVehicle.BindingIdentity(a, in: context)!
        // Change just one identity field at a time. The replacement remains
        // valid on its own but must not match the selection held by a caller.
        func changed(_ field: String) {
            let next = Scope(a)
            check(next != nil && next != baseline && next?.cache != baseline.cache, "weather scope and cache after \(field)")
            check(BBVehicle.BindingIdentity(a, in: context) != nil && !binding.matches(a, in: context),
                  "existing binding rejected after \(field)")
        }
        a.id = UUID()
        changed("vehicle UUID change")
        a.id = baseline.vehicle
        a.vin = "NEW-VIN"
        changed("VIN change")
        a.vin = baseline.vin
        a.regId = "another-registration"
        changed("registration change")
        a.regId = baseline.registration
        owner.username = "replacement"
        changed("login change")
        owner.username = " FIRST \n"
        check(binding.matches(a, in: context) && Scope(a) == baseline, "equivalent normalized login")
        owner.username = "first"
        other.username = owner.username
        a.staleOwner = other
        a.accountId = other.id
        changed("account UUID change with same login")
        a.accountId = owner.id
        a.staleOwner = nil
        other.username = "second"
        check(Scope(nil) == nil && Scope(b) != baseline, "weather same VIN, different accounts")
        check(baseline.account == owner.id && baseline.vehicle == a.id && baseline.registration == a.regId &&
              baseline.vin == a.vin, "weather scope uses the selected row")
        let anotherContext = ModelContext(db)
        let stale = try anotherContext.fetch(FetchDescriptor<BBAccount>()).first { $0.id == owner.id }!
        precondition(stale !== owner && stale.loginKey == owner.loginKey && stale.modelContext === anotherContext)
        a.staleOwner = stale
        check(Scope(a) == nil, "weather owner in a different context")
        check(!WatchVehicleSelection.available(a), "Watch owner in a different context")
        check(!binding.matches(a, in: context), "binding to foreign account context")
        a.staleOwner = nil
        check(!binding.matches(a, in: anotherContext), "binding to foreign vehicle context")
        // Isolate owner deletion from the cascade that would also delete the car.
        let deleted = BBAccount()
        deleted.id = owner.id
        deleted.username = owner.username
        context.insert(deleted)
        try context.save()
        a.staleOwner = deleted
        precondition(Scope(a) == baseline)
        context.delete(deleted)
        precondition(deleted.isDeleted && a.isLive)
        check(Scope(a) == nil, "weather owner pending deletion")
        check(!WatchVehicleSelection.available(a), "Watch owner pending deletion")
        check(!binding.matches(a, in: context), "binding owner pending deletion")
        a.staleOwner = nil
        try context.save()
        a.isHidden = true
        check(Scope(a) == nil, "weather hidden vehicle")
        a.isHidden = false
        a.accountId = other.id
        check(Scope(a) == nil, "weather account ID mismatch")
        a.accountId = owner.id
        a.vin = ""
        check(Scope(a) == nil && !binding.matches(a, in: context), "empty VIN")
        a.vin = b.vin
        a.regId = ""
        check(Scope(a) == nil, "weather empty registration")
        a.regId = b.regId
        owner.brand = "fake"
        check(Scope(a) == nil, "weather simulated garage")
        owner.brand = "kia"
        owner.region = "usa"
        check(Scope(a) == nil, "weather unsupported region")
        owner.region = "china"
        BetterBlueApp.offlineReview = true
        check(Scope(a) == nil, "weather offline review")
        BetterBlueApp.offlineReview = false
        check(Scope(a) == baseline && binding.matches(a, in: context), "original valid identity restored")

        let weather = WeatherManager()
        Probe.cache[a.offlinePages] = .init(weatherType: .foggy)
        weather.select(a)
        check(weather.renderWeather(for: a) == .sunny, "unscoped legacy weather cannot be adopted")
        weather.select(nil)
        let otherScope = Scope(b)!
        Probe.cache[baseline.cache] = .init(weatherType: .rainy)
        Probe.cache[otherScope.cache] = .init(weatherType: .cloudy)
        weather.select(a)
        check(weather.renderWeather(for: a) == .rainy && weather.renderWeather(for: b) == .sunny &&
              weather.badgeSymbol(for: b) == "sunny", "weather render only for selected owner")
        owner.username = "replacement"
        weather.select(a)
        check(weather.renderWeather(for: a) == .sunny && weather.badgeText(account: owner.id, registration: a.regId) == nil,
              "reselecting the same row with another login must not restore old weather")
        owner.username = "first"
        weather.select(a)
        check(weather.badgeText(account: owner.id, registration: a.regId) == "rainy" &&
              weather.badgeText(account: other.id, registration: b.regId) == nil &&
              weather.badgeText(account: owner.id, registration: "changed") == nil, "weather badge ownership")
        weather.refresh(account: other, vehicle: a)
        weather.refresh(account: other, vehicle: b)
        await weather.finish()
        check(Probe.weatherReads.isEmpty, "weather noncurrent account or vehicle")
        Probe.beforeCoordinate = { owner.username = "replaced" }
        weather.refresh(account: owner, vehicle: a)
        await weather.finish()
        Probe.beforeCoordinate = nil
        check(Probe.weatherReads.isEmpty && Probe.saves == 0 && weather.renderWeather(for: a) == .sunny,
              "login changed during location resolution")
        owner.username = "first"
        Probe.beforeWeatherReply = { a.isHidden = true }
        weather.refresh(account: owner, vehicle: a)
        await weather.finish()
        a.isHidden = false
        check(Probe.weatherReads == [owner.id] && Probe.saves == 0 && weather.renderWeather(for: a) == .rainy,
              "hidden while awaiting weather reply")
        Probe.beforeWeatherReply = { weather.select(b) }
        weather.refresh(account: owner, vehicle: a)
        await weather.finish()
        Probe.beforeWeatherReply = nil
        check(Probe.weatherReads == [owner.id, owner.id] && Probe.saves == 0 && weather.renderWeather(for: b) == .cloudy,
              "switched owners while awaiting weather reply")
        weather.refresh(account: other, vehicle: b)
        await weather.finish()
        check(!weather.isRefreshing && Probe.saves == 1 && Probe.weatherReads.last == other.id &&
              Probe.cache[baseline.cache]?.weatherType == .rainy && Probe.cache[otherScope.cache]?.weatherType == .snowy,
              "valid weather reply saved only for current owner")
        weather.select(nil)
        check(weather.renderWeather(for: b) == .sunny && weather.badgeText(account: other.id, registration: b.regId) == nil,
              "cleared selection forgets snapshot")
    }

    static func wakeupChecks(_ db: ModelContainer, _ a: BBVehicle, _ b: BBVehicle) async throws {
        let context = db.mainContext, owner = a.account!, other = b.account!
        let manager = LiveActivityManager(), vin = a.vin, id = a.id
        func expect(_ query: String, _ uuid: UUID?, _ expected: LiveActivityManager.Outcome,
                    _ message: String) async throws {
            let result = try await manager.wake(db, query, uuid)
            check(result == expected, message)
        }
        try context.save()
        try await expect(vin, nil, .orphan, "ambiguous wakeup VIN")
        try await expect("", nil, .orphan, "wakeup without identity")
        try await expect(vin, UUID(), .orphan, "wakeup missing UUID must not fall back")
        try await expect("WRONG", id, .orphan, "wakeup conflicting VIN")
        try await expect("", id, .skipped, "China wakeup blocked before initialization")
        owner.region = "usa"
        owner.username = "china-1234abcd"
        try context.save()
        try await expect(vin, id, .skipped, "legacy China login blocked")
        owner.username = "first"
        owner.brand = "fake"
        try context.save()
        try await expect(vin, id, .skipped, "simulated wakeup blocked")
        owner.brand = "kia"
        other.region = "usa"
        try context.save()
        BetterBlueApp.offlineReview = true
        try await expect(vin, id, .skipped, "offline review wakeup blocked")
        BetterBlueApp.offlineReview = false
        a.isHidden = true
        try context.save()
        try await expect("", id, .orphan, "hidden push target")
        try await expect(vin, nil, .orphan, "hidden row still makes VIN ambiguous")
        a.isHidden = false
        a.accountId = other.id
        try context.save()
        try await expect(vin, id, .orphan, "wakeup owner mismatch")
        a.accountId = owner.id
        let bID = b.id
        b.id = id
        try context.save()
        try await expect("", id, .orphan, "duplicate local UUID")
        b.id = bID
        try context.save()
        check(Probe.starts.isEmpty && Probe.statusReads.isEmpty, "invalid wakeups made no reads")

        Probe.afterInitialize = { $0.username = "replaced" }
        try await expect("", id, .skipped, "login changed during initialization")
        Probe.afterInitialize = { $0.vehicles?.first?.isHidden = true }
        try await expect(vin, id, .skipped, "hidden during initialization")
        Probe.afterInitialize = { $0.vehicles?.first?.accountId = UUID() }
        try await expect(vin, id, .skipped, "owner mismatch during initialization")
        Probe.afterInitialize = nil
        check(Probe.starts == Array(repeating: owner.id, count: 3) && Probe.statusReads.isEmpty, "revalidate before status read")
        Probe.beforeStatusReply = { $0.regId = "new registration" }
        try await expect("", id, .skipped, "registration changed during status read")
        Probe.beforeStatusReply = nil
        try await expect("", id, .refreshed(id), "empty push VIN resolved by local UUID")
        try await expect(vin, bID, .refreshed(bID), "same VIN second account")
        check(Probe.statusReads == [id, id, bID] && Probe.starts.suffix(2) == [owner.id, other.id],
              "wakeups only read the intended rows")
        owner.region = "china"
        context.delete(a)
        check(WeatherManager.Scope(a) == nil, "weather pending vehicle deletion")
        try context.save()
        check(WeatherManager.Scope(a) == nil, "weather detached vehicle")
        try await expect(vin, id, .orphan, "removed push target must not fall back to second account")
        try await expect(vin, nil, .refreshed(bID), "unique legacy wakeup VIN")
    }
}
SWIFT

# macOS cannot apply another sandbox to swift-plugin-server inside this one.
# Keep the compiler and its SDK macro helpers under the same network denial.
offline /usr/bin/swiftc -Xfrontend -disable-sandbox -parse-as-library -swift-version 6 -module-cache-path "$work/modules" \
    "$work/Check.swift" -o "$work/check"
offline "$work/check"
