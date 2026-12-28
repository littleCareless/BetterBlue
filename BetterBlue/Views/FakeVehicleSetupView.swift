//
//  FakeVehicleSetupView.swift
//  BetterBlue
//

import BetterBlueKit
import SwiftData
import SwiftUI

struct FakeVehicleDetailView: View {
    let vehicle: BBVehicle
    var isDraft = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if vehicle.canEditSimulation(isDraft: isDraft) {
            SimulatedVehicleEditor(vehicle: vehicle, isDraft: isDraft)
                .id(vehicle.id)
        } else {
            ContentUnavailableView("模拟车辆不可用", systemImage: "car.side",
                                   description: Text("请返回后重新选择模拟车辆。"))
                .navigationBarBackButtonHidden()
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("关闭") { dismiss() }
                    }
                }
        }
    }
}

private extension BBVehicle {
    func canEditSimulation(isDraft: Bool) -> Bool {
        guard !isDeleted else { return false }
        if isDraft { return modelContext == nil && projectNm == "DL3C" && account == nil }
        return modelContext != nil && account?.id == accountId && account?.brandEnum == .fake
    }
}

private struct SimulatedVehicleEditor: View {
    let vehicle: BBVehicle
    let isDraft: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var original: SimulationDraft
    @State private var draft: SimulationDraft
    @State private var historyAction: HistoryAction = .unchanged
    @State private var confirmDiscard = false
    @State private var confirmClear = false
    @State private var showSaveError = false

    private enum HistoryAction { case unchanged, seed, clear }

    init(vehicle: BBVehicle, isDraft: Bool) {
        self.vehicle = vehicle
        self.isDraft = isDraft
        let snapshot = SimulationDraft(vehicle)
        _original = State(initialValue: snapshot)
        _draft = State(initialValue: snapshot)
    }

    private var hasChanges: Bool { draft != original || historyAction != .unchanged }
    private var canSave: Bool {
        hasChanges && draft.validationError(since: original) == nil
    }

    var body: some View {
        DSForm {
            identitySection
            drivingSection
            climateSection
            openingsSection
            locationSection
            testingSection
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("编辑模拟车辆")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden()
        .interactiveDismissDisabled(hasChanges)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("取消") {
                    if hasChanges { confirmDiscard = true } else { dismiss() }
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("保存") {
                    if historyAction == .clear { confirmClear = true } else { save() }
                }
                .disabled(!canSave)
            }
        }
        .confirmationDialog("放弃未保存的修改？", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("放弃修改", role: .destructive) { dismiss() }
            Button("继续编辑", role: .cancel) {}
        }
        .confirmationDialog("保存并清空这辆车的模拟环视记录？", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("保存并清空", role: .destructive) { save() }
            Button("继续编辑", role: .cancel) {}
        } message: {
            Text("本次拍摄和历史记录都会被移除，清空后无法恢复。")
        }
        .alert("未能保存模拟车辆", isPresented: $showSaveError) {
            Button("好", role: .cancel) {}
        } message: {
            Text("修改仍保留在编辑页，请稍后重试。")
        }
    }

    private var identitySection: some View {
        Section {
            DSInfoRow("模拟车架号", value: vehicle.vin, symbol: "number")
            input("车型名称", text: $draft.model, prompt: SimulatedK5.name)
            input("车辆昵称", text: $draft.nickname, prompt: "选填")
        } header: {
            Text("起亚 K5 凯酷 · 燃油版")
        } footer: {
            if let error = draft.validationError(since: original) {
                Text(error).foregroundStyle(DSColor.danger)
            } else {
                Text(isDraft ? "保存后返回车辆列表，创建模拟账号时一起添加。" : "保存后更新模拟状态，不会向真实车辆发送指令。")
            }
        }
    }

