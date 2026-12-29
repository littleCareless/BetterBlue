//
//  ClimatePresetsSection.swift
//  BetterBlue
//
//  Created by Mark Schmidt on 9/8/25.
//

import BetterBlueKit
import SwiftData
import SwiftUI

/// Complete one synchronous edit. Only discard the edit started here if
/// saving fails, never a pending change from another screen.
@MainActor
enum ClimatePresetEdit {
    static func save(in context: ModelContext, _ edit: () -> Void) throws {
        if context.hasChanges { try context.save() }
        edit()
        do {
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }

    static func select(_ preset: ClimatePreset, among presets: [ClimatePreset], in context: ModelContext) throws {
        guard presets.contains(where: { $0 === preset }) else { return }
        try save(in: context) {
            for item in presets { item.isSelected = item === preset }
        }
    }

    static func remove(_ preset: ClimatePreset, from presets: [ClimatePreset], in context: ModelContext) throws {
        guard presets.count > 1, presets.contains(where: { $0 === preset }) else { return }
        try save(in: context) {
            if preset.isSelected {
                presets.first { $0 !== preset }?.isSelected = true
            }
            context.delete(preset)
        }
    }
}

struct ClimatePresetsSection: View {
    let bbVehicle: BBVehicle
    let vehiclePresets: [ClimatePreset]
    @Environment(\.modelContext) private var modelContext
    @State private var deletion: UUID?
    @State private var saveFailure: String?

