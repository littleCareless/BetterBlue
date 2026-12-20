import BetterBlueKit
import SwiftUI

/// Home layout is local to this vehicle. Hiding a shortcut never deletes a saved scene.
struct HomeClimateScenes: View {
    let vehicle: BBVehicle
    let presets: [ClimatePreset]
    @Binding var managing: Bool
    @AppStorage private var order: String
    @AppStorage private var hidden: String
    @State private var pending: SceneLaunch?
    @State private var editor: Item?
    @State private var temporary = false

    init(vehicle: BBVehicle, presets: [ClimatePreset], managing: Binding<Bool>) {
        self.vehicle = vehicle
        self.presets = presets
        _managing = managing
        let key = "home.scenes." + vehicle.id.uuidString
        _order = AppStorage(wrappedValue: "", key + ".order")
        _hidden = AppStorage(wrappedValue: "", key + ".hidden")
    }

    private struct Item: Identifiable {
        let id: String
        let icon: String
        let launch: SceneLaunch
        let preset: ClimatePreset?
    }

    private var items: [Item] {
        var saved = presets.sorted { $0.sortOrder < $1.sortOrder }
        var result = [Item]()
        for template in [KiaClimateScene.cool, .heat, .comfort, .frost] {
            let match = saved.firstIndex { $0.name == template.rawValue }.map { saved.remove(at: $0) }
            let launch = match.map { SceneLaunch($0, vehicle: vehicle) } ?? SceneLaunch(template, vehicle: vehicle)
            result.append(Item(id: template.rawValue, icon: match?.iconName ?? template.symbol, launch: launch, preset: match))
        }
        for preset in saved {
            result.append(Item(id: preset.id.uuidString, icon: preset.iconName,
                               launch: SceneLaunch(preset, vehicle: vehicle), preset: preset))
        }
        let keys = order.components(separatedBy: ",")
        let removed = Set(hidden.components(separatedBy: ","))
        return result.filter { !removed.contains($0.id) }.sorted {
            (keys.firstIndex(of: $0.id) ?? Int.max) < (keys.firstIndex(of: $1.id) ?? Int.max)
        }
    }

    var body: some View {
        let visible = items
        DSCard(padding: DSSpacing.md) {
            VStack(spacing: 10) {
                HStack {
                    Text("智能场景").font(.headline)
                    Spacer()
                    Button("仅本次使用") { temporary = true }
                    Button("管理") { managing = true }
                }
                .font(.subheadline)
                .buttonStyle(.borderless)
                if visible.isEmpty {
                    Button("恢复首页场景") { hidden = ""; order = "" }
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(visible) { item in
                                tile(item)
                                    .containerRelativeFrame(.horizontal, count: 4, spacing: 6)
                                    .contextMenu {
                                        Button("编辑场景", systemImage: "slider.horizontal.3") { editor = item }
                                        Button("仅本次调整", systemImage: "clock") {
                                            editor = Item(id: item.id, icon: item.icon, launch: item.launch, preset: nil)
                                        }
                                        Button("向前移", systemImage: "arrow.left") { move(item, -1) }
                                            .disabled(item.id == visible.first?.id)
                                        Button("向后移", systemImage: "arrow.right") { move(item, 1) }
                                            .disabled(item.id == visible.last?.id)
                                        Button("从首页移除", systemImage: "minus.circle", role: .destructive) {
                                            hidden = hidden.isEmpty ? item.id : hidden + "," + item.id
                                        }
                                    }
                            }
                        }.scrollTargetLayout()
                    }
                    .scrollTargetBehavior(.viewAligned)
                }
            }
        }
        .modifier(SceneConfirmation(vehicle: vehicle, pending: $pending))
        .sheet(isPresented: $temporary) { ClimateSettingsSheet(vehicle: vehicle) }
        .sheet(item: $editor) { item in
            ClimateSettingsSheet(vehicle: vehicle, initial: item.launch.options,
                                 preset: item.preset, suggestedName: item.launch.name, icon: item.icon)
        }
        .sheet(isPresented: $managing) {
            NavigationStack {
                ClimateScenesView(vehicle: vehicle)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) { Button("完成") { managing = false } }
                        ToolbarItem(placement: .topBarTrailing) {
                            Menu("首页布局", systemImage: "ellipsis") {
                                Button("恢复首页场景与排序") { hidden = ""; order = "" }
                            }
                        }
                    }
            }
        }
    }

    private func move(_ item: Item, _ offset: Int) {
        var ids = items.map(\.id)
        guard let index = ids.firstIndex(of: item.id), ids.indices.contains(index + offset) else { return }
        ids.swapAt(index, index + offset)
        order = ids.joined(separator: ",")
    }

    private func tile(_ item: Item) -> some View {
        let launch = item.launch
        let options = launch.options
        let tint: Color = options.kiaExtreme == .high ? .orange : DSColor.accent
        return Button { pending = launch } label: {
            VStack(spacing: 4) {
                Image(systemName: item.icon)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(tint)
                    .frame(width: 42, height: 42)
                    .glassEffect(.regular.tint(tint.opacity(0.10)), in: .circle)
                Text(launch.name == "Default" ? "默认场景" : launch.name)
                    .font(.subheadline.weight(.medium))
                Text(options.climate ? options.kiaSceneLevel.displayText : "仅发动机")
                Text("\(options.duration) 分钟")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(launch.name)，\(options.kiaSceneSummary)")
        .accessibilityHint("确认后远程启动发动机")
    }
}