    private var drivingSection: some View {
        Section("油量与里程") {
            slider("剩余油量", value: Binding(
                get: { draft.fuel ?? 0 },
                set: { draft.fuel = $0 }
            ), display: draft.fuel.map { "\($0.formatted())%" } ?? "未设置", icon: "fuelpump")
            if let range = draft.displayRange(since: original) {
                DSInfoRow("预计续航", value: SimulatedK5.distanceText(range), symbol: "gauge.medium")
            }
            input("累计里程（公里）", text: $draft.kilometers, prompt: "请输入里程", keyboard: .decimalPad)
        }
    }

    private var climateSection: some View {
        Section {
            Picker("发动机", selection: $draft.engine) {
                Text("未知").tag(nil as Bool?)
                Text("已熄火").tag(false as Bool?)
                Text("运行中").tag(true as Bool?)
            }
            .frame(minHeight: TapTarget.minimumSize)
            flags(SimulationFields.climateFlags, in: $draft.climate)
            Picker("空调温度模式", selection: $draft.extreme) {
                Text("最低温").tag(ClimateOptions.KiaExtreme.low as ClimateOptions.KiaExtreme?)
                Text("指定温度").tag(nil as ClimateOptions.KiaExtreme?)
                Text("最高温").tag(ClimateOptions.KiaExtreme.high as ClimateOptions.KiaExtreme?)
            }
            .frame(minHeight: TapTarget.minimumSize)
            if draft.extreme == nil {
                let temperature = draft.climate.temperature
                slider("空调设定温度", value: Binding(
                    get: {
                        let target = draft.climate.temperature
                        return target.units.convert(target.value, to: .celsius)
                    },
                    set: { draft.climate.temperature = Temperature(value: $0, units: .celsius) }
                ), display: temperature.units.format(temperature.value, to: .celsius), icon: "thermometer.medium",
                       range: Temperature.Units.celsius.hvacRange, step: 0.5)
            }
            slider("12 V 蓄电池电量", value: Binding(
                get: { Double(draft.battery ?? 0) },
                set: { draft.battery = Int($0) }
            ), display: draft.battery.map { "\($0)%" } ?? "未设置", icon: "battery.100")
        } header: {
            Text("发动机、空调与蓄电池")
        } footer: {
            Text("发动机和空调可以分别模拟。设定温度仅表示空调目标温度。")
        }
    }

    private var openingsSection: some View {
        Section("车身与安全") {
            Picker("车锁", selection: $draft.lock) {
                Text("未知").tag(VehicleStatus.LockStatus.unknown)
                Text("已上锁").tag(VehicleStatus.LockStatus.locked)
                Text("已解锁").tag(VehicleStatus.LockStatus.unlocked)
            }
            .frame(minHeight: TapTarget.minimumSize)
            DisclosureGroup {
                flags(SimulationFields.doorFlags, in: $draft.doors)
                Toggle("后备厢开启", isOn: $draft.trunk).frame(minHeight: TapTarget.minimumSize)
                Toggle("引擎盖开启", isOn: $draft.hood).frame(minHeight: TapTarget.minimumSize)
            } label: {
                DSInfoRow("车门与舱盖", value: doorSummary)
            }
            DisclosureGroup {
                flags(SimulationFields.windowFlags, in: $draft.windows)
                Toggle("天窗开启", isOn: $draft.sunroof).frame(minHeight: TapTarget.minimumSize)
            } label: {
                DSInfoRow("车窗与天窗", value: windowSummary)
            }
            DisclosureGroup {
                flags(SimulationFields.tireFlags, in: $draft.tires)
            } label: {
                DSInfoRow("胎压警告", value: tireSummary,
                          warning: draft.tires.hasWarning)
            }
        }
    }

    private var doorSummary: String {
        if draft.doors.anyOpen || draft.trunk || draft.hood { return "未全部关闭" }
        if (vehicle.doorOpen == nil && draft.doors == original.doors) || vehicle.trunkOpen == nil || vehicle.hoodOpen == nil {
            return "状态不全"
        }
        return "全部关闭"
    }

