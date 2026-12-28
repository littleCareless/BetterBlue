#!/bin/bash
# Exercise the scene, editor and provider logic against synthetic records only.
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
test -x /usr/bin/sandbox-exec

python3 - "$work/Scenes.swift" <<'PY'
from pathlib import Path
import sys

kit = Path("BetterBlueKit/Sources/BetterBlueKit/Models")
views = Path("BetterBlue/Views")
components = views / "Components"
home = (components / "HomeClimateScenes.swift").read_text()
presets = (components / "ClimatePresetsSection.swift").read_text()
sheet = (components / "ClimateSettingsSheet.swift").read_text()
plan = (views / "EngineReservationView.swift").read_text()
provider = Path("BetterBlue/Utility/SwiftDataFakeVehicleProvider.swift").read_text()
commands = (kit / "VehicleCommands.swift").read_text()

def part(text, start, end):
    i = text.index(start)
    return text[i:text.index(end, i)]

# Keep the SwiftUI bindings under test without constructing an app or a store.
assert "ForEach(ClimateSceneChoice.resolve(" in plan and "applyScene(item.launch.options)" in plan
assert "KiaClimateScene.allCases" not in plan and "home.scenes." not in plan
assert 'Button { hidden = "" }' in home and "恢复首页场景" in home
assert "SimulatedClimate.startSummary(request)" in sheet and "SimulatedClimate.notice" in sheet
assert "SimulatedClimate.rearHeatingNotice" in plan and "if rearAvailable {" in sheet
assert ".disabled(![5, 10].contains(item.launch.options.duration))" in plan
model = part(Path("BetterBlue/Models/ClimatePreset.swift").read_text(), "class ClimatePreset:", "// MARK:")
model = model.replace(r"@Relationship(inverse: \BBVehicle.climatePresets) ", "")
Path(sys.argv[1]).write_text("\n".join([
    "import Foundation",
    commands[commands.index("public struct ClimateOptions:"):],
    part((kit / "KiaEngineReservation.swift").read_text(), "public struct KiaEngineReservation:", "    public struct ScheduledTime:") + "}",
    model,
    part(home, "extension BBVehicle {", "struct HomeClimateScenes:"),
    part(presets, "struct SceneLaunch {", "struct SceneConfirmation:"),
    part(provider, "enum SimulatedClimate {", "// MARK: - SwiftData Vehicle Provider"),
    "enum VehicleStatus {",
    part((kit / "VehicleStatus.swift").read_text(), "    public struct ClimateStatus:", "    public var climateStatus:") + "}",
    "func simulate(_ command: Command, on bbVehicle: BBVehicle) throws {",
    "func setSimulatedTarget(_ level: ClimateOptions.KiaExtreme?, for car: BBVehicle) { car.extreme = level }",
    "switch command {",
    part(provider, "        case let .startClimate(options):", "        case .startCharge,"),
    "}}",
    "final class Editor {",
    part(home, "    private typealias Item", "    var body:").replace("private ", ""),
    part(home, "    private func move(", "    private func tile(").replace("private ", ""),
    part(plan, "    private var supportsHeating:", "    private var heatingLabel:").replace("private ", ""),
    part(plan, "    private func applyScene(", "    private var climateCard:").replace("private ", ""),
    part(sheet, "    private var rearAvailable:", "    private var tint:").replace("private ", ""),
    part(sheet, "    private var draft:", "        AccessibilityNotification.Announcement(").replace("private ", "") + "    }",
]))
PY
cat >> "$work/Scenes.swift" <<'SWIFT'

    let vehicle = BBVehicle()
    var presets: [ClimatePreset] { vehicle.safeClimatePresets }
    var order = "", hidden = "", icon = "wind", sceneName = "", feedback = ""
    let context = Context()
    var presetID: UUID?
    var options = ClimateOptions(preferredUnits: .celsius)
    var level = KiaEngineReservation.TemperatureLevel.celsius(24)
    var temperature = KiaEngineReservation.TemperatureLevel.low
    var climate = KiaEngineReservation.Climate.off
    var duration = 0, defrost = false, heating = false
    var profile: Profile?
    var choices: [Item] {
        ClimateSceneChoice.resolve(vehicle: vehicle, presets: presets, rearHeating: supportsHeating)
    }
}