    var body: some View {
        if bbVehicle.showsClimateScenes || !vehiclePresets.isEmpty {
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
                                .foregroundStyle(preset.isSelected ? DSColor.accent : DSColor.textSecondary)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(DSPressStyle())
                        .accessibilityLabel("将\(preset.name)设为默认")
                        .accessibilityAddTraits(preset.isSelected ? .isSelected : [])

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
                                    Text(preset.name == "Default" ? "默认场景" : preset.name)
                                        .dsText(.subheadline.weight(.medium))
                                    if bbVehicle.showsClimateScenes {
                                        Text(SceneLaunch(preset, vehicle: bbVehicle).options.kiaSceneSummary)
                                            .dsText(DSTypography.label, color: DSColor.textSecondary)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }

                                Spacer()
                            }
                            .contentShape(Rectangle())
                        }
                    }
                }
                .onMove(perform: movePresets)
                .onDelete { offsets in
                    guard let index = offsets.first, vehiclePresets.indices.contains(index) else { return }
                    deletion = vehiclePresets[index].id
                }
                .deleteDisabled(vehiclePresets.count <= 1)
            } header: {
                HStack {
                    Text(bbVehicle.showsClimateScenes ? "智能场景" : "空调预设")
                    Spacer()
                    Menu {
                        if bbVehicle.showsClimateScenes {
                            ForEach(KiaClimateScene.allCases, id: \.self) { scene in
                                Button { createNewPreset(scene) } label: {
                                    Label(scene.rawValue, systemImage: scene.symbol)
                                }
                            }
                        }
                        Button { createNewPreset() } label: { Label("自定义", systemImage: "slider.horizontal.3") }
                    } label: {
                        Label(bbVehicle.showsClimateScenes ? "添加场景" : "添加预设", systemImage: "plus")
                    }
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(DSColor.accent)
                    .frame(minHeight: 44)
                }
            } footer: {
                if bbVehicle.showsClimateScenes {
                    Text("勾选默认场景，轻点名称编辑，按住拖动排序。保存或切换场景不会启动车辆。")
                    if bbVehicle.account?.brandEnum == .fake {
                        Text(SimulatedClimate.notice)
                    }
                }
            }
            .confirmationDialog("删除保存的设置？", isPresented: Binding(
                get: { deletion != nil }, set: { if !$0 { deletion = nil } }
            ), titleVisibility: .visible, presenting: deletion) { id in
                Button("删除", role: .destructive) {
                    guard let index = vehiclePresets.firstIndex(where: { $0.id == id }) else { return }
                    deletePresets(offsets: IndexSet(integer: index))
                }
                Button("取消", role: .cancel) {}
            } message: { id in
                if let preset = vehiclePresets.first(where: { $0.id == id }) {
                    Text("将删除「\(preset.name)」的本地设置。")
                }
            }
            .alert("设置未保存", isPresented: Binding(
                get: { saveFailure != nil }, set: { if !$0 { saveFailure = nil } }
            )) {
                Button("好", role: .cancel) {}
            } message: { Text(saveFailure ?? "") }
        }
    }

    private func movePresets(from source: IndexSet, to destination: Int) {
        var presets = Array(vehiclePresets)
        presets.move(fromOffsets: source, toOffset: destination)

        do {
            try ClimatePresetEdit.save(in: modelContext) {
                for (index, preset) in presets.enumerated() { preset.sortOrder = index }
            }
        } catch {
            saveFailure = "未能更新排序，请重试。"
            BBLogger.error(.app, "ClimatePresetsSection: Failed to update preset order: \(error)")
        }
    }

    private func deletePresets(offsets: IndexSet) {
        guard let index = offsets.first, vehiclePresets.indices.contains(index) else { return }
        do {
            try ClimatePresetEdit.remove(vehiclePresets[index], from: vehiclePresets, in: modelContext)
        } catch {
            saveFailure = "未能删除设置，请重试。"
            BBLogger.error(.app, "ClimatePresetsSection: Failed to delete preset: \(error)")
        }
    }

    private func createNewPreset(_ scene: KiaClimateScene? = nil) {
        let existing = Set(vehiclePresets.map(\.name))
        let base = scene?.rawValue ?? "自定义"
        var name = base
        var number = 2
        while existing.contains(name) {
            name = "\(base) \(number)"
            number += 1
        }
        let newPreset = ClimatePreset(
            name: name,
            iconName: scene?.symbol ?? "fan.fill",
            climateOptions: scene?.options(rearHeating: bbVehicle.sceneRearHeating == true)
                ?? ClimateOptions(preferredUnits: bbVehicle.showsClimateScenes ? .celsius : AppSettings.shared.preferredTemperatureUnit),
            isSelected: vehiclePresets.isEmpty,
            vehicle: bbVehicle
        )
        newPreset.sortOrder = (vehiclePresets.map(\.sortOrder).max() ?? -1) + 1
        modelContext.insert(newPreset)

        do {
            try modelContext.save()
        } catch {
            modelContext.delete(newPreset)
            saveFailure = "未能添加设置，请重试。"
            BBLogger.error(.app, "ClimatePresetsSection: Failed to create preset: \(error)")
        }
    }

    private func selectPreset(_ preset: ClimatePreset) {
        do {
            try ClimatePresetEdit.select(preset, among: vehiclePresets, in: modelContext)
        } catch {
            saveFailure = "未能更改默认设置，请重试。"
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

struct SceneLaunch {
    let name: String
    let options: ClimateOptions
    let vehicleID: UUID

    init(_ scene: KiaClimateScene, vehicle: BBVehicle, rearHeating: Bool) {
        name = scene.rawValue
        vehicleID = vehicle.id
        options = scene.options(rearHeating: rearHeating)
    }

    init(_ preset: ClimatePreset, vehicle: BBVehicle) {
        name = preset.name
        vehicleID = vehicle.id
        options = vehicle.account?.brandEnum == .fake ? SimulatedClimate.options(preset.climateOptions) : preset.climateOptions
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
            .opacity(busy ? 0 : 1)
            .overlay {
                if busy {
                    ProgressView("正在提交启动指令…")
                        .padding()
                        .dsGlass(.regular, in: .rounded(DSRadius.card))
                }
            }
            .alert("确认远程启动发动机？", isPresented: Binding(
                get: { pending != nil }, set: { if !$0 { pending = nil } }
            ), presenting: pending) { scene in
                Button("取消", role: .cancel) {}
                Button("确认启动发动机") { launch(scene) }
            } message: { scene in
                Text("\(vehicle.displayName) · \(scene.name)\n\(scene.options.kiaSceneSummary)\n请确认车辆在室外通风处，车内无人及宠物。")
            }
            .alert("场景未确认", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
                Button("好", role: .cancel) {}
            } message: { Text(failure ?? "") }
            .chinaPINPrompt($needsPIN, vehicle: vehicle)
    }

    private func launch(_ scene: SceneLaunch) {
        guard !busy, vehicle.isLive, vehicle.id == scene.vehicleID, vehicle.isChinaKia,
              let account = vehicle.account, account.id == vehicle.accountId else { return }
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
                Label("用此场景启动发动机", systemImage: "power")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .modifier(SceneConfirmation(vehicle: vehicle, pending: $pending))
        } footer: {
            Text("确认后将使用已保存的参数远程启动发动机。")
        }
    }
}