    private var windowSummary: String {
        if draft.windows.anyOpen || draft.sunroof { return "未全部关闭" }
        if (vehicle.windowOpen == nil && draft.windows == original.windows) || vehicle.sunroofOpen == nil {
            return "状态不全"
        }
        return "全部关闭"
    }

    private var tireSummary: String {
        if draft.tires.hasWarning { return "有警告" }
        return vehicle.tirePressureWarning == nil && draft.tires == original.tires ? "未设置" : "无警告"
    }

    private var locationSection: some View {
        Section {
            input("纬度", text: $draft.latitude, prompt: "−90 至 90", keyboard: .numbersAndPunctuation)
            input("经度", text: $draft.longitude, prompt: "−180 至 180", keyboard: .numbersAndPunctuation)
            if !draft.latitude.isEmpty || !draft.longitude.isEmpty {
                Button("清除模拟位置") {
                    draft.latitude = ""
                    draft.longitude = ""
                }
                .frame(minHeight: TapTarget.minimumSize)
            }
        } header: {
            Text("模拟位置")
        } footer: {
            if draft.invalidLocation(since: original) {
                Text("请填写完整坐标，纬度范围为 −90 至 90，经度范围为 −180 至 180。")
                    .foregroundStyle(DSColor.danger)
            } else {
                Text("南纬和西经用负数表示。两项都留空可模拟没有定位的情况。")
            }
        }
    }

    @ViewBuilder
    private var testingSection: some View {
        Section {
            failureGroup("账号与登录", fields: SimulationFields.accountFailures, icon: "person.crop.circle")
            failureGroup("车辆与环视", fields: SimulationFields.vehicleFailures, icon: "car.side")
            failureGroup("控车指令", fields: SimulationFields.commandFailures, icon: "switch.2")
            if !draft.failures.isEmpty {
                Button("关闭这辆车的全部故障模拟") { draft.failures.removeAll() }
                    .frame(minHeight: TapTarget.minimumSize)
            }
        } header: {
            Text("故障模拟")
        } footer: {
            Text("打开并保存后，对应操作会模拟失败。账号与登录故障影响同一模拟账号下的所有车辆。")
        }

        if !isDraft {
            Section {
                Picker("环视记录", selection: $historyAction) {
                    Text("保持不变").tag(HistoryAction.unchanged)
                    Text("添加 3 组示例").tag(HistoryAction.seed)
                    Text("清空记录").tag(HistoryAction.clear)
                }
                .frame(minHeight: TapTarget.minimumSize)
            } header: {
                Text("模拟环视影像")
            } footer: {
                Text("保存后生效。示例影像仅在本次运行期间保留。")
            }
        }
    }

    private func failureGroup(_ title: String, fields: [SimulationFlag<BBDebugConfiguration>], icon: String) -> some View {
        let count = fields.filter { draft.failures.contains($0.id) }.count
        return DisclosureGroup {
            ForEach(fields) { field in
                Toggle(field.title, isOn: Binding(
                    get: { draft.failures.contains(field.id) },
                    set: { enabled in
                        if enabled { draft.failures.insert(field.id) } else { draft.failures.remove(field.id) }
                    }
                ))
                .frame(minHeight: TapTarget.minimumSize)
            }
        } label: {
            DSInfoRow(title, value: count == 0 ? "未开启" : "已开启 \(count) 项", symbol: icon, warning: count > 0)
        }
    }

    private func flags<Status>(_ fields: [SimulationFlag<Status>], in value: Binding<Status>) -> some View {
        ForEach(fields) { field in
            Toggle(field.title, isOn: value[dynamicMember: field.id])
                .frame(minHeight: TapTarget.minimumSize)
        }
    }

