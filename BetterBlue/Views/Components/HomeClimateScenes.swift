import BetterBlueKit
import SwiftUI

extension BBVehicle {
    /// The local simulator can exercise the same scene UI without enabling
    /// any China Kia API or changing capabilities for other live accounts.
    var showsClimateScenes: Bool { isChinaKia || account?.brandEnum == .fake }

    /// A missing live profile is distinct from the simulator's known limitation.
    var sceneRearHeating: Bool? {
        if account?.brandEnum == .fake { return false }
        return cabinFeatureNames?.contains(KiaCabinFeature.rearWindow.rawValue)
    }
}

/// A saved scene with a template's name occupies that template's existing
/// home slot. Its own UUID and default selection stay on the saved record.
struct ClimateSceneChoice: Identifiable {
    let id: String
    let title: String
    let icon: String
    let launch: SceneLaunch
    private(set) var preset: ClimatePreset?

    var oneTime: Self {
        var copy = self
        copy.preset = nil
        return copy
    }

    static func resolve(vehicle: BBVehicle, presets: [ClimatePreset], rearHeating: Bool) -> [Self] {
        var saved = presets.filter { $0.vehicle?.id == vehicle.id }.sorted {
            if $0.sortOrder != $1.sortOrder { return $0.sortOrder < $1.sortOrder }
            return $0.id.uuidString < $1.id.uuidString
        }
        var result = [Self]()
        var titles = Set<String>()
        func append(id: String, icon: String, launch: SceneLaunch, preset: ClimatePreset?) {
            // Imported duplicates and "Default" / "默认场景" must stay selectable
            // without renaming records or changing their identifiers.
            let name = launch.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let base = name == "Default" ? "默认场景" : name
            var title = base
            var number = 2
            while !titles.insert(title).inserted {
                title = "\(base)（\(number)）"
                number += 1
            }
            result.append(Self(id: id, title: title, icon: icon, launch: launch, preset: preset))
        }
        for template in [KiaClimateScene.cool, .heat, .comfort, .frost] {
            let match = saved.firstIndex { $0.name == template.rawValue }.map { saved.remove(at: $0) }
            let launch = match.map { SceneLaunch($0, vehicle: vehicle) }
                ?? SceneLaunch(template, vehicle: vehicle, rearHeating: rearHeating)
            append(id: template.rawValue, icon: match?.iconName ?? template.symbol, launch: launch, preset: match)
        }
        for preset in saved {
            append(id: preset.id.uuidString, icon: preset.iconName,
                   launch: SceneLaunch(preset, vehicle: vehicle), preset: preset)
        }
        return result
    }
}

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
    @Environment(\.dynamicTypeSize) private var typeSize

    init(vehicle: BBVehicle, presets: [ClimatePreset], managing: Binding<Bool>) {
        self.vehicle = vehicle
        self.presets = presets
        _managing = managing
        let key = "home.scenes." + vehicle.id.uuidString
        _order = AppStorage(wrappedValue: "", key + ".order")
        _hidden = AppStorage(wrappedValue: "", key + ".hidden")
    }

    private typealias Item = ClimateSceneChoice

    private var hiddenIDs: Set<String> { Set(hidden.split(separator: ",").map(String.init)) }

    private var orderedItems: [Item] {
        let result = ClimateSceneChoice.resolve(vehicle: vehicle, presets: presets,
                                               rearHeating: vehicle.sceneRearHeating == true)
        let keys = order.components(separatedBy: ",")
        return result.sorted {
            (keys.firstIndex(of: $0.id) ?? Int.max) < (keys.firstIndex(of: $1.id) ?? Int.max)
        }
    }

    var body: some View {
        let all = orderedItems
        let removed = hiddenIDs
        let visible = all.filter { !removed.contains($0.id) }
        let recoverable = all.filter { removed.contains($0.id) }
        DSCard(padding: 0) {
            VStack(alignment: .leading, spacing: DSSpacing.xs) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: DSSpacing.sm) {
                        heading.fixedSize()
                        Spacer(minLength: 0)
                        actions(recoverable).fixedSize()
                    }
                    HStack(spacing: DSSpacing.xs) {
                        heading.fixedSize()
                        Spacer(minLength: 0)
                        actions(recoverable).labelStyle(.titleOnly).fixedSize()
                    }
                    VStack(alignment: .leading, spacing: DSSpacing.xxs) {
                        ViewThatFits(in: .horizontal) {
                            heading.fixedSize()
                            Text("空调\n快捷控制")
                                .dsText(DSTypography.headline)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityLabel("空调快捷控制")
                                .accessibilityAddTraits(.isHeader)
                        }
                        ViewThatFits(in: .horizontal) {
                            actions(recoverable).fixedSize()
                            actions(recoverable, stacked: true)
                        }
                        .labelStyle(.titleOnly)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                if visible.isEmpty {
                    Button { hidden = "" } label: {
                        Label("恢复首页场景", systemImage: "arrow.counterclockwise")
                            .dsText(.subheadline.weight(.medium), color: DSColor.accent)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(DSPressStyle())
                    .accessibilityHint("显示全部隐藏场景，保留原有排序")
                } else {
                    if typeSize >= .xxLarge {
                        // The four built-ins remain grouped when a single line is too tight.
                        let columns = Array(repeating: GridItem(.flexible(), spacing: DSSpacing.xs),
                                            count: typeSize >= .accessibility3 ? 1 : 2)
                        LazyVGrid(columns: columns, spacing: DSSpacing.md) {
                            ForEach(visible) { item in
                                sceneButton(item, in: visible)
                            }
                        }
                    } else if visible.count <= 4 {
                        // Avoid a nested pan recognizer and scroll-relative sizing
                        // when every tile is already visible on the home page.
                        HStack(alignment: .top, spacing: DSSpacing.xs) {
                            ForEach(visible) { item in
                                sceneButton(item, in: visible)
                            }
                        }
                    } else {
                        ScrollView(.horizontal) {
                            HStack(alignment: .top, spacing: DSSpacing.xs) {
                                ForEach(visible) { item in
                                    sceneButton(item, in: visible)
                                        .containerRelativeFrame(.horizontal, count: 4, span: 1,
                                                                spacing: DSSpacing.xs)
                                }
                            }
                            .scrollTargetLayout()
                        }
                        .scrollIndicatorsFlash(onAppear: true)
                        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                        .scrollTargetBehavior(.viewAligned)
                    }
                    if vehicle.isChinaKia {
                        Text("轻点后需确认启动，长按可调整或排序")
                            .dsText(.caption, color: DSColor.textSecondary)
                            .padding(.top, DSSpacing.xxs)
                    }
                }
            }
            .padding(.horizontal, DSSpacing.md)
            .padding(.top, DSSpacing.xs)
            .padding(.bottom, DSSpacing.md)
        }
        .sensoryFeedback(.selection, trigger: order)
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
                                restoreActions(recoverable)
                                Button("恢复首页场景与排序") { restoreLayout() }
                            }
                        }
                    }
            }
        }
    }

    private var heading: some View {
        Text("空调快捷控制")
            .dsText(DSTypography.headline)
            .accessibilityAddTraits(.isHeader)
    }

    private func actions(_ recoverable: [Item], stacked: Bool = false) -> some View {
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: DSSpacing.xxs))
            : AnyLayout(HStackLayout(spacing: DSSpacing.sm))
        return layout {
            Button { temporary = true } label: {
                Label("仅本次使用", systemImage: "slider.horizontal.3")
                    .dsText(.footnote.weight(.medium), color: DSColor.accent)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityHint(vehicle.isChinaKia ? "设置本次远程启动参数" : "设置本次模拟启动参数")
            if !recoverable.isEmpty {
                Menu {
                    restoreActions(recoverable)
                } label: {
                    Text("找回 \(recoverable.count)")
                        .dsText(.footnote.weight(.medium), color: DSColor.accent)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("找回隐藏场景，共 \(recoverable.count) 项")
                .accessibilityHint("选择要恢复到首页的场景，保留原有排序")
            }
            Button { managing = true } label: {
                Text("管理")
                    .dsText(.footnote.weight(.medium), color: DSColor.textSecondary)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("管理智能场景")
        }
        .buttonStyle(DSPressStyle())
    }

    private func sceneButton(_ item: Item, in visible: [Item]) -> some View {
        tile(item)
            .contextMenu { sceneActions(item, in: visible) }
            .accessibilityActions { sceneActions(item, in: visible) }
    }

    @ViewBuilder
    private func sceneActions(_ item: Item, in visible: [Item]) -> some View {
        Button("编辑场景", systemImage: "slider.horizontal.3") { editor = item }
        Button("仅本次调整", systemImage: "clock") { editor = item.oneTime }
        if item.id != visible.first?.id {
            Button("向前移", systemImage: "arrow.left") { move(item, -1) }
        }
        if item.id != visible.last?.id {
            Button("向后移", systemImage: "arrow.right") { move(item, 1) }
        }
        Button("从首页隐藏", systemImage: "minus.circle") {
            guard !hiddenIDs.contains(item.id) else { return }
            hidden = hidden.isEmpty ? item.id : hidden + "," + item.id
        }
    }

    @ViewBuilder
    private func restoreActions(_ recoverable: [Item]) -> some View {
        if !recoverable.isEmpty {
            Section("恢复到首页") {
                ForEach(recoverable) { item in
                    Button(item.title, systemImage: item.icon) {
                        hidden = hidden.split(separator: ",").filter { $0 != item.id }.joined(separator: ",")
                    }
                }
            }
        }
    }

    private func restoreLayout() {
        hidden = ""
        order = ""
    }

    private func move(_ item: Item, _ offset: Int) {
        // Swap visible neighbours without shifting a hidden scene's saved slot.
        var ids = orderedItems.map(\.id)
        let removed = hiddenIDs
        let visible = ids.indices.filter { !removed.contains(ids[$0]) }
        guard let index = visible.firstIndex(where: { ids[$0] == item.id }),
              visible.indices.contains(index + offset) else { return }
        ids.swapAt(visible[index], visible[index + offset])
        order = ids.joined(separator: ",")
    }

    private func tile(_ item: Item) -> some View {
        let launch = item.launch
        let options = launch.options
        let name = item.title
        let tint: Color = !options.climate ? DSColor.textSecondary
            : (options.kiaExtreme == .high ? DSColor.climateHeat : DSColor.accent)
        let target = switch options.kiaExtreme {
        case .low: "最低温"
        case .high: "最高温"
        case nil: options.kiaSceneLevel.displayText
        }
        return Button {
            if vehicle.isChinaKia {
                pending = launch
            } else {
                // Retain the simulator's tap-to-adjust flow, including Low / High.
                editor = item.oneTime
            }
        } label: {
            VStack(spacing: DSSpacing.xxs) {
                Image(systemName: item.icon)
                    .dsText(.system(size: typeSize.isAccessibilitySize ? 26 : 20, weight: .medium), color: tint)
                    .frame(width: typeSize.isAccessibilitySize ? 60 : 48, height: typeSize.isAccessibilitySize ? 60 : 48)
                    .background(tint.opacity(0.09), in: Circle())
                    .padding(.bottom, DSSpacing.xxs)
                Text(name)
                    .dsText(.subheadline.weight(.medium))
                    .lineLimit(typeSize.isAccessibilitySize ? nil : (name.count <= 4 ? 1 : 2))
                    .minimumScaleFactor(0.8)
                Text(options.climate ? target : "仅发动机")
                    .dsText(.caption.weight(.semibold), color: tint)
                Text("\(options.duration) 分钟")
                    .dsText(.caption.monospacedDigit(), color: DSColor.textSecondary)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(DSPressStyle())
        .accessibilityLabel("\(name)，\(options.kiaSceneSummary)")
        .accessibilityHint(vehicle.isChinaKia ? "打开远程启动确认框，上下轻扫可调整或排序" : "打开本次模拟启动设置，上下轻扫可调整或排序")
    }
}
