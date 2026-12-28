// The account and biometric dependencies are absent. Everything lives in a disposable SwiftData store.
@Model final class BBAccount {
    var id = UUID()
    var vehicles: [BBVehicle]? = []
    var isFake: Bool
    var isSimulatedAccount: Bool { isFake }
    var brandEnum: Brand { isFake ? .fake : .kia }
    var regionEnum: Region { .china }
    var supportsSurroundView: Bool { false }
    init(fake: Bool) { isFake = fake }
}
@MainActor final class FakeSurroundViewStore {
    static let shared = FakeSurroundViewStore()
    func requestCapture(vin: String, neverCompletes: Bool) {}
    func captures(vin: String) -> [SurroundViewCapture] { [] }
}
@main struct Check {
    @MainActor static func main() async throws {
        try checkNewSimulations()
        let db = try ModelContainer(for: BBVehicle.self, BBAccount.self, ClimatePreset.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let context = db.mainContext
        let fake = BBAccount(fake: true), chinaFixture = BBAccount(fake: false)
        context.insert(fake)
        context.insert(chinaFixture)
        let new = SimulatedK5.make(accountId: fake.id)
        context.insert(new)
        new.account = fake
        precondition(new.isSimulatedK5 && !new.isChinaKia && new.fuelType == .gas && new.gasRange?.range.units == .kilometers && new.climateStatus?.temperature.units == .celsius)
        func old(_ account: BBAccount, model: String = "Hyundai Sonata") -> BBVehicle {
            let car = BBVehicle(from: Vehicle(vin: UUID().uuidString, regId: "test", model: model, accountId: account.id, fuelType: .gas, generation: 2, odometer: .init(length: 21500, units: .miles)))
            context.insert(car)
            car.account = account
            car.customName = "TEST"
            context.insert(ClimatePreset(name: "通勤", climateOptions: KiaClimateScene.comfort.options(),
                                         isSelected: true, vehicle: car))
            return car
        }
        let demo = old(fake), other = old(fake,model:"Custom"), china = old(chinaFixture)
        let vin = demo.vin, id = demo.id, preset = demo.safeClimatePresets.first!.id
        try context.save()
        SimulatedK5.upgradeLegacyCars(in: context)
        precondition(china.model == "Hyundai Sonata" && china.projectNm == nil && other.model == "Custom" && other.projectNm == nil)
        precondition(demo.vin == vin && demo.id == id && demo.safeClimatePresets.first?.id == preset && demo.customName == "TEST" && demo.isSimulatedK5)
        precondition(demo.model == "起亚 K5 凯酷" && demo.generation == 3 && demo.odometer.units == .kilometers && demo.odometer.length.rounded() == 34601)
        let stamp = demo.lastUpdated
        SimulatedK5.upgradeLegacyCars(in: context)
        precondition(stamp == demo.lastUpdated)
        print("PASS new K5, preserved existing identity and scenes, skipped non-demo and custom models, repeat launch")
        try checkSimulationDraft(account: fake, liveFixture: china, context: context)
        try checkSceneEdits(demo, other: other, context: context)
        let provider = SwiftDataFakeVehicleProvider(modelContext: context)
        let otherOwner = BBAccount(fake: true)
        context.insert(otherOwner)
        let inconsistent = old(otherOwner, model: "Other owner")
        inconsistent.accountId = fake.id
        var blockedConfiguration = BBDebugConfiguration()
        blockedConfiguration.shouldFailLogin = true
        china.debugConfiguration = blockedConfiguration
        inconsistent.debugConfiguration = blockedConfiguration
        let unbound = SimulatedK5.make(accountId: fake.id)
        context.insert(unbound)
        try context.save()
        let simulations = try await provider.getFakeVehicles(for: "", accountId: fake.id)
        let foreign = try await provider.getFakeVehicles(for: "", accountId: chinaFixture.id)
        let shouldFail = try await provider.shouldFailLogin(accountId: fake.id)
        precondition(Set(simulations.map(\.vin)) == Set([new.vin, demo.vin, other.vin]))
        precondition(foreign.isEmpty && !shouldFail)
        for invalid in [china, inconsistent, unbound] {
            let before = (invalid.lockStatus, invalid.lastUpdated, invalid.syncDate)
            do {
                _ = try await provider.getVehicleStatus(for: invalid.vin, accountId: invalid.accountId)
                fatalError("A non-owned car was readable from the fake provider")
            } catch is APIError {}
            do {
                try await provider.executeCommand(.unlock, for: invalid.vin, accountId: invalid.accountId)
                fatalError("A non-owned car was writable from the fake provider")
            } catch is APIError {}
            precondition(before == (invalid.lockStatus, invalid.lastUpdated, invalid.syncDate))
        }
        print("PASS fake provider refuses non-demo accounts, mismatched ownership and unbound cars")
        for cmd in [VehicleCommand.openWindows, .closeWindows, .startClimate(ClimateOptions(preferredUnits: .celsius)), .stopClimate] {
            try await provider.executeCommand(cmd, for: vin, accountId: fake.id)
            let value = try await provider.getVehicleStatus(for: vin, accountId: fake.id)
            switch cmd {
            case .openWindows: precondition(value.windowOpen?.anyOpen == true)
            case .closeWindows: precondition(value.windowOpen?.anyOpen == false)
            case .startClimate: precondition(value.engineOn == true)
            case .stopClimate: precondition(value.engineOn == false)
            default: fatalError()
            }
        }
        print("PASS isolated fake engine and window state")
        let legacyConfig = try JSONDecoder().decode(BBDebugConfiguration.self, from: Data("{}".utf8))
        precondition(legacyConfig.simulatedExtreme == nil)
        for scene in [KiaClimateScene.cool, .heat, .comfort, .frost] {
            let options = scene.options()
            try await provider.executeCommand(.startClimate(options), for: vin, accountId: fake.id)
            let frame = try await provider.getVehicleStatus(for: vin, accountId: fake.id)
            _ = demo.applyFetchedStatus(frame)
            switch scene {
            case .cool: precondition(demo.reportedSetPoint == "最低温")
            case .heat, .frost: precondition(demo.reportedSetPoint == "最高温")
            case .comfort: precondition(demo.reportedSetPoint == options.temperature.units.format(options.temperature.value, to: .celsius))
            }
        }
        try await provider.executeCommand(.stopClimate, for: vin, accountId: fake.id)
        precondition(demo.reportedSetPoint == nil && demo.debugConfiguration?.simulatedExtreme == nil)
        print("PASS simulated LO and HI, numeric comfort target, stop and legacy settings")

        let allClosed = ["frontLeft": 0, "frontRight": 0, "backLeft": 0, "backRight": 0]
        func apply(_ payload: [String: Any]) throws -> Bool {
            let snapshot = try KiaChinaAPIClient.parseVehicleStatus(payload, vin: china.vin)
            return china.applyFetchedStatus(snapshot)
        }
        let first = try apply(["latestUpdateTime":"20261226100000", "doorLock":true, "engine":true,
                               "trunkOpen":false, "doorOpen":allClosed, "windowOpen":allClosed,
                               "battery":["batSoc":127], "airCtrlOn":true, "airTemp":["unit":0, "value":"0CH"]])
        precondition(first && china.lockStatus == .locked && china.windowOpen?.anyOpen == false)
        precondition(china.cabinStatus?.kiaRawSOC == 127 && china.battery12V == nil)
        precondition(china.climateStatus?.temperature.value == 22)
        checkBatteryCard(china, demo: demo)
        let second = try apply(["latestUpdateTime":"20261226100100", "windowOpen2":["frontRight":2],
                                "doorOpen":["backLeft":0], "airCtrlOn":true, "airTemp":["value":"0CH"]])
        precondition(second && china.windowOpen == nil && china.doorOpen == nil)
        precondition(china.reportedDoors?.backLeft == false && china.reportedDoors?.anyOpen == nil)
        precondition(china.reportedWindows?.frontRight == true && china.reportedWindows?.frontLeft == nil)
        precondition(china.anyReportedWindowOpen == true && china.lockStatus == .unknown)
        precondition(china.engineOn == nil && china.cabinStatus?.kiaRawSOC == nil && china.trunkOpen == nil)
        precondition(china.climateStatus == nil && china.cabinStatus?.airControlOn == true)
        precondition(AuxiliaryBatterySnapshot(china, now: .now).shortValue == "未上报 SOC")
        precondition(china.reportedSetPoint == nil)
        let ignored = try apply(["latestUpdateTime":"20261226095700", "windowOpen2":allClosed])
        precondition(!ignored && china.reportedWindows?.frontRight == true)
        let third = try apply(["latestUpdateTime":"20261226100200", "windowOpen2":["backRight":1]])
        precondition(third && china.reportedWindows?.backRight == true && china.reportedWindows?.frontRight == nil)
        let fourth = try apply(["latestUpdateTime":"20261226100300", "battery":["batSoc":0, "batState":2]])
        precondition(fourth && china.anyReportedWindowOpen == nil && china.reportedDoors?.hasReading == false)
        precondition(AuxiliaryBatterySnapshot(china, now: .now).shortValue == "SOC 原值 0")
        precondition(china.cabinStatus?.kiaRawSOC == 0 && china.battery12V == nil && china.lockStatus == .unknown)
        precondition(new.isSimulatedK5 && new.battery12V == 82 && new.cabinStatus?.kiaRawSOC == nil)
        let fifth = try apply(["latestUpdateTime":"20261226100400", "windowOpen":allClosed, "doorOpen":allClosed])
        precondition(fifth && china.anyReportedWindowOpen == false && china.reportedDoors?.isComplete == true)
        precondition(china.cabinStatus?.kiaRawSOC == nil)
        try context.save()
        print("PASS SwiftData partial frames, stale positions, timestamps, unscaled SOC and absent temperature unit")
        try await verifyQuickControls(china: china, demo: demo)
    }

    @MainActor
    private static func checkBatteryCard(_ china: BBVehicle, demo: BBVehicle) {
        let now = Date()
        let first = AuxiliaryBatterySnapshot(china, now: now)
        precondition(!first.simulated && !first.protected && first.shortValue == "SOC 原值 127")
        let demoFrame = AuxiliaryBatterySnapshot(demo, now: now)
        precondition(demoFrame.simulated && demoFrame.shortValue == "82%" && demoFrame.rawSOC == nil)
        // Only disposable UUIDs from this process. No real account, network or credential storage.
        let keys = [china.accountId, demo.accountId].map { "kia.protectedUntil." + $0.uuidString }
        let defaults = UserDefaults.standard
        precondition(keys.allSatisfy { defaults.object(forKey: $0) == nil })
        defer { keys.forEach { defaults.removeObject(forKey: $0) } }
        keys.forEach { defaults.set(now.addingTimeInterval(10), forKey: $0) }
        precondition(AuxiliaryBatterySnapshot(china, now: now).protected)
        precondition(!AuxiliaryBatterySnapshot(demo, now: now).protected)
        precondition(!AuxiliaryBatterySnapshot(china, now: now.addingTimeInterval(11)).protected)
        print("PASS battery card keeps raw SOC, simulated percentage and time-limited account warning separate")
    }

    @MainActor
    private static func checkNewSimulations() throws {
        let db = try ModelContainer(for: BBVehicle.self, BBAccount.self, ClimatePreset.self,
                                    configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let main = db.mainContext
        let other = BBAccount(fake: false)
        let existing = SimulatedK5.make(accountId: other.id)
        existing.sortOrder = 7
        main.insert(other)
        main.insert(existing)
        existing.account = other
        try main.save()
        existing.customName = "pending edit"
        let draft = SimulatedK5.make(accountId: UUID())
        draft.location = nil
        draft.customName = "测试车"
        draft.lockStatus = .unlocked
        draft.gasRange = SimulatedK5.fuelRange(percentage: 0)
        var faults = BBDebugConfiguration()
        faults.shouldFailLogin = true
        faults.shouldFailVehicleFetch = true
        draft.debugConfiguration = faults
        let extra = SimulatedK5.make(accountId: UUID(), index: 1)
        let drafts = [draft, extra]
        enum WriteFailure: Error { case interrupted }
        do {
            _ = try SimulatedK5.createAccount(BBAccount(fake: true), drafts: drafts, in: db) { writer in
                precondition(writer !== main && !writer.autosaveEnabled)
                throw WriteFailure.interrupted
            }
            fatalError("write failure ignored")
        } catch WriteFailure.interrupted {}
        let untouched = try ModelContext(db).fetch(FetchDescriptor<BBAccount>())
        precondition(untouched.count == 1 && untouched[0].id == other.id)
        precondition(drafts.allSatisfy { $0.modelContext == nil && $0.account == nil })
        for (account, cars) in [(BBAccount(fake: false), drafts), (BBAccount(fake: true), [existing]),
                                (BBAccount(fake: true), [draft, draft])] {
            do {
                _ = try SimulatedK5.createAccount(account, drafts: cars, in: db)
                fatalError("accepted an invalid owner or draft")
            } catch is CancellationError {}
        }
        let target = try SimulatedK5.createAccount(BBAccount(fake: true), drafts: drafts, in: db)
        let owners = try main.fetch(FetchDescriptor<BBAccount>())
        let cars = try main.fetch(FetchDescriptor<BBVehicle>(sortBy: [SortDescriptor(\.sortOrder)]))
        precondition(owners.count == 2 && cars.count == 3 && cars[0] === existing)
        precondition(main.hasChanges && existing.customName == "pending edit")
        precondition(target.resolve(accounts: [other], vehicles: cars) == nil)
        precondition(target.resolve(accounts: owners, vehicles: [existing]) == nil)
        let car = target.resolve(accounts: owners, vehicles: cars)
        precondition(car === cars[1] && car?.customName == "测试车" && car?.location == nil)
        precondition(car?.vin == draft.vin && car?.gasRange?.percentage == 0 && car?.lockStatus == .unlocked)
        precondition(car?.debugConfiguration?.shouldFailLogin == true && car?.debugConfiguration?.shouldFailVehicleFetch == true)
        precondition(target.resolve(accounts: owners, vehicles: cars + [cars[1]]) == nil)
        precondition(target.resolve(accounts: owners + owners, vehicles: cars) == nil)
        let wrong = SimulatedK5.Selection(accountID: other.id, vehicleID: cars[1].id)
        precondition(wrong.resolve(accounts: owners, vehicles: cars) == nil)
        cars[1].isHidden = true
        precondition(target.resolve(accounts: owners, vehicles: cars) == nil)
        let automatic = try SimulatedK5.createAccount(BBAccount(fake: true), drafts: [], in: db)
        let reader = ModelContext(db)
        let all = try reader.fetch(FetchDescriptor<BBVehicle>())
        let defaultCar = automatic.resolve(accounts: try reader.fetch(FetchDescriptor<BBAccount>()), vehicles: all)
        precondition(all.count == 4 && defaultCar?.isSimulatedK5 == true && defaultCar?.fuelType == .gas)
        precondition(all.first { $0.id == existing.id }?.customName == nil)
        print("PASS atomic demo creation, retry, default K5, mixed ownership and delayed account/vehicle queries")
    }

    @MainActor
    private static func checkSimulationDraft(account: BBAccount, liveFixture: BBVehicle, context: ModelContext) throws {
        let car = SimulatedK5.make(accountId: account.id)
        precondition(car.canEditSimulation(isDraft: true) && !car.canEditSimulation(isDraft: false))
        precondition(!liveFixture.canEditSimulation(isDraft: true) && !liveFixture.canEditSimulation(isDraft: false))
        context.insert(car)
        car.account = account
        try context.save()
        defer { context.delete(car) }
        precondition(!car.canEditSimulation(isDraft: true) && car.canEditSimulation(isDraft: false))
        let original = SimulationDraft(car)
        var draft = original
        draft.nickname = "  通勤车  "
        draft.doors.frontLeft = true
        draft.climate.defrostOn = true
        draft.extreme = .low
        draft.fuel = 0
        draft.latitude = "−22.5"
        draft.failures.insert(\.shouldFailUnlock)
        precondition(draft.validationError(since: original) == nil)
        precondition(car.customName == nil && car.doorOpen?.frontLeft == false && car.gasRange?.percentage == 78)
        // A simulated update arrives while the editor is open.
        car.doorOpen?.backRight = true
        car.climateStatus?.steeringWheelHeatingOn = true
        car.location?.longitude = 120
        car.engineOn = true
        var config = BBDebugConfiguration()
        config.shouldFailLock = true
        car.debugConfiguration = config
        let beforeFailure = SimulationDraft(car)
        let previousDate = car.lastUpdated
        enum FailedWrite: Error { case simulated }
        do {
            try draft.apply(to: car, since: original) { _ in
                precondition(car.customName == "通勤车" && car.doorOpen?.frontLeft == true)
                car.hoodOpen = true // independent change must not be rolled back
                throw FailedWrite.simulated
            }
            preconditionFailure("A failed save must be reported")
        } catch FailedWrite.simulated {
            var expected = beforeFailure
            expected.hood = true
            precondition(SimulationDraft(car) == expected && car.lastUpdated == previousDate)
        }
        try draft.apply(to: car, since: original)
        precondition(car.customName == "通勤车" && car.engineOn == true)
        precondition(car.doorOpen?.backRight == true && car.doorOpen?.frontLeft == true)
        precondition(car.climateStatus?.defrostOn == true && car.climateStatus?.steeringWheelHeatingOn == true)
        precondition(car.location?.longitude == 120 && car.location?.latitude == -22.5)
        precondition(car.gasRange?.percentage == 0 && car.gasRange?.range.length == 0)
        precondition(car.debugConfiguration?.shouldFailLock == true && car.debugConfiguration?.shouldFailUnlock == true)
        precondition(car.debugConfiguration?.simulatedExtreme == .low)
        let saved = car.lastUpdated
        try original.apply(to: car, since: original)
        precondition(car.lastUpdated == saved && car.customName == "通勤车")
        for value in ["nan", "-1", "∞", "1e400", "10000000000000000000", "1e100", "9223372036854775808"] {
            var invalid = original
            invalid.kilometers = value
            precondition(invalid.validationError(since: original) != nil)
        }
        draft.longitude = "180.01"
        precondition(draft.invalidLocation(since: original))
        let beforeClear = SimulationDraft(car)
        var clear = beforeClear
        clear.longitude = ""
        precondition(clear.invalidLocation(since: beforeClear))
        clear.latitude = ""
        precondition(!clear.invalidLocation(since: beforeClear))
        car.locationFetchedAt = Date()
        try clear.apply(to: car, since: beforeClear)
        precondition(car.location == nil && car.locationFetchedAt == nil)
        print("PASS draft isolation, selective rollback and retry, field merge, zero fuel and invalid inputs")
    }

    @MainActor
    private static func checkSceneEdits(_ demo: BBVehicle, other: BBVehicle, context: ModelContext) throws {
        let first = demo.safeClimatePresets.first!
        let second = ClimatePreset(name: "冬天", climateOptions: KiaClimateScene.frost.options(), vehicle: demo)
        context.insert(second)
        try context.save()
        precondition(demo.safeClimatePresets.count == 2)
        try ClimatePresetEdit.select(second, among: demo.safeClimatePresets, in: context)
        precondition(!first.isSelected && second.isSelected && second.climateOptions.kiaExtreme == .high)
        let foreign = other.safeClimatePresets.first!
        try ClimatePresetEdit.select(foreign, among: demo.safeClimatePresets, in: context)
        try ClimatePresetEdit.remove(foreign, from: demo.safeClimatePresets, in: context)
        precondition(second.isSelected && other.safeClimatePresets.count == 1 && foreign.isSelected)
        try ClimatePresetEdit.remove(second, from: demo.safeClimatePresets, in: context)
        precondition(demo.safeClimatePresets.count == 1 && first.isSelected)
        try ClimatePresetEdit.remove(first, from: demo.safeClimatePresets, in: context)
        precondition(demo.safeClimatePresets.first === first && first.isSelected)
        print("PASS saved scene isolation, default handoff and last scene protection")
    }

    @MainActor
    private static func verifyQuickControls(china: BBVehicle, demo: BBVehicle) async throws {
        typealias Slots = QuickCommandSlots
        let defaults = Slots.defaultIDs
        let legacy = Slots.normalized(["unlock", "lock", "winClose", "winOpen", "stopEngine", "removed"])
        precondition(legacy.prefix(3) == ["doors", "windows", "engine"] && Set(legacy) == Set(defaults))
        precondition(Slots.visible(defaults, profile: nil) == defaults)
        func profile(_ windows: Int, _ trunk: Int, _ safety: Int) throws -> VehicleProfile {
            let remote = ["remoteWindow": windows, "remoteTrunk": trunk]
            let tmu: [String: Any] = ["remoteServiceOption": remote, "windowSafetyOption2": safety]
            return try VehicleProfile(response: ["basic": ["projectNm": "DL3C"], "vehicleOption": ["tmuInfo": tmu]])
        }
        let restricted = try profile(1, 0, 2)
        let visible = Slots.visible(defaults, profile: restricted)
        precondition(visible == ["engine", "doors", "hornLight", "flash"])
        precondition(Slots.widgetControls(visible).map(\.id) == visible)
        let full = try profile(1, 1, 3)
        precondition(Slots.visible(defaults, profile: full) == defaults)
        let onlyTrunk = try profile(0, 1, 3)
        precondition(Slots.visible(defaults, profile: onlyTrunk) == defaults.filter { $0 != "windows" })
        let onlyWindows = try profile(1, 0, 3)
        let configurations = [restricted, full, onlyTrunk, onlyWindows]
        var checked = 0
        func verifyOrder(_ saved: [String], remaining: [String]) {
            if !remaining.isEmpty {
                for id in remaining {
                    verifyOrder(saved + [id], remaining: remaining.filter { $0 != id })
                }
                return
            }
            precondition(Slots.normalized(saved) == saved)
            for configuration in configurations {
                let original = Slots.visible(saved, profile: configuration)
                let edit = Array(original.dropFirst()) + Array(original.prefix(1))
                let result = Slots.merging(edit, into: saved)!
                precondition(Set(result) == Set(defaults) && result.count == defaults.count)
                precondition(saved.indices.allSatisfy { original.contains(saved[$0]) || result[$0] == saved[$0] })
                let displayed = Slots.visible(result, profile: configuration)
                precondition(displayed == edit)
                precondition(Slots.widgetControls(displayed).map(\.id) == Array(displayed.prefix(4)))
                checked += 1
            }
        }
        verifyOrder([], remaining: defaults)
        precondition(checked == 2_880)
        print("PASS 720 control orders for four combinations of window and trunk capabilities")
        let reversed = Array(visible.reversed())
        let merged = Slots.merging(reversed, into: defaults)!
        precondition(merged[2] == "windows" && merged.last == "trunk")
        precondition(Slots.visible(merged, profile: restricted) == reversed)
        precondition(Slots.merging(["doors", "doors"], into: defaults) == nil)
        precondition(Slots.merging(["unsupported"], into: defaults) == nil)
        let key = KiaVehicleProfileCache.Scope(account: china.accountId, vin: china.vin, registration: china.regId)
        _ = try await KiaVehicleProfileCache.shared.profile(for: key, stored: nil, fetch: { restricted }) { _, data in
            china.chinaProfileSnapshot = data
            demo.chinaProfileSnapshot = data
        }
        precondition(Slots.Source(china).visibleSlots() == visible)
        precondition(Slots.Source(demo).visibleSlots() == defaults)
        let other = SimulatedK5.make(accountId: demo.accountId)
        other.vin = demo.vin
        precondition(Slots.Source(demo) != Slots.Source(other))
        china.regId = "new-registration"
        precondition(Slots.Source(china).visibleSlots() == defaults)
        let unknown = VehicleQuickCommand.controls(locked: nil, engine: nil, windows: nil, trunk: nil)
        precondition(unknown.first(where: { $0.id == "windows" })?.tone == .unknown)
        let open = VehicleQuickCommand.controls(locked: false, engine: true, windows: true, trunk: false)
        precondition(open.first(where: { $0.id == "windows" })?.choices.first?.id == "winClose")
        precondition(open.first(where: { $0.id == "doors" })?.choices.first?.id == "lock")
        print("PASS profile scope, hidden slots, legacy order, action choices and widget parity")
    }
}