    private func input(_ title: String, text: Binding<String>, prompt: String, keyboard: UIKeyboardType = .default) -> some View {
        let stacked = typeSize.isAccessibilitySize
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: DSSpacing.xxs))
            : AnyLayout(HStackLayout(spacing: DSSpacing.xs))
        return layout {
            Text(title)
                .foregroundStyle(DSColor.textPrimary)
                .accessibilityHidden(true)
                .layoutPriority(1)
            TextField(title, text: text, prompt: Text(prompt))
                .accessibilityLabel(title)
                .multilineTextAlignment(stacked ? .leading : .trailing)
                .keyboardType(keyboard)
                .autocorrectionDisabled()
                .frame(maxWidth: .infinity, minHeight: TapTarget.minimumSize)
        }
    }

    private func slider(_ title: String, value: Binding<Double>, display: String, icon: String,
                        range: ClosedRange<Double> = 0 ... 100, step: Double = 1) -> some View {
        VStack(spacing: 0) {
            DSInfoRow(title, value: display, symbol: icon)
                .monospacedDigit()
                .accessibilityHidden(true)
            Slider(value: value, in: range, step: step)
                .frame(minHeight: TapTarget.minimumSize)
                .accessibilityLabel(title)
                .accessibilityValue(display)
        }
    }

    private func save() {
        guard canSave, vehicle.canEditSimulation(isDraft: isDraft) else { return }
        do {
            try draft.apply(to: vehicle, since: original)
            switch historyAction {
            case .unchanged: break
            case .seed: FakeSurroundViewStore.shared.seedHistory(vin: vehicle.vin, count: 3)
            case .clear: FakeSurroundViewStore.shared.reset(vin: vehicle.vin)
            }
            dismiss()
        } catch {
            BBLogger.error(.app, "保存模拟车辆失败：\(error)")
            showSaveError = true
        }
    }
}

/// The same key paths drive the controls and the field-level merge on Save.
private struct SimulationFlag<Status>: Identifiable {
    let title: String
    let id: WritableKeyPath<Status, Bool>

    init(_ title: String, _ id: WritableKeyPath<Status, Bool>) {
        self.title = title
        self.id = id
    }
}

@MainActor
private enum SimulationFields {
    static let climateFlags: [SimulationFlag<VehicleStatus.ClimateStatus>] = [
        .init("空调开启", \.airControlOn), .init("前挡风玻璃除霜", \.defrostOn),
        .init("方向盘加热", \.steeringWheelHeatingOn)
    ]
    static let doorFlags: [SimulationFlag<VehicleStatus.DoorStatus>] = [
        .init("左前门开启", \.frontLeft), .init("右前门开启", \.frontRight),
        .init("左后门开启", \.backLeft), .init("右后门开启", \.backRight)
    ]
    static let windowFlags: [SimulationFlag<VehicleStatus.WindowStatus>] = [
        .init("左前车窗开启", \.frontLeft), .init("右前车窗开启", \.frontRight),
        .init("左后车窗开启", \.backLeft), .init("右后车窗开启", \.backRight)
    ]
    static let tireFlags: [SimulationFlag<VehicleStatus.TirePressureWarning>] = [
        .init("全部轮胎警告", \.all),
        .init("左前轮警告", \.frontLeft), .init("右前轮警告", \.frontRight),
        .init("左后轮警告", \.rearLeft), .init("右后轮警告", \.rearRight)
    ]
    static let accountFailures: [SimulationFlag<BBDebugConfiguration>] = [
        .init("登录失败", \.shouldFailLogin), .init("登录凭据验证失败", \.shouldFailCredentialValidation),
        .init("车辆列表获取失败", \.shouldFailVehicleFetch)
    ]
    static let vehicleFailures: [SimulationFlag<BBDebugConfiguration>] = [
        .init("车辆状态获取失败", \.shouldFailStatusFetch), .init("安全码验证失败", \.shouldFailPinValidation),
        .init("不支持环视拍摄", \.shouldFailSurroundView), .init("环视影像上传超时", \.shouldFailSurroundViewUpload)
    ]
    static let commandFailures: [SimulationFlag<BBDebugConfiguration>] = [
        .init("上锁失败", \.shouldFailLock), .init("解锁失败", \.shouldFailUnlock),
        .init("远程启动失败", \.shouldFailStartClimate), .init("远程熄火失败", \.shouldFailStopClimate)
    ]
}

