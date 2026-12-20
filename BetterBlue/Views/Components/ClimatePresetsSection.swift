//
//  ClimatePresetsSection.swift
//  BetterBlue
//
//  Created by Mark Schmidt on 9/8/25.
//

import BetterBlueKit
import SwiftData
import SwiftUI

struct ClimatePresetsSection: View {
    let bbVehicle: BBVehicle
    let vehiclePresets: [ClimatePreset]
    @Environment(\.modelContext) private var modelContext

    var body: some View {
        if bbVehicle.isChinaKia || !vehiclePresets.isEmpty {
            Section {
                if vehiclePresets.isEmpty {
                    Text("添加一个场景，保存常用的空调设置。").foregroundStyle(.secondary)
                }
                ForEach(vehiclePresets, id: \.id) { preset in
                    HStack(spacing: 0) {
                        Button {
                            selectPreset(preset)
                        } label: {
                            Image(systemName: preset.isSelected ? "checkmark.circle.fill" : "circle")
                                .foregroundColor(preset.isSelected ? .green : .gray)
                                .frame(width: 32)
                                .expandedTapTarget()
                        }
                        .buttonStyle(.plain)

                        NavigationLink(destination: ClimateSettingsContent(
                            vehicle: bbVehicle,
                            preset: preset,
                            dismissesOnDelete: true
                        )) {
                            HStack {
                                Image(systemName: preset.iconName)
                                    .foregroundStyle(DSColor.accent)
                                    .frame(width: 20)

                                VStack(alignment: .leading, spacing: 3) {
                                    Text(preset.name).font(.subheadline)
                                    if bbVehicle.isChinaKia {
                                        Text(preset.climateOptions.kiaSceneSummary)
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                }

                                Spacer()
                            }
                            .contentShape(Rectangle())
                        }
                    }
                }
                .onMove(perform: movePresets)
                .onDelete(perform: deletePresets)
            } header: {
                HStack {
                    Text(bbVehicle.isChinaKia ? "智能场景" : "空调预设")
                    Spacer()
                    Menu {
                        if bbVehicle.isChinaKia {
                            ForEach(KiaClimateScene.allCases, id: \.self) { scene in
                                Button { createNewPreset(scene) } label: {
                                    Label(scene.rawValue, systemImage: scene.symbol)
                                }
                            }
                        }
                        Button { createNewPreset() } label: { Label("自定义", systemImage: "slider.horizontal.3") }
                    } label: {
                        Label(bbVehicle.isChinaKia ? "添加场景" : "添加预设", systemImage: "plus")
                    }
                    .font(.caption)
                    .foregroundStyle(DSColor.accent)
                }
            } footer: {
                if bbVehicle.isChinaKia {
                    Text("勾选默认场景，点名称编辑。添加或切换场景不会启动车辆。")
                }
            }
        }
    }

    private func movePresets(from source: IndexSet, to destination: Int) {
        var presets = Array(vehiclePresets)
        presets.move(fromOffsets: source, toOffset: destination)

        for (index, preset) in presets.enumerated() {
            preset.sortOrder = index
        }

        do {
            try modelContext.save()
        } catch {
            BBLogger.error(.app, "ClimatePresetsSection: Failed to update preset order: \(error)")
        }
    }

    private func deletePresets(offsets: IndexSet) {
        guard vehiclePresets.count > 1 else { return }

        for index in offsets {
            let preset = vehiclePresets[index]
            let wasSelected = preset.isSelected

            modelContext.delete(preset)

            if wasSelected {
                let remainingPresets = vehiclePresets.filter { $0.id != preset.id }
                remainingPresets.first?.isSelected = true
            }
        }

        do {
            try modelContext.save()
        } catch {
            BBLogger.error(.app, "ClimatePresetsSection: Failed to delete preset: \(error)")
        }
    }

    private func createNewPreset(_ scene: KiaClimateScene? = nil) {
        let randomIcon = ClimatePreset.availableIcons.randomElement()?.icon ?? "fan"
        let newPreset = ClimatePreset(
            name: scene?.rawValue ?? "自定义 \(vehiclePresets.count + 1)",
            iconName: scene?.symbol ?? randomIcon,
            climateOptions: scene?.options(rearHeating: bbVehicle.cabinFeatureNames?.contains(KiaCabinFeature.rearWindow.rawValue) == true) ?? ClimateOptions(preferredUnits: bbVehicle.isChinaKia ? .celsius : AppSettings.shared.preferredTemperatureUnit),
            isSelected: vehiclePresets.isEmpty,
            vehicle: bbVehicle
        )
        newPreset.sortOrder = vehiclePresets.count
        modelContext.insert(newPreset)

        do {
            try modelContext.save()
        } catch {
            BBLogger.error(.app, "ClimatePresetsSection: Failed to create preset: \(error)")
        }
    }

    private func selectPreset(_ preset: ClimatePreset) {
        for other in vehiclePresets {
            other.isSelected = false
        }
        preset.isSelected = true

        do {
            try modelContext.save()
        } catch {
            BBLogger.error(.app, "ClimatePresetsSection: Failed to select preset: \(error)")
        }
    }
}

struct ClimateScenesView: View {
    let vehicle: BBVehicle
    @Query(sort: \ClimatePreset.sortOrder) private var presets: [ClimatePreset]

