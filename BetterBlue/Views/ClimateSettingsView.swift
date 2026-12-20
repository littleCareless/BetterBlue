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
    @State private var editingName = false
    @State private var editingClimate = false
    @State private var newName = ""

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
            if vehicle.isChinaKia {
                SceneRunSection(vehicle: vehicle, preset: preset)
            } else {
                ClimateQuickPanel(vehicle: vehicle, preset: preset)
            }
            // Preset info section with editable name and icon
            Section {
                HStack {
                    let icon = Image(systemName: preset.iconName)
                        .font(.title2)
                        .foregroundStyle(DSColor.accent)
                        .frame(width: 32)
                    // The row is laid out by the bare icon; the menu
                    // floats over it with a full-size frame. (A menu's
                    // tap target is its label's frame, so
                    // `expandedTapTarget()` can't grow it — and outside
                    // that frame a tap goes to the rename button, which
                    // answers for the whole row.)
                    icon
                        .hidden()
                        .overlay {
                            Menu {
                                ForEach(ClimatePreset.availableIcons, id: \.icon) { option in
                                    Button {
                                        preset.iconName = option.icon
                                        savePreset(preset)
                                    } label: {
                                        Label(option.name, systemImage: option.icon)
                                    }
                                }
                            } label: {
                                icon
                                    .frame(minWidth: TapTarget.minimumSize, minHeight: TapTarget.minimumSize)
                                    .contentShape(Rectangle())
                            }
                        }

                    Button {
                        newName = preset.name
                        editingName = true
                    } label: {
                        Text(preset.name)
                            .font(.headline)
                            .fontWeight(.semibold)
                            .foregroundColor(.primary)
                    }

                    Spacer()

                    if vehiclePresets.count > 1 {
                        Button(preset.isSelected ? "已默认" : "设为默认") {
                            selectPreset(preset)
                        }
                        .buttonStyle(.glass)
                        .disabled(preset.isSelected)
                    }
                }
            }

            if vehicle.isChinaKia {
                Section("启动设置") {
                    Button { editingClimate = true } label: {
                        Label("编辑温度、除霜与时长", systemImage: "slider.horizontal.3")
                    }
                }
                .sheet(isPresented: $editingClimate) {
                    ClimateSettingsSheet(vehicle: vehicle, initial: preset.climateOptions, preset: preset,
                                         suggestedName: preset.name, icon: preset.iconName)
                }
            } else { climateControlsSection }

            // Delete button (only if there are multiple presets)
            if vehiclePresets.count > 1 {
                Section {
                    Button("删除场景", role: .destructive) {
                        deleteCurrentPreset()
                    }
                }
            }
        }
        .navigationTitle("编辑场景")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: preset.climateOptions) { _, _ in
            savePreset(preset)
        }
        .onAppear {
            createDefaultPresetIfNeeded()
        }
        .alert("编辑场景名称", isPresented: $editingName) {
            TextField("场景名称", text: $newName)
            Button("取消", role: .cancel) {}
            Button("保存") {
                preset.name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                savePreset(preset)
            }.disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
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
            Section("前排座椅") {
                HStack(spacing: 0) {
                    SeatHeatControl(
                        level: $preset.climateOptions.frontLeftSeat,
                        cooling: $preset.climateOptions.frontLeftVentilationEnabled,
                        position: "left"
                    )

                    Rectangle()
                        .fill(DSColor.separator)
                        .frame(width: 0.5)

                    SeatHeatControl(
                        level: $preset.climateOptions.frontRightSeat,
                        cooling: $preset.climateOptions.frontRightVentilationEnabled,
                        position: "right"
                    )
                }
                .listRowInsets(EdgeInsets())
            }
            Section("后排座椅") {
                HStack(spacing: 0) {
                    SeatHeatControl(
                        level: $preset.climateOptions.rearLeftSeat,
                        cooling: $preset.climateOptions.rearLeftVentilationEnabled,
                        position: "left"
                    )

                    Rectangle()
                        .fill(DSColor.separator)
                        .frame(width: 0.5)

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
    enum Action: String { case start = "启动空调", stop = "关闭", vent = "主驾通风", cool = "快速降温" }

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 14) {
                Label("\(preset.name) · 目标温度", systemImage: "fan.fill").font(.headline)
                HStack {
                    let target = preset.climateOptions.temperature
                    Text(target.units.format(target.value, to: .celsius)).font(.system(size: 42, weight: .bold, design: .rounded))
                    Spacer()
                    Text("\(preset.climateOptions.duration) 分钟").font(.headline)
                }
                Text(vehicle.reportedAirOn.map { $0 ? "上次上报 · 空调开启" : "上次上报 · 空调关闭" } ?? "空调状态未知").font(.caption)
                Grid {
                    GridRow { control(.start); control(.stop) }
                    GridRow {
                        control(.cool)
                        if vehicle.generation >= 3 || vehicle.enableSeatHeatControls { control(.vent) }
                    }
                }.buttonStyle(.glass).disabled(sending || vehicle.account == nil)
                if sending { ProgressView().tint(.white) }
                if !feedback.isEmpty { Text(feedback).font(.footnote) }
            }.padding(18).foregroundStyle(.white).listRowInsets(EdgeInsets())
                .listRowBackground(LinearGradient(colors: [.indigo, Color(red: 0.03, green: 0.46, blue: 0.58)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .alert(action.rawValue, isPresented: $confirming) {
                    Button("取消", role: .cancel) {}
                    Button("确认") { send(action) }
                } message: {
                    Text(action == .stop ? "将停止 \(vehicle.displayName) 的远程启动。" : "将远程启动 \(vehicle.displayName) 并开启空调。\(action == .cool ? "本次设为 22°C。" : "")请确认车辆在室外通风处，车内无人及宠物。")
                }
            if vehicle.isChinaKia {
                NavigationLink { EngineReservationView(vehicle: vehicle) } label: { Label("预约启动与出发空调", systemImage: "clock.badge.checkmark") }
            }
        }
    }

    private func control(_ choice: Action) -> some View {
        Button { action = choice; confirming = true } label: { Text(choice.rawValue).frame(maxWidth: .infinity) }
    }

    private func send(_ choice: Action) {
        guard let account = vehicle.account, !sending else { return }
        var options = preset.climateOptions
        options.climate = true
        if choice == .vent { options.frontLeftSeat = 0; options.frontLeftVentilationEnabled = true }
        if choice == .cool {
            options = ClimateOptions(preferredUnits: .celsius)
            options.temperature = .init(value: 22, units: .celsius)
            options.duration = preset.climateOptions.duration
        }
        sending = true
        feedback = ""
        Task {
            defer { sending = false }
            do {
                let outcome: VehicleCommandOutcome
                if choice == .stop { outcome = try await account.stopClimate(vehicle, modelContext: context) }
                else { outcome = try await account.startClimate(vehicle, options: options, modelContext: context) }
                if vehicle.isChinaKia { return }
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
            try? modelContext.save()
        }
    }

    private func selectPreset(_ preset: ClimatePreset) {
        // Deselect all presets for this vehicle
        for other in vehiclePresets {
            other.isSelected = false
        }
        // Select the chosen preset
        preset.isSelected = true
        try? modelContext.save()
    }

    private func deleteCurrentPreset() {
        guard vehiclePresets.count > 1 else { return }

        // Read everything needed from the preset before deleting it.
        let deletedID = preset.id
        let wasSelected = preset.isSelected
        if dismissesOnDelete { dismiss() }
        modelContext.delete(preset)

        // If we deleted the selected preset, select the first remaining one
        if wasSelected {
            let remainingPresets = vehiclePresets.filter { $0.id != deletedID }
            remainingPresets.first?.isSelected = true
        }

        try? modelContext.save()
    }

    private func savePreset(_: ClimatePreset) {
        try? modelContext.save()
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