// Keep previous values, never escaping closures that capture a SwiftData model.
// Restore only the fields this editor changed. Context.rollback() would also
// discard pending work from unrelated screens.
private protocol SimulationUndo {
    @MainActor func restore(on vehicle: BBVehicle)
}

private struct SimulationOriginal<Value>: SimulationUndo {
    let key: ReferenceWritableKeyPath<BBVehicle, Value>
    let value: Value

    @MainActor func restore(on vehicle: BBVehicle) {
        vehicle[keyPath: key] = value
    }
}

private struct SimulationDraft: Equatable {
    var model: String
    var nickname: String
    var fuel: Double?
    private let range: Distance?
    var kilometers: String
    var battery: Int?
    var engine: Bool?
    var lock: VehicleStatus.LockStatus
    var climate: VehicleStatus.ClimateStatus
    var extreme: ClimateOptions.KiaExtreme?
    var doors: VehicleStatus.DoorStatus
    var windows: VehicleStatus.WindowStatus
    var tires: VehicleStatus.TirePressureWarning
    var trunk: Bool
    var hood: Bool
    var sunroof: Bool
    var latitude: String
    var longitude: String
    var failures: Set<WritableKeyPath<BBDebugConfiguration, Bool>>

    @MainActor
    init(_ vehicle: BBVehicle) {
        model = vehicle.model
        nickname = vehicle.customName ?? ""
        fuel = vehicle.gasRange?.percentage
        range = vehicle.gasRange?.range
        let distance = vehicle.odometer
        kilometers = Self.numberText(distance.units.convert(distance.length, to: .kilometers))
        battery = vehicle.battery12V
        engine = vehicle.engineOn
        lock = vehicle.lockStatus ?? .unknown
        climate = vehicle.climateStatus ?? .init(
            defrostOn: false, airControlOn: false, steeringWheelHeatingOn: false,
            temperature: Temperature(value: 22, units: .celsius)
        )
        doors = vehicle.doorOpen ?? .init(frontLeft: false, frontRight: false, backLeft: false, backRight: false)
        windows = vehicle.windowOpen ?? .init(frontLeft: false, frontRight: false, backLeft: false, backRight: false)
        tires = vehicle.tirePressureWarning ?? .init(
            frontLeft: false, frontRight: false, rearLeft: false, rearRight: false, all: false
        )
        trunk = vehicle.trunkOpen ?? false
        hood = vehicle.hoodOpen ?? false
        sunroof = vehicle.sunroofOpen ?? false
        latitude = vehicle.location.map { Self.numberText($0.latitude) } ?? ""
        longitude = vehicle.location.map { Self.numberText($0.longitude) } ?? ""
        let flags = SimulationFields.accountFailures + SimulationFields.vehicleFailures + SimulationFields.commandFailures
        let configuration = vehicle.debugConfiguration
        extreme = configuration?.simulatedExtreme
        failures = Set(flags.compactMap { configuration?[keyPath: $0.id] == true ? $0.id : nil })
    }

    private static func numberText(_ number: Double) -> String {
        let text = String(number)
        return text.hasSuffix(".0") ? String(text.dropLast(2)) : text
    }