    var body: some View {
        DSList {
            ClimatePresetsSection(bbVehicle: vehicle, vehiclePresets: presets.filter { $0.vehicle?.id == vehicle.id })
            Section("出发计划") {
                NavigationLink { EngineReservationView(vehicle: vehicle) } label: {
                    Label("预约启动与空调", systemImage: "clock.badge.checkmark")
                }
            }
        }
        #if DEBUG
        .onAppear {
            if ProcessInfo.processInfo.arguments.contains("-CheckClimateScenes") {
                NSLog("[Scenes] opened, templates=%d saved=%d", KiaClimateScene.allCases.count,
                      presets.filter { $0.vehicle?.id == vehicle.id }.count)
            }
        }
        #endif
        .navigationTitle("智能场景")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct SceneLaunch: Identifiable {
    let id = UUID()
    let name: String
    let options: ClimateOptions
    let vehicleID: UUID

    init(_ scene: KiaClimateScene, vehicle: BBVehicle) {
        name = scene.rawValue
        vehicleID = vehicle.id
        options = scene.options(rearHeating: vehicle.cabinFeatureNames?.contains(KiaCabinFeature.rearWindow.rawValue) == true)
    }

    init(_ preset: ClimatePreset, vehicle: BBVehicle) {
        name = preset.name
        vehicleID = vehicle.id
        options = preset.climateOptions
    }
}

struct SceneConfirmation: ViewModifier {
    let vehicle: BBVehicle
    @Binding var pending: SceneLaunch?
    @Environment(\.modelContext) private var context
    @State private var busy = false
    @State private var needsPIN = false
    @State private var failure: String?

    func body(content: Content) -> some View {
        content
            .disabled(busy)
            .overlay { if busy { ProgressView().padding().glassEffect() } }
            .alert("确认远程启动发动机？", isPresented: Binding(
                get: { pending != nil }, set: { if !$0 { pending = nil } }
            ), presenting: pending) { scene in
                Button("取消", role: .cancel) {}
                Button("启动") { launch(scene) }
            } message: { scene in
                Text("\(vehicle.displayName) · \(scene.name)\n\(scene.options.kiaSceneSummary)\n请确认车辆在室外通风处，车内无人及宠物。")
            }
            .alert("场景未确认", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
                Button("好", role: .cancel) {}
            } message: { Text(failure ?? "") }
            .chinaPINPrompt($needsPIN, vehicle: vehicle)
    }

    private func launch(_ scene: SceneLaunch) {
        guard !busy, vehicle.id == scene.vehicleID, let account = vehicle.account else { return }
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do {
                try await account.startClimate(vehicle, options: scene.options, modelContext: context, presetName: scene.name)
            } catch is CancellationError { return }
            catch let error as APIError where error.requiresChinaPINSetup { needsPIN = true }
            catch { failure = error.localizedDescription }
        }
    }
}

struct SceneRunSection: View {
    let vehicle: BBVehicle
    let preset: ClimatePreset
    @State private var pending: SceneLaunch?
    var body: some View {
        Section {
            Button { pending = SceneLaunch(preset, vehicle: vehicle) } label: {
                Label("启动此场景", systemImage: "power")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .modifier(SceneConfirmation(vehicle: vehicle, pending: $pending))
        } footer: {
            Text(preset.climateOptions.kiaSceneSummary)
        }
    }
}
