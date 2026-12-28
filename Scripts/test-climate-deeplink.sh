#!/bin/bash
# Exercise the URL handler and SwiftData relationships with synthetic, in-memory
# records. No app container, credentials, biometrics, network client or device.
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
test -x /usr/bin/sandbox-exec

# Verify wiring outside the isolated test double. In particular, both the first
# write and a permitted auth retry must pass the same final preflight.
python3 - "$work/Check.swift" <<'PY'
from pathlib import Path
import sys

app = Path("BetterBlue/BetterBlueApp.swift").read_text()
account = Path("BetterBlue/Models/Account.swift").read_text()
start = account.split("    func startClimate(", 1)[1].split("\n    }", 1)[0]
send = account.split("    func sendCommand(", 1)[1].split("\n    }", 1)[0]
assert "preflight: preflight" in start
assert send.count("RemoteControlAuth.authorize(") == 1
writes = send.split("api.sendCommandWithOutcome(")
assert len(writes) > 1
assert writes[0].index("RemoteControlAuth.authorize(") < writes[0].rindex("try preflight?()")
assert all("try preflight?()" in part for part in writes[:-1])
assert ".modifier(WindowDeepLinks(covered: coveringHome))" in app
links = app[app.index("private struct WindowDeepLinks:"):app.index("@MainActor\nclass AppDelegate:")]
assert ".onOpenURL { url in\n                guard !Self.offlineReview" in links
assert "phase == .active && !covered" in links and "climate.sceneChanged(next)" in links
assert "climate.confirm(prompt.id, in: context)" in links and "车内无人及宠物" in links
assert links.count("account.startClimate(") == 1
for forbidden in ("userControl", "RemoteControlAuth.", "fetchVehicleStatus", "createSharedModelContainer", "URLSession"):
    assert forbidden not in links
preset = Path("BetterBlue/Models/ClimatePreset.swift").read_text()
Path(sys.argv[1]).write_text("import Foundation\nimport SwiftData\nimport SwiftUI\n" +
                             preset[preset.index("@Model"):preset.index("// MARK:")] + links)