    private static func number(_ input: String) -> Double? {
        var value = input.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "−", with: "-")
        // Do not silently turn a pasted mileage such as 25,000 into 25 km.
        if Locale.current.decimalSeparator == "," { value = value.replacingOccurrences(of: ",", with: ".") }
        guard let number = Double(value), number.isFinite else { return nil }
        return number
    }

    @MainActor
    func displayRange(since original: Self) -> Distance? {
        guard fuel != original.fuel, let fuel else { return range }
        return SimulatedK5.fuelRange(percentage: fuel).range
    }

    func invalidLocation(since original: Self) -> Bool {
        guard latitude != original.latitude || longitude != original.longitude else { return false }
        if latitude.isEmpty && longitude.isEmpty { return false }
        guard let lat = Self.number(latitude), let lon = Self.number(longitude) else { return true }
        return !(-90 ... 90).contains(lat) || !(-180 ... 180).contains(lon)
    }

    func validationError(since original: Self) -> String? {
        if model != original.model && model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "请填写车型名称。"
        }
        if kilometers != original.kilometers {
            guard let value = Self.number(kilometers), value >= 0, value < Double(Int.max) else {
                return "请输入有效的累计里程，最小为 0 公里。"
            }
        }
        if invalidLocation(since: original) { return "请检查模拟位置的经纬度。" }
        return nil
    }

    /// Merge changed fields into the latest model. Unedited optional values, units,
    /// configuration IDs and flags changed by a concurrent status refresh survive.
    @MainActor
    func apply(to vehicle: BBVehicle, since original: Self,
               save: @MainActor (ModelContext) throws -> Void = { try $0.save() }) throws {
        var undo: [any SimulationUndo] = []
        @MainActor
        func write<Value>(_ key: ReferenceWritableKeyPath<BBVehicle, Value>, _ value: Value) {
            undo.append(SimulationOriginal(key: key, value: vehicle[keyPath: key]))
            vehicle[keyPath: key] = value
        }

        @MainActor
        func merge<Status>(_ key: KeyPath<Self, Status>, into latest: Status?,
                           fields: [SimulationFlag<Status>]) -> Status {
            let before = original[keyPath: key]
            let after = self[keyPath: key]
            var result = latest ?? before
            for field in fields where before[keyPath: field.id] != after[keyPath: field.id] {
                result[keyPath: field.id] = after[keyPath: field.id]
            }
            return result
        }

        if fuel != original.fuel, let fuel {
            write(\.gasRange, SimulatedK5.fuelRange(percentage: fuel))
        }
        if kilometers != original.kilometers, let km = Self.number(kilometers), km != Self.number(original.kilometers) {
            write(\.odometer, Distance(length: km, units: .kilometers))
        }
        if engine != original.engine { write(\.engineOn, engine) }
        if lock != original.lock { write(\.lockStatus, lock) }
        if battery != original.battery { write(\.battery12V, battery) }
        if climate != original.climate {
            var updated = merge(\.climate, into: vehicle.climateStatus, fields: SimulationFields.climateFlags)
            if climate.temperature != original.climate.temperature { updated.temperature = climate.temperature }
            write(\.climateStatus, updated)
        }
        if doors != original.doors {
            write(\.doorOpen, merge(\.doors, into: vehicle.doorOpen, fields: SimulationFields.doorFlags))
        }
        if windows != original.windows {
            write(\.windowOpen, merge(\.windows, into: vehicle.windowOpen, fields: SimulationFields.windowFlags))
        }
        if tires != original.tires {
            write(\.tirePressureWarning, merge(\.tires, into: vehicle.tirePressureWarning, fields: SimulationFields.tireFlags))
        }
        if trunk != original.trunk { write(\.trunkOpen, trunk) }
        if hood != original.hood { write(\.hoodOpen, hood) }
        if sunroof != original.sunroof { write(\.sunroofOpen, sunroof) }
        if latitude != original.latitude || longitude != original.longitude {
            if latitude.isEmpty && longitude.isEmpty {
                write(\.location, nil)
                write(\.locationFetchedAt, nil)
            } else if let lat = Self.number(latitude), let lon = Self.number(longitude) {
                let changedLat = lat != Self.number(original.latitude)
                let changedLon = lon != Self.number(original.longitude)
                var location = vehicle.location ?? .init(latitude: lat, longitude: lon)
                if changedLat { location.latitude = lat }
                if changedLon { location.longitude = lon }
                if changedLat || changedLon {
                    write(\.location, location)
                    write(\.locationFetchedAt, nil)
                }
            }
        }

        let editedTarget = extreme != original.extreme || climate.temperature != original.climate.temperature
        if !undo.isEmpty || editedTarget { write(\.lastUpdated, Date()) }
        if model != original.model { write(\.model, model.trimmingCharacters(in: .whitespacesAndNewlines)) }
        if nickname != original.nickname {
            let trimmed = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
            write(\.customName, trimmed.isEmpty ? nil : trimmed)
        }
        if failures != original.failures || editedTarget {
            var configuration = vehicle.debugConfiguration ?? BBDebugConfiguration()
            if editedTarget { configuration.simulatedExtreme = extreme }
            for key in failures.symmetricDifference(original.failures) {
                configuration[keyPath: key] = failures.contains(key)
            }
            write(\.debugConfiguration, configuration)
        }

        // A vehicle being added has no context until its account is saved.
        guard !undo.isEmpty, let context = vehicle.modelContext else { return }
        do {
            try save(context)
        } catch {
            for field in undo.reversed() { field.restore(on: vehicle) }
            throw error
        }
    }
}

