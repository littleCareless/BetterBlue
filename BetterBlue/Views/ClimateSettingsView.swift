//
//  ClimateSettingsView.swift
//  BetterBlue
//
//  Created by Mark Schmidt on 8/25/25.
//

import BetterBlueKit
import SwiftData
import SwiftUI

struct ClimateSettingsContent: View {
    let vehicle: BBVehicle
    @Bindable var preset: ClimatePreset
    /// Pop back after "Delete Preset" — for the copy pushed from the
    /// presets list. In `ClimateSettingsSheet`'s tabs the deleted
    /// preset's tab just goes away (`dismiss` there would close the
    /// whole sheet).
    var dismissesOnDelete = false
    @State private var appSettings = AppSettings.shared
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query private var allClimatePresets: [ClimatePreset]
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var confirmingDeletion = false
    @State private var editingName = false
    @State private var editingClimate = false
    @State private var newName = ""
    @State private var saveFailure: String?

    private var vehiclePresets: [ClimatePreset] {
        allClimatePresets.filter { $0.vehicle?.id == vehicle.id }.sorted { $0.sortOrder < $1.sortOrder }
    }

    var body: some View {
        // The preset too: "Delete Preset" deletes it while this view is
        // still on screen, and SwiftUI re-renders it once more before the
        // tab or navigation entry holding it goes away. Reading
        // `preset.climateOptions` then traps in SwiftData.
        PersistentModelGuard(model: vehicle) {
            PersistentModelGuard(model: preset) {
                activeBody
            }
        }
    }