PY
cat >>"$work/Check.swift" <<'SWIFT'
#if os(macOS)
@MainActor final class UIApplication {
    static let shared = UIApplication()
    var applicationState = ScenePhase.active
    var isProtectedDataAvailable = true
}
#endif
@MainActor enum BetterBlueApp { static var offlineReview = false }
extension Notification.Name { static let selectVehicle = Notification.Name("fixture") }
struct ChinaBrandProfile {
    var displayName = "Fixture"
    static func matching(_ url: URL) -> Self? { nil }
}
enum BBLogger {
    enum Category { case app }
    static func info(_ category: Category, _ message: String) {}
}
struct AppLogger {
    static let app = Self()
    func error(_ message: String) {}
}
struct APIError: Error {
    enum Kind { case invalid, statusVerificationTimeout }
    var message: String
    var errorType = Kind.invalid
}
enum Brand: String { case kia, fake, hyundai }
enum Region: String { case china, usa }
struct ClimateOptions: Codable, Equatable {
    var preferredUnits: Int = 0
    var duration = 10
    var climate = true
    var kiaSceneSummary: String { "\(duration) min" }
}
@MainActor final class AppSettings {
    static let shared = AppSettings()
    var preferredTemperatureUnit = 1
}
@Model final class BBVehicle {
    var id = UUID()
    var vin: String
    var regId = "registration"
    var displayName = "本地车辆"
    var isHidden = false
    var accountId: UUID
    @Relationship(inverse: \BBAccount.vehicles) var account: BBAccount?
    @Relationship(deleteRule: .cascade) var climatePresets: [ClimatePreset]? = []
    var safeClimatePresets: [ClimatePreset] { climatePresets ?? [] }
    var isLive: Bool { !isDeleted && modelContext != nil }
    init(_ vin: String, _ owner: BBAccount) { self.vin = vin; accountId = owner.id }
}
@Model final class BBAccount {
    var id = UUID()
    var brand = Brand.kia.rawValue
    var region = Region.china.rawValue
    var loginKey = "fixture"
    var simulated = false
    var legacy = false
    @Relationship(deleteRule: .cascade) var vehicles: [BBVehicle]? = []
    var safeVehicles: [BBVehicle] { vehicles ?? [] }
    var brandEnum: Brand { Brand(rawValue: brand) ?? .hyundai }
    var regionEnum: Region { Region(rawValue: region) ?? .usa }
    var isSimulatedAccount: Bool { simulated || brandEnum == .fake }
    var requiresChinaManualRefresh: Bool { legacy || regionEnum == .china }
    var canUseChinaServices: Bool { brandEnum == .kia && regionEnum == .china && !isSimulatedAccount }
    init() {}
    @MainActor func startClimate(_ vehicle: BBVehicle, options: ClimateOptions?, modelContext: ModelContext,
                                 presetName: String?, presetIcon: String?,
                                 preflight: (@MainActor () throws -> Void)?) async throws {
        Probe.attempts += 1
        await Task.yield()
        try Probe.beforeWrite?()
        try preflight?()
        Probe.writes.append((vehicle.id, presetName, presetIcon, options))
        if Probe.timeout { throw APIError(message: "fixture", errorType: .statusVerificationTimeout) }
    }
}
@MainActor enum Probe {
    static var attempts = 0
    static var writes: [(UUID, String?, String?, ClimateOptions?)] = []
    static var beforeWrite: (() throws -> Void)?
    static var timeout = false
    static var watchers = 0, failures = 0, waiting = 0
}
@MainActor enum CommandNotification {
    static func failure(_ title: String, _ body: String, vin: String) { Probe.failures += 1 }
    static func pending(_ title: String, _ body: String, vin: String) { Probe.waiting += 1 }
}
@MainActor enum CommandCompletionWatcher {
    struct Status { var climateStatus: Climate { Climate() } }
    struct Climate { var airControlOn = false }
    static func watch(vehicle: BBVehicle, modelContext: ModelContext, expected: @escaping @Sendable (Status) -> Bool,
                      successTitle: String, successBody: String, timeoutBody: String) { Probe.watchers += 1 }
}

#if os(macOS)
private extension ClimateLinkGate {
    func finish() async { await submission?.value }
}