extension SimulatedK5 {
    struct Selection: Equatable {
        let accountID: UUID
        let vehicleID: UUID

        @MainActor
        func resolve(accounts: [BBAccount], vehicles: [BBVehicle]) -> BBVehicle? {
            let owners = accounts.filter { !$0.isDeleted && $0.id == accountID }
            let matches = vehicles.filter { !$0.isDeleted && $0.id == vehicleID }
            guard owners.count == 1, let owner = owners.first, owner.brandEnum == .fake,
                  matches.count == 1, let car = matches.first, !car.isHidden,
                  car.isSimulatedK5, car.account === owner, car.accountId == accountID,
                  let context = owner.modelContext, car.modelContext === context,
                  owner.vehicles?.contains(where: { $0 === car }) == true else { return nil }
            return car
        }
    }

    /// Only insert fresh models in this transaction. A failed save must leave
    /// the editor's drafts and other screens' unsaved changes intact.
    static func createAccount(_ account: BBAccount, drafts: [BBVehicle], in container: ModelContainer,
                              save: @MainActor (ModelContext) throws -> Void = { try $0.save() }) throws -> Selection {
        guard account.brandEnum == .fake, account.modelContext == nil, !account.isDeleted,
              account.vehicles?.isEmpty != false,
              drafts.allSatisfy({ $0.canEditSimulation(isDraft: true) }),
              Set(drafts.map(\.vin)).count == drafts.count else { throw CancellationError() }
        let writer = ModelContext(container)
        writer.autosaveEnabled = false
        let inputs = drafts.isEmpty ? [make(accountId: account.id)] : drafts
        let first = try nextSortOrder(in: writer, count: inputs.count)
        let cars = try inputs.enumerated().map { index, draft in
            let car = make(accountId: account.id, index: index, vin: draft.vin, regId: draft.regId)
            try SimulationDraft(draft).apply(to: car, since: SimulationDraft(car))
            car.sortOrder = first + index
            return car
        }
        writer.insert(account)
        for car in cars {
            writer.insert(car)
            car.account = account
        }
        let selection = Selection(accountID: account.id, vehicleID: cars[0].id)
        try save(writer)
        return selection
    }
}

#Preview("编辑模拟车辆") {
    @Previewable @State var vehicle = SimulatedK5.make(accountId: UUID())
    NavigationStack {
        FakeVehicleDetailView(vehicle: vehicle, isDraft: true)
    }
    .modelContainer(for: [BBAccount.self, BBVehicle.self], inMemory: true)
}