    @ViewBuilder
    private var activeBody: some View {
        DSList {
            if !vehicle.isChinaKia {
                ClimateQuickPanel(vehicle: vehicle, preset: preset)
            }
            // Preset info section with editable name and icon
            Section {
                let layout = typeSize >= .xxLarge
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: DSSpacing.xs))
                    : AnyLayout(HStackLayout(spacing: DSSpacing.sm))
                layout {
                    let icon = Image(systemName: preset.iconName)
                        .font(.title2)
                        .foregroundStyle(DSColor.accent)
                        .frame(width: 44, height: 44)
                    Menu {
                        ForEach(ClimatePreset.availableIcons, id: \.icon) { option in
                            Button {
                                saveEdit { preset.iconName = option.icon }
                            } label: {
                                Label(option.name, systemImage: option.icon)
                            }
                        }
                    } label: {
                        icon.contentShape(Rectangle())
                    }
                    .accessibilityLabel("更换场景图标")

                    Button {
                        newName = preset.name
                        editingName = true
                    } label: {
                        Label(preset.name == "Default" ? "默认场景" : preset.name, systemImage: "pencil")
                            .dsText(DSTypography.headline)
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(DSPressStyle())
                    .accessibilityHint("编辑场景名称")

                    if typeSize < .xxLarge { Spacer(minLength: 0) }

                    if vehiclePresets.count > 1 {
                        Button(preset.isSelected ? "已默认" : "设为默认") {
                            selectPreset(preset)
                        }
                        .buttonStyle(.glass)
                        .disabled(preset.isSelected)
                    }
                }
            }

            if vehicle.showsClimateScenes {
                Section("启动设置") {
                    Text(SceneLaunch(preset, vehicle: vehicle).options.kiaSceneSummary)
                        .dsText(DSTypography.rowLabel)
                    Button { editingClimate = true } label: {
                        Label("编辑温度、除霜与时长", systemImage: "slider.horizontal.3")
                    }
                }
                .sheet(isPresented: $editingClimate) {
                    ClimateSettingsSheet(vehicle: vehicle, initial: preset.climateOptions, preset: preset,
                                         suggestedName: preset.name, icon: preset.iconName)
                }
            } else { climateControlsSection }

            if vehicle.isChinaKia {
                SceneRunSection(vehicle: vehicle, preset: preset)
            }

            // Delete button (only if there are multiple presets)
            if vehiclePresets.count > 1 {
                Section {
                    Button("删除场景", role: .destructive) {
                        confirmingDeletion = true
                    }
                    .confirmationDialog("删除「\(preset.name)」的本地设置？", isPresented: $confirmingDeletion,
                                        titleVisibility: .visible) {
                        Button("删除场景", role: .destructive) { deleteCurrentPreset() }
                        Button("取消", role: .cancel) {}
                    }
                }
            }
        }
        .navigationTitle("编辑场景")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: preset.climateOptions) { _, _ in
            // The scene sheet persists its own draft. Only the legacy controls
            // still bind directly to the SwiftData object.
            guard !vehicle.showsClimateScenes else { return }
            do { try modelContext.save() }
            catch { saveFailure = "未能保存空调参数，请重试。" }
        }
        .onAppear {
            createDefaultPresetIfNeeded()
        }
        .alert("编辑场景名称", isPresented: $editingName) {
            TextField("场景名称", text: $newName)
            Button("取消", role: .cancel) {}
            Button("保存") {
                let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !vehiclePresets.contains(where: { $0.id != preset.id && $0.name == name }) else {
                    saveFailure = "已存在同名场景，请换一个名称。"
                    return
                }
                saveEdit { preset.name = name }
            }.disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .alert("场景未保存", isPresented: Binding(
            get: { saveFailure != nil }, set: { if !$0 { saveFailure = nil } }
        )) {
            Button("好", role: .cancel) {}
        } message: { Text(saveFailure ?? "") }
    }

    var defrostIcon: String {
        preset.climateOptions.defrost ?
            "windshield.front.and.heat.waves" : "windshield.front.and.wiper"
    }

    var defrostColor: Color {
        preset.climateOptions.defrost ? Color.orange : Color.secondary
    }

    var rearDefrostIcon: String {
        preset.climateOptions.rearDefrostEnabled ? "windshield.rear.and.heat.waves" : "windshield.rear.and.wiper"
    }

    var rearDefrostColor: Color {
        preset.climateOptions.rearDefrostEnabled ? Color.orange : Color.secondary
    }

    @ViewBuilder
    private var climateControlsSection: some View {
        // Temperature Section
        Section("空调") {
            TemperatureArcControl(
                temperature: $preset.climateOptions.temperature,
                preferredUnit: appSettings.preferredTemperatureUnit
            )
            .frame(height: 250)
            .padding(.bottom, -20)
            HStack(spacing: 16) {
                // Defrost icon
                Image(systemName: defrostIcon)
                    .font(.title2)
                    .foregroundColor(defrostColor)
                    .frame(width: 32)

                // Text and toggle
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("除霜")
                            .font(.subheadline)
                            .fontWeight(.medium)

                        Text(preset.climateOptions.defrost ? "开启" : "关闭")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }

                    Spacer()
                    Toggle("", isOn: $preset.climateOptions.defrost)
                        .labelsHidden()
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(
                preset.climateOptions.defrost ?
                    Color.orange.opacity(0.1) :
                    Color.clear
            )
            .animation(.easeInOut(duration: 0.2), value: preset.climateOptions.defrost)
            .listRowInsets(EdgeInsets())

            HStack(spacing: 16) {
                // Rear defrost icon
                Image(systemName: vehicle.isChinaKia ? "heat.waves" : rearDefrostIcon)
                    .font(.title2)
                    .foregroundColor(rearDefrostColor)
                    .frame(width: 32)

                // Text and toggle
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(vehicle.isChinaKia ? "加热功能" : "后除霜")
                            .font(.subheadline)
                            .fontWeight(.medium)

                        Text(preset.climateOptions.rearDefrostEnabled ? "开启" : "关闭")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }

                    Spacer()
                    Toggle("", isOn: $preset.climateOptions.rearDefrostEnabled)
                        .labelsHidden()
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(
                preset.climateOptions.rearDefrostEnabled ?
                    Color.orange.opacity(0.1) :
                    Color.clear
            )
            .animation(.easeInOut(duration: 0.2), value: preset.climateOptions.rearDefrostEnabled)
            .listRowInsets(EdgeInsets())
            if vehicle.showClimateDuration || vehicle.generation >= 3 {
                HStack(spacing: 16) {
                    Image(systemName: "clock")
                        .font(.title2)
                        .foregroundColor(Color.secondary)
                        .frame(width: 32)
                    Picker("空调时长", selection: $preset.climateOptions.duration) {
                        Text("5 分钟").tag(5)
                        Text("10 分钟").tag(10)
                        Text("15 分钟").tag(15)
                        Text("20 分钟").tag(20)
                        Text("25 分钟").tag(25)
                        Text("30 分钟").tag(30)
                    }
                    .pickerStyle(.menu)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .animation(.easeInOut(duration: 0.2), value: preset.climateOptions.rearDefrostEnabled)
                .listRowInsets(EdgeInsets())
            }
        }

        // Heated Steering Wheel Section
        Section("附件") {
            HStack(spacing: 16) {
                // Steering wheel icon
                Image(systemName: preset.climateOptions.steeringWheel > 0 ?
                    "steeringwheel.and.heat.waves" : "steeringwheel")
                    .font(.title2)
                    .foregroundColor(preset.climateOptions.steeringWheel > 0 ? Color.orange : Color.secondary)
                    .frame(width: 32)

                // Text and toggle
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("方向盘加热")
                            .font(.subheadline)
                            .fontWeight(.medium)

                        Text(preset.climateOptions.steeringWheel > 0 ? "开启" : "关闭")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }

                    Spacer()

                    Toggle("", isOn: Binding(
                        get: { preset.climateOptions.steeringWheel > 0 },
                        set: { preset.climateOptions.steeringWheel = $0 ? 1 : 0 }
                    ))
                    .labelsHidden()
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(
                preset.climateOptions.steeringWheel > 0 ?
                    Color.orange.opacity(0.1) :
                    Color.clear
            )
            .animation(.easeInOut(duration: 0.2), value: preset.climateOptions.steeringWheel)
            .listRowInsets(EdgeInsets())
        }

        if vehicle.generation >= 3 || vehicle.enableSeatHeatControls {
            let seats = typeSize >= .xxLarge
                ? AnyLayout(VStackLayout(spacing: 0))
                : AnyLayout(HStackLayout(spacing: 0))
            Section("前排座椅") {
                seats {
                    SeatHeatControl(
                        level: $preset.climateOptions.frontLeftSeat,
                        cooling: $preset.climateOptions.frontLeftVentilationEnabled,
                        position: "left"
                    )

                    Divider()

                    SeatHeatControl(
                        level: $preset.climateOptions.frontRightSeat,
                        cooling: $preset.climateOptions.frontRightVentilationEnabled,
                        position: "right"
                    )
                }
                .listRowInsets(EdgeInsets())
            }
            Section("后排座椅") {
                seats {
                    SeatHeatControl(
                        level: $preset.climateOptions.rearLeftSeat,
                        cooling: $preset.climateOptions.rearLeftVentilationEnabled,
                        position: "left"
                    )

                    Divider()

                    SeatHeatControl(
                        level: $preset.climateOptions.rearRightSeat,
                        cooling: $preset.climateOptions.rearRightVentilationEnabled,
                        position: "right"
                    )
                }
                .listRowInsets(EdgeInsets())
            }
        }
    }
}