@main struct Checks {
    @MainActor static func main() async throws {
        let db = try ModelContainer(for: BBVehicle.self, BBAccount.self, ClimatePreset.self,
                                    configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let context = db.mainContext
        let owner = BBAccount(), second = BBAccount()
        context.insert(owner)
        context.insert(second)
        func add(_ vin: String, to account: BBAccount) -> BBVehicle {
            let car = BBVehicle(vin, account)
            context.insert(car)
            car.account = account
            return car
        }
        let car = add("K5-ONE", to: owner), other = add("K5-TWO", to: second)
        let scene = ClimatePreset(name: "本地场景", iconName: "wind", climateOptions: ClimateOptions(duration: 7), vehicle: car)
        context.insert(scene)
        try context.save()

        func link(_ vin: String, _ id: UUID) -> LegacyClimateLink {
            let url = URL(string: "betterblue://startClimate/\(vin)?presetId=\(id)&presetName=external&presetIcon=external")!
            return LegacyClimateLink(url)!
        }
        let route = link(car.vin, scene.id)
        let plain = link(other.vin, other.id)
        let id = scene.id.uuidString
        for malformed in [
            "kia-china://startClimate/K5-ONE?presetId=\(id)", "betterblue://vehicle/K5-ONE?presetId=\(id)",
            "betterblue://startClimate/K5-ONE", "betterblue://startClimate/K5-ONE?presetName=Default",
            "betterblue://startClimate/K5-ONE?presetId", "betterblue://startClimate/K5-ONE?presetId=bad",
            "betterblue://startClimate/K5-ONE?presetId=\(id)&presetId=\(id)",
            "betterblue://startClimate/K5-ONE?presetId=\(id)&control=engine",
            "betterblue://startClimate/K5-ONE/extra?presetId=\(id)", "betterblue://startClimate/%2FK5-ONE?presetId=\(id)",
            "betterblue://startClimate/?presetId=\(id)", "betterblue://u@startClimate/K5-ONE?presetId=\(id)",
            "betterblue://startClimate:42/K5-ONE?presetId=\(id)", "betterblue://startClimate/K5-ONE?presetId=\(id)#x"
        ] { precondition(LegacyClimateLink(URL(string: malformed)!) == nil, malformed) }
        precondition(plain.resolve(in: context)?.selection.options.preferredUnits == 1)
        precondition(route.resolve(in: context)?.selection.presetName == "本地场景")
        for invalid in [link(car.vin, car.id), link(other.vin, scene.id), link(car.vin, other.id),
                        link(car.vin, UUID()), link("MISSING", scene.id)] {
            precondition(invalid.resolve(in: context) == nil)
        }
        print("PASS legacy URL grammar, local metadata, synthetic default, cross-car and missing IDs")

        func blocked() { precondition(route.resolve(in: context) == nil) }
        car.isHidden = true; blocked(); car.isHidden = false
        car.accountId = second.id; blocked(); car.accountId = owner.id
        car.regId = " "; blocked(); car.regId = "registration"
        owner.brand = "fake"; blocked(); owner.brand = "kia"
        owner.simulated = true; blocked(); owner.simulated = false
        owner.brand = "hyundai"; blocked(); owner.brand = "kia"
        owner.region = "usa"; owner.legacy = true; blocked(); owner.region = "china"; owner.legacy = false
        let copy = add(car.vin, to: second)
        try context.save()
        blocked()
        let home = "betterblue://vehicle/\(car.vin)"
        func vehicleLink(_ query: String) -> VehicleHomeLink? {
            VehicleHomeLink(URL(string: home + query)!)
        }
        let scoped = "?control=doors&vehicleID=\(copy.id)&accountID=\(second.id)"
        precondition(vehicleLink(scoped)?.resolve(in: context) === copy)
        precondition(vehicleLink(scoped)?.control == "doors")
        precondition(vehicleLink("?vehicleID=\(copy.id)&accountID=\(owner.id)")?.resolve(in: context) == nil)
        precondition(vehicleLink("?control=doors")?.resolve(in: context) == nil)
        for bad in [scoped + "&control=engine", scoped + "&accountID=\(owner.id)", "?vehicleID=\(car.id)",
                    "?vehicleID=bad&accountID=\(owner.id)", "?accountID=\(owner.id)", "/more", "?control", "#x"] {
            precondition(vehicleLink(bad) == nil)
        }
        copy.isHidden = true
        precondition(vehicleLink(scoped)?.resolve(in: context) == nil)
        precondition(vehicleLink("")?.resolve(in: context) == nil)
        context.delete(copy)
        try context.save()
        precondition(vehicleLink(scoped)?.resolve(in: context) == nil)
        precondition(vehicleLink("")?.resolve(in: context) === car)
        precondition(VehicleHomeLink(notificationVIN: car.vin)?.resolve(in: context) === car)
        precondition(Probe.writes.isEmpty)
        print("PASS widget return links match both local identities and VIN, ambiguity and removal refuse fallback")
        let duplicate = ClimatePreset(name: "重复", climateOptions: .init(), vehicle: car)
        duplicate.id = scene.id
        context.insert(duplicate)
        try context.save()
        blocked()
        context.delete(duplicate)
        try context.save()
        print("PASS hidden, inconsistent, simulated, legacy, duplicate vehicles and presets")

        let gate = ClimateLinkGate(), otherWindow = ClimateLinkGate()
        gate.sceneChanged(.active)
        otherWindow.sceneChanged(.active)
        BetterBlueApp.offlineReview = true
        gate.open(route, in: context)
        precondition(gate.pending == nil)
        BetterBlueApp.offlineReview = false
        func open() -> UUID {
            gate.open(route, in: context)
            precondition(gate.pending?.selection != nil)
            return gate.pending!.id
        }
        let abandoned = open()
        gate.dismiss(abandoned)
        let stale = open()
        gate.confirm(abandoned, in: context)
        gate.dismiss(abandoned)
        precondition(gate.pending?.id == stale)
        gate.sceneChanged(.background)
        gate.sceneChanged(.active)
        gate.confirm(stale, in: context)
        await gate.finish()
        precondition(Probe.attempts == 0 && gate.pending == nil)
        let confirmed = open()
        gate.open(plain, in: context)
        otherWindow.open(route, in: context)
        precondition(gate.pending?.id == confirmed && otherWindow.pending == nil)
        gate.presentationEnded(confirmed)
        gate.confirm(confirmed, in: context)
        gate.confirm(confirmed, in: context)
        otherWindow.open(route, in: context)
        precondition(otherWindow.pending == nil)
        await gate.finish()
        precondition(Probe.attempts == 1 && Probe.writes.count == 1 && Probe.watchers == 0)
        let sent = Probe.writes[0]
        precondition(sent.0 == car.id && sent.1 == scene.name && sent.2 == scene.iconName && sent.3 == scene.climateOptions)
        print("PASS offline review, dismissal, background, stale confirmation, repeated links and multiple windows")

        let edited = open()
        scene.climateOptions.duration += 1
        gate.confirm(edited, in: context)
        await gate.finish()
        precondition(Probe.attempts == 1 && Probe.writes.count == 1)
        func interrupt(_ action: @escaping () throws -> Void) async throws {
            try context.save()
            let attempt = Probe.attempts
            Probe.beforeWrite = action
            gate.confirm(open(), in: context)
            await gate.finish()
            Probe.beforeWrite = nil
            precondition(Probe.attempts == attempt + 1 && Probe.writes.count == 1)
        }
        try await interrupt { gate.sceneChanged(.background); gate.sceneChanged(.active) }
        try await interrupt { UIApplication.shared.isProtectedDataAvailable = false }
        UIApplication.shared.isProtectedDataAvailable = true
        try await interrupt { UIApplication.shared.applicationState = .background }
        UIApplication.shared.applicationState = .active
        try await interrupt { car.regId = "new registration" }
        try await interrupt { owner.loginKey = "different login" }
        try await interrupt { scene.name = "改名" }
        try await interrupt { scene.climateOptions.duration += 1 }
        try await interrupt { car.isHidden = true }
        car.isHidden = false
        try await interrupt { owner.simulated = true }
        owner.simulated = false
        try await interrupt { car.account = second; car.accountId = second.id }
        car.account = owner
        car.accountId = owner.id
        try context.save()
        let writer = ModelContext(db)
        let external = try writer.fetch(FetchDescriptor<ClimatePreset>()).first!
        try await interrupt {
            external.climateOptions.duration = 14
            try writer.save()
        }
        // Force a merge before the next independent scenario.
        _ = try context.fetch(FetchDescriptor<ClimatePreset>())
        precondition(scene.climateOptions.duration == 14)
        try await interrupt { context.delete(scene); try context.save() }
        blocked()
        print("PASS local and cross-context edits, registration, ownership, deletion, suspension and lock while authorizing")

        second.region = "usa"
        try context.save()
        gate.open(plain, in: context)
        gate.confirm(gate.pending!.id, in: context)
        await gate.finish()
        precondition(Probe.writes.count == 2 && Probe.watchers == 1 && Probe.writes.last?.0 == other.id)
        second.region = "china"
        try context.save()
        Probe.timeout = true
        let failures = Probe.failures
        gate.open(plain, in: context)
        gate.confirm(gate.pending!.id, in: context)
        await gate.finish()
        precondition(Probe.writes.count == 3 && Probe.watchers == 1 && Probe.waiting == 1 && Probe.failures == failures)
        Probe.beforeWrite = { context.delete(other); try context.save() }
        gate.open(plain, in: context)
        gate.confirm(gate.pending!.id, in: context)
        await gate.finish()
        precondition(plain.resolve(in: context) == nil && Probe.writes.count == 3)
        print("PASS non-China watcher, China timeout receipt and deleted car")
    }
}
#endif
SWIFT
swiftc -parse-as-library -swift-version 6 "$work/Check.swift" -o "$work/check"
/usr/bin/sandbox-exec -p '(version 1) (allow default) (deny network-outbound (remote ip "*:*"))' \
    /usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin HOME="$work" TMPDIR="$work/" "$work/check"