enum KiaCabinFeature: String { case rearWindow }
enum Brand { case fake, kia }
struct Account { var brandEnum = Brand.fake }
struct Profile {
    var heating: Int
    var option: Self { self }
    func int(_ key: String) -> Int? { key == "heating1" ? heating : nil }
}
final class BBVehicle {
    let id = UUID()
    let vin = "TEST"
    var account: Account? = Account()
    var isChinaKia: Bool { account?.brandEnum == .kia }
    var cabinFeatureNames: [String]?
    var safeClimatePresets = [ClimatePreset]()
    var engineOn = false
    var extreme: ClimateOptions.KiaExtreme?
    var climateStatus: VehicleStatus.ClimateStatus?
}
struct Context {
    func insert(_ row: ClimatePreset) { row.vehicle?.safeClimatePresets.append(row) }
    func save() throws {}
    func delete(_ row: ClimatePreset) { row.vehicle?.safeClimatePresets.removeAll { $0 === row } }
}
enum Command { case startClimate(ClimateOptions), stopClimate }
enum APIError: Error { case featureNotSupported(String, apiName: String) }
enum BBLogger {
    enum Category { case fakeAPI }
    static func info(_ category: Category, _ text: String) {}
}

@main struct Check {
    static func main() throws {
        let screen = Editor(), cool = KiaClimateScene.cool.rawValue
        let car = screen.vehicle
        let layout = [KiaClimateScene.cool, .heat, .comfort, .frost].map(\.rawValue)
        precondition(screen.orderedItems.map(\.id) == layout && screen.choices.map(\.id) == layout)
        screen.sceneName = cool
        screen.options = screen.orderedItems[0].launch.options
        screen.options.duration = 5
        screen.saveScene()
        let saved = screen.presets[0], id = saved.id
        precondition(saved.isSelected && saved.climateOptions.kiaExtreme == nil)
        let home = screen.orderedItems[0]
        precondition(home.preset === saved && home.id == cool && home.oneTime.preset == nil)
        precondition(home.launch.options == screen.choices[0].launch.options && screen.choices.count == 4)
        screen.applyScene(screen.choices[0].launch.options)
        precondition(screen.climate == .on && screen.temperature == .celsius(24) && screen.duration == 5)
        print("PASS saved 24°C replaces Low in the same home and reservation slot")

        screen.sceneName = "通勤"
        screen.saveScene()
        let custom = screen.presets[1]
        precondition(!custom.isSelected && saved.isSelected && saved.id == id)
        screen.order = ([custom.id.uuidString] + layout).joined(separator: ",")
        screen.hidden = cool
        screen.move(screen.orderedItems[0], 1)
        precondition(screen.orderedItems[1].id == cool && screen.orderedItems[2].id == custom.id.uuidString)
        screen.hidden = screen.order
        precondition(screen.orderedItems.allSatisfy { screen.hiddenIDs.contains($0.id) })
        precondition(screen.choices.count == 5 && screen.choices[0].launch.options.kiaSceneLevel == .celsius(24))
        let order = screen.order
        screen.hidden = ""
        precondition(screen.hiddenIDs.isEmpty && screen.order == order)
        saved.name = "Default"
        custom.name = "默认场景"
        let duplicate = ClimatePreset(name: "Default", climateOptions: screen.options, vehicle: car)
        let foreign = ClimatePreset(name: cool, climateOptions: screen.options, vehicle: BBVehicle())
        car.safeClimatePresets += [duplicate, foreign]
        let names = screen.choices.map(\.title), ids = screen.choices.map(\.id)
        car.safeClimatePresets.reverse()
        precondition(names.count == 7 && Set(names).count == 7 && Set(ids).count == 7)
        precondition(screen.choices.map(\.id) == ids && screen.choices.map(\.title) == names)
        precondition(screen.choices[0].launch.options.kiaExtreme == .low && saved.isSelected && saved.id == id)
        saved.name = cool
        duplicate.name = cool
        duplicate.sortOrder = 2
        precondition(screen.choices[0].preset === saved && screen.choices[0].id == cool)
        precondition(screen.choices.last?.id == duplicate.id.uuidString && screen.choices.last?.title != cool)
        precondition(screen.choices.map(\.title).filter { $0 == cool }.count == 1)
        saved.name = "Default"
        print("PASS custom IDs, default, hidden slots, recovery, duplicates and per-car filtering")

        car.safeClimatePresets = [saved]
        saved.climateOptions = KiaClimateScene.frost.options(rearHeating: true)
        screen.presetID = id
        screen.sceneName = saved.name
        screen.options = saved.climateOptions
        screen.level = .high
        for features: [String]? in [nil, [], ["rearWindow"]] {
            car.cabinFeatureNames = features
            precondition(!screen.rearAvailable && !screen.supportsHeating && !screen.draft.rearDefrostEnabled)
            precondition(screen.orderedItems.allSatisfy { !$0.launch.options.rearDefrostEnabled })
            precondition(screen.choices.allSatisfy { !$0.launch.options.rearDefrostEnabled })
            screen.applyScene(screen.choices.last!.launch.options)
            precondition(screen.defrost && !screen.heating && screen.temperature == .high)
        }
        screen.saveScene()
        precondition(saved.climateOptions.rearDefrostEnabled && saved.isSelected)
        do {
            try simulate(.startClimate(saved.climateOptions), on: car)
            preconditionFailure("Unsupported direct command succeeded")
        } catch APIError.featureNotSupported(let message, _) {
            precondition(message.contains("后挡加热") && !car.engineOn && car.climateStatus == nil)
        }
        try simulate(.startClimate(screen.draft), on: car)
        precondition(car.engineOn && car.climateStatus?.defrostOn == true && car.extreme == .high)
        precondition(SimulatedClimate.startSummary(screen.draft) == "最高温度 · 前挡除霜")
        try simulate(.stopClimate, on: car)
        precondition(!car.engineOn && car.extreme == nil && car.climateStatus?.defrostOn == false)
        var onlyEngine = screen.draft
        onlyEngine.climate = false
        screen.applyScene(onlyEngine)
        precondition(screen.climate == .off && !screen.defrost && !screen.heating)
        precondition(SimulatedClimate.startSummary(onlyEngine) == "仅启动发动机")
        precondition(SimulatedClimate.startSummary(home.launch.options) == "24°C")
        precondition(SimulatedClimate.startSummary(KiaClimateScene.cool.options()) == "最低温度")
        print("PASS unsupported rear heat is never acknowledged or erased, supported effects still work")

        car.account = Account(brandEnum: .kia)
        screen.profile = Profile(heating: 1)
        precondition(screen.rearAvailable && screen.supportsHeating && screen.draft.rearDefrostEnabled)
        screen.applyScene(screen.choices[3].launch.options)
        precondition(screen.heating && screen.defrost && screen.choices.last!.launch.options == saved.climateOptions)
        screen.profile = Profile(heating: 0)
        screen.applyScene(screen.choices.last!.launch.options)
        precondition(!screen.heating && !screen.choices[3].launch.options.rearDefrostEnabled)
        car.cabinFeatureNames = nil
        precondition(screen.rearAvailable && !screen.orderedItems[3].launch.options.rearDefrostEnabled)
        car.cabinFeatureNames = []
        precondition(!screen.rearAvailable && !screen.draft.rearDefrostEnabled)
        print("PASS live profile, unknown profile and reservation heating gates remain independent")
    }
}
SWIFT

xcrun swiftc -parse-as-library -swift-version 6 BetterBlueKit/Sources/BetterBlueKit/Models/Measurements.swift \
    "$work/Scenes.swift" -o "$work/check"
/usr/bin/sandbox-exec -p '(version 1) (allow default) (deny network*)' \
    /usr/bin/env -i PATH=/usr/bin:/bin HOME="$work" TMPDIR="$work/" "$work/check"