private struct ClimateQuickPanel: View {
    let vehicle: BBVehicle
    let preset: ClimatePreset
    @Environment(\.modelContext) private var context
    @State private var sending = false
    @State private var feedback = ""
    @State private var confirming = false
    @State private var action = Action.start
    enum Action: String { case start = "启动空调", stop = "关闭", vent = "主驾通风", cool = "急速降温", heat = "急速升温" }

    private var simulated: Bool { vehicle.account?.brandEnum == .fake }

    private var targetLabel: String {
        let settings = preset.climateOptions
        if simulated {
            guard settings.climate else { return "仅发动机" }
            if let extreme = settings.kiaExtreme { return extreme == .low ? "最低温" : "最高温" }
        }
        return settings.temperature.units.format(settings.temperature.value, to: .celsius)
    }

    private func title(for choice: Action) -> String {
        if simulated && choice == .start { return "模拟启动" }
        if simulated && choice == .stop { return "停止模拟" }
        return choice.rawValue
    }

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 14) {
                Label(simulated ? "本地模拟 · \(preset.name)" : "\(preset.name) · 目标温度", systemImage: "fan.fill")
                    .font(.headline)
                HStack {
                    Text(targetLabel).dsText(.largeTitle.weight(.medium).monospacedDigit(), color: DSColor.accent)
                    Spacer()
                    if !simulated {
                        Text("\(preset.climateOptions.duration) 分钟").font(.headline)
                    }
                }
                let air = vehicle.reportedAirOn.map { $0 ? "空调开启" : "空调关闭" } ?? "空调状态未知"
                let target = vehicle.reportedSetPoint.map { " · 设定 \($0)" } ?? ""
                Text((simulated ? "当前模拟 · " : "上次上报 · ") + air + target).font(.caption)
                if simulated {
                    Text(SimulatedClimate.notice).font(.footnote).foregroundStyle(DSColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Grid(horizontalSpacing: DSSpacing.glassGroup, verticalSpacing: DSSpacing.glassGroup) {
                    GridRow { control(.start); control(.stop) }
                    GridRow {
                        control(.cool)
                        if simulated { control(.heat) }
                        else if vehicle.generation >= 3 || vehicle.enableSeatHeatControls { control(.vent) }
                    }
                }
                .buttonStyle(.glass)
                .dsGlassGroup()
                .disabled(sending || vehicle.account == nil)
                if sending { ProgressView(simulated ? "正在更新模拟状态…" : "正在提交指令…").tint(DSColor.accent) }
                if !feedback.isEmpty { Text(feedback).font(.footnote) }
            }
            .padding(.vertical, DSSpacing.xs)
            .alert(title(for: action), isPresented: $confirming) {
                Button("取消", role: .cancel) {}
                Button("确认") { send(action) }
            } message: {
                if simulated {
                    Text(action == .stop ? "只停止本地模拟引擎和空调。" : "只更新模拟车辆，启动后需手动停止。\n\(SimulatedClimate.startSummary(options(for: action)))")
                } else {
                    Text(action == .stop ? "将停止 \(vehicle.displayName) 的远程启动。" : "将远程启动 \(vehicle.displayName) 并开启空调。\(action == .cool ? "本次设为 22°C。" : "")请确认车辆在室外通风处，车内无人及宠物。")
                }
            }
        }
    }

    private func control(_ choice: Action) -> some View {
        Button { action = choice; confirming = true } label: {
            Text(title(for: choice)).frame(maxWidth: .infinity, minHeight: TapTarget.minimumSize)
        }
    }

    private func options(for choice: Action) -> ClimateOptions {
        if simulated {
            switch choice {
            case .cool: return KiaClimateScene.cool.options()
            case .heat: return KiaClimateScene.heat.options()
            default: return SimulatedClimate.options(preset.climateOptions)
            }
        }
        var options = preset.climateOptions
        options.climate = true
        if choice == .vent { options.frontLeftSeat = 0; options.frontLeftVentilationEnabled = true }
        if choice == .cool {
            options = ClimateOptions(preferredUnits: .celsius)
            options.temperature = .init(value: 22, units: .celsius)
            options.duration = preset.climateOptions.duration
        }
        return options
    }

    private func send(_ choice: Action) {
        guard !sending, let selected = BBVehicle.BindingIdentity(vehicle, in: context),
              let account = vehicle.account, !preset.isDeleted, preset.modelContext === context, preset.vehicle === vehicle,
              !vehicle.isChinaKia, choice != .heat || simulated else { return }
        let options = options(for: choice)
        sending = true
        feedback = ""
        Task {
            defer { sending = false }
            do {
                guard selected.matches(vehicle, in: context) else { return }
                let outcome: VehicleCommandOutcome
                if choice == .stop { outcome = try await account.stopClimate(vehicle, modelContext: context) }
                else { outcome = try await account.startClimate(vehicle, options: options, modelContext: context) }
                guard selected.matches(vehicle, in: context) else { return }
                if account.brandEnum == .fake {
                    feedback = choice == .stop ? "模拟引擎和空调已关闭" : "已模拟启动 · \(SimulatedClimate.startSummary(options))"
                    return
                }
                feedback = outcome == .confirmed ? "车辆已确认指令" : "指令已受理，等待车辆回报"
            } catch is CancellationError { return }
            catch { feedback = "操作未确认：\(error.localizedDescription)" }
        }
    }
}

// MARK: - ClimateSettingsContent Extensions

extension ClimateSettingsContent {
    private func createDefaultPresetIfNeeded() {
        if vehiclePresets.isEmpty {
            let defaultPreset = ClimatePreset(
                name: "Default",
                iconName: "fan",
                climateOptions: ClimateOptions(preferredUnits: AppSettings.shared.preferredTemperatureUnit),
                isSelected: true,
                vehicle: vehicle
            )
            modelContext.insert(defaultPreset)
            do { try modelContext.save() }
            catch {
                modelContext.delete(defaultPreset)
                saveFailure = "未能创建默认场景，请重试。"
            }
        }
    }

    private func selectPreset(_ preset: ClimatePreset) {
        do { try ClimatePresetEdit.select(preset, among: vehiclePresets, in: modelContext) }
        catch { saveFailure = "未能更改默认场景，请重试。" }
    }

    private func deleteCurrentPreset() {
        guard vehiclePresets.count > 1 else { return }

        do {
            try ClimatePresetEdit.remove(preset, from: vehiclePresets, in: modelContext)
            if dismissesOnDelete { dismiss() }
        } catch {
            saveFailure = "未能删除场景，请重试。"
        }
    }

    private func saveEdit(_ edit: () -> Void) {
        do { try ClimatePresetEdit.save(in: modelContext, edit) }
        catch { saveFailure = "未能更新场景，请重试。" }
    }
}

#Preview {
    let sampleVehicle = BBVehicle(from: Vehicle(
        vin: "testVin",
        regId: "testRegId",
        model: "Ioniq 5",
        accountId: UUID(),
        fuelType: .gas,
        generation: 3,
        odometer: .init(length: 500, units: .miles),
        vehicleKey: nil,
    ))

    ClimateSettingsSheet(vehicle: sampleVehicle)
        .modelContainer(for: [BBAccount.self, BBVehicle.self, ClimatePreset.self])
}
