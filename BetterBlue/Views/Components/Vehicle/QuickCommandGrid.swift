//
//  QuickCommandGrid.swift
//  BetterBlue
//
//  Six reorderable slots expose nine explicit actions. The first four also appear on the home page.
//

import BetterBlueKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct VehicleQuickCommand: Identifiable, Equatable {
    let id: String
    let title: String
    var systemImage: String

    enum Tone { case action, inactive, active, secure, attention, unknown }
    var tone: Tone = .action
    var reading: String?

    static let actions: [Self] = [
        .init(id: "startEngine", title: "启动引擎", systemImage: "power"),
        .init(id: "stopEngine", title: "关闭引擎", systemImage: "engine.combustion"),
        .init(id: "unlock", title: "车门解锁", systemImage: "lock.open"),
        .init(id: "lock", title: "车门上锁", systemImage: "lock"),
        .init(id: "hornLight", title: "闪灯鸣笛", systemImage: "light.beacon.max"),
        .init(id: "flash", title: "闪灯", systemImage: "headlight.high.beam"),
        .init(id: "winOpen", title: "打开车窗", systemImage: "arrow.down.square"),
        .init(id: "winClose", title: "关闭车窗", systemImage: "arrow.up.square"),
        .init(id: "trunk", title: "解锁后备箱", systemImage: "car.side.rear.open"),
    ]

    static func slotID(_ action: String) -> String {
        switch action {
        case "startEngine", "stopEngine": "engine"
        case "lock", "unlock": "doors"
        case "winOpen", "winClose": "windows"
        default: action
        }
    }

    static let catalog: [Self] = [
        .init(id: "engine", title: "引擎", systemImage: "power"),
        .init(id: "doors", title: "车门锁", systemImage: "lock"),
        .init(id: "windows", title: "车窗", systemImage: "car.window.right"),
    ] + actions.filter { slotID($0.id) == $0.id }

    static func controls(locked: Bool?, engine: Bool?, windows: Bool?, trunk: Bool?) -> [Self] {
        catalog.map { item in
            var control = item
            switch item.id {
            case "engine":
                control.reading = engine.map { $0 ? "引擎运行中" : "引擎已关闭" } ?? "引擎未知"
                control.systemImage = engine == true ? "engine.combustion.fill" : "power"
                control.tone = engine.map { $0 ? .active : .inactive } ?? .unknown
            case "doors":
                control.reading = locked.map { $0 ? "车门已锁" : "车门未锁" } ?? "锁态未知"
                control.systemImage = locked.map { $0 ? "lock" : "lock.open" } ?? "lock.circle.dotted"
                control.tone = locked.map { $0 ? .secure : .attention } ?? .unknown
            case "windows", "trunk":
                let isWindow = item.id == "windows"
                let opened = isWindow ? windows : trunk
                control.reading = (isWindow ? "车窗" : "后备箱") + (opened.map { $0 ? "未关" : "已关" } ?? "未知")
                control.tone = opened.map { $0 ? .attention : .inactive } ?? .unknown
            default: break
            }
            return control
        }
    }

    var requiresCaution: Bool {
        ["startEngine", "unlock", "winOpen", "trunk", "hornLight"].contains(id)
    }

    var choices: [Self] {
        let actions = Self.actions.filter { Self.slotID($0.id) == id }
        let reverse = (id == "engine" && tone == .active) || (id == "doors" && tone == .attention) || (id == "windows" && tone == .attention)
        return reverse ? Array(actions.reversed()) : actions
    }
}

@MainActor @Observable
final class WidgetControlRoute {
    static let shared = WidgetControlRoute()
    struct Request: Equatable {
        let vin: String
        let vehicleID: UUID
        let accountID: UUID
        let command: String
        let nonce = UUID()
        let deadline = ContinuousClock.now.advanced(by: .seconds(6))
    }
    var pending: Request?
}

extension EnvironmentValues {
    @Entry var controlVehicleVIN = ""
    @Entry var controlVehicleID: UUID?
    @Entry var controlAccountID: UUID?
    @Entry var simulatedControls = false
}

enum QuickCommandSlots {
    static let changed = Notification.Name("K5QuickCommandSlotsChanged")

    /// Comparing this input is cheap while dragging the console. Decode the
    /// scoped profile only when the input changes, without fetching a profile.
    struct Source: Equatable {
        let vehicleID: UUID
        let accountID: UUID
        let vin: String
        private let scope: KiaVehicleProfileCache.Scope?
        private let snapshot: Data?

        @MainActor init(_ vehicle: BBVehicle) {
            vehicleID = vehicle.id
            accountID = vehicle.accountId
            vin = vehicle.vin
            scope = vehicle.isChinaKia && !vehicle.regId.isEmpty
                ? .init(account: vehicle.accountId, vin: vin, registration: vehicle.regId) : nil
            snapshot = scope != nil ? vehicle.chinaProfileSnapshot : nil
        }

        @MainActor func visibleSlots() -> [String] {
            let profile = scope.flatMap { KiaVehicleProfileCache.shared.lastKnown(for: $0, stored: snapshot) }
            return QuickCommandSlots.visible(QuickCommandSlots.load(vin: vin), profile: profile)
        }
    }

    // The quick button commands all four windows together. A partial-window
    // option must not be presented as full-window control. An absent profile
    // retains the existing layout and never confers additional permissions.
    static func visible(_ order: [String], profile: VehicleProfile?) -> [String] {
        guard let profile else { return order }
        let trunk = profile.vehicleOption["tmuInfo"]?.objectValue?["remoteServiceOption"]?.objectValue?["remoteTrunk"]
        return order.filter { id in
            switch id {
            case "windows": profile.supportsWindowOpenClose != false
            case "trunk": trunk?.stringValue != "0"
            default: true
            }
        }
    }

    static func widgetControls(_ slots: [String]) -> [GarageControl] {
        slots.prefix(rowSize).compactMap { id in
            guard let item = VehicleQuickCommand.catalog.first(where: { $0.id == id }) else { return nil }
            return GarageControl(id: id, title: item.title, icon: item.systemImage.replacingOccurrences(of: ".fill", with: ""))
        }
    }

    static let count = defaultIDs.count
    static let rowSize = 4

    static let defaultIDs = VehicleQuickCommand.catalog.map(\.id)

    private static func key(_ vin: String) -> String {
        "bb.quickCommandSlots.\(vin)"
    }

    // Keep the legacy order intact for rollback. The first occurrence of each pair wins.
    static func normalized(_ stored: [String]) -> [String] {
        var seen = Set<String>()
        return (stored.map(VehicleQuickCommand.slotID) + defaultIDs).filter {
            defaultIDs.contains($0) && seen.insert($0).inserted
        }
    }

    @MainActor static func load(vin: String) -> [String] {
        let defaults = AppPreferences.local
        return normalized(defaults.stringArray(forKey: key(vin) + ".groups")
                          ?? defaults.stringArray(forKey: key(vin)) ?? [])
    }

    // Keep hidden slots in place so a capability change never erases a
    // previously saved position. Only permute the visible subset.
    static func merging(_ edited: [String], into saved: [String]) -> [String]? {
        let visible = Set(edited)
        guard !edited.isEmpty, edited.count == visible.count, visible.isSubset(of: defaultIDs),
              saved.count == count, Set(saved) == Set(defaultIDs) else { return nil }
        var items = edited.makeIterator()
        return saved.map { visible.contains($0) ? (items.next() ?? $0) : $0 }
    }

    @MainActor static func save(_ slots: [String], vin: String) {
        guard let merged = merging(slots, into: load(vin: vin)) else { return }
        AppPreferences.local.set(merged, forKey: key(vin) + ".groups")
        NotificationCenter.default.post(name: changed, object: vin)
    }
}

/// Only the editor that started the drag may accept it, even across two rows.
private struct QuickCommandDrag: Codable, Transferable {
    let session: UUID
    let id: String

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(for: Self.self, contentType: .json).visibility(.ownProcess)
    }
}

/// A command cell shared by the homepage row, console row, and edit grid.
struct VehicleQuickCommandButton: View {
    let command: VehicleQuickCommand
    let index: Int
    let isEditing: Bool
    var diameter: CGFloat = 48
    var titleOpacity: Double = 1
    let onRun: (VehicleQuickCommand) -> Void
    @Binding var slots: [String]
    @Binding var editSession: UUID
    @Binding var selectedCommandID: String?

    var runningCommandID: String? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selectingAction = false
    @State private var isDropTarget = false
    @Environment(\.controlVehicleVIN) private var vehicleVIN
    @Environment(\.controlVehicleID) private var vehicleID
    @Environment(\.controlAccountID) private var accountID
    @Environment(\.scenePhase) private var phase
    @Environment(\.simulatedControls) private var simulated
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    private var isRunning: Bool { runningCommandID == command.id }

    private var label: String {
        if isEditing { return command.title }
        return isRunning ? "处理中…" : command.reading ?? command.title
    }

    private var accessibilityReading: String {
        if isEditing {
            let position = "第 \(index + 1) 位，共 \(slots.count) 位"
            return index < QuickCommandSlots.rowSize ? position + "，首页" : position
        }
        if isRunning { return "处理中" }
        guard let reading = command.reading else { return "" }
        return simulated ? "本地模拟，\(reading)" : "上次上报，\(reading)"
    }

    private var editHint: String {
        guard let selectedCommandID else { return "选中后再选另一项交换位置，也可上下轻扫选择移动操作" }
        if selectedCommandID == command.id { return "取消选择" }
        let source = VehicleQuickCommand.catalog.first { $0.id == selectedCommandID }
        return "与\(source?.title ?? "已选快捷键")交换位置"
    }

    private func announcePosition(of id: String, at index: Int) {
        guard UIAccessibility.isVoiceOverRunning,
              let item = VehicleQuickCommand.catalog.first(where: { $0.id == id }) else { return }
        UIAccessibility.post(notification: .announcement, argument: "\(item.title)已移至第 \(index + 1) 位")
    }

    private func move(_ id: String, to target: Int) {
        guard let source = slots.firstIndex(of: id), slots.indices.contains(target) else { return }
        selectedCommandID = nil
        guard source != target else { return }
        var reordered = slots
        let moved = reordered.remove(at: source)
        reordered.insert(moved, at: target)
        slots = reordered
        announcePosition(of: id, at: target)
    }

    private var tint: Color {
        if isRunning || (isEditing && selectedCommandID == command.id) { return DSColor.accent }
        if isEditing { return DSColor.textPrimary }
        switch command.tone {
        case .action: return DSColor.textPrimary
        case .unknown: return DSColor.textTertiary
        case .inactive: return DSColor.textPrimary
        case .active: return DSColor.accent
        case .secure: return DSColor.textPrimary
        case .attention: return DSColor.warning
        }
    }

    private var icon: some View {
        ZStack {
            if isRunning {
                ProgressView()
                    .progressViewStyle(.circular)
                    .tint(DSColor.accent)
            } else {
                Image(systemName: command.systemImage)
                    .font(.system(size: diameter * 0.38, weight: .regular))
                    .symbolVariant(.none)
                    .foregroundStyle(tint)
                    .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
            }
        }
        .dsGlassTextShadow()
        .frame(width: diameter, height: diameter)
        .background {
            let highlighted = isRunning || (isEditing && selectedCommandID == command.id)
            if reduceTransparency || contrast == .increased {
                Circle().fill(DSColor.surfaceElevated)
                    .overlay {
                        if highlighted { Circle().fill(DSColor.accentSoft) }
                    }
            } else {
                let fill = highlighted ? DSColor.accentSoft : DSColor.surfaceElevated
                Circle().fill(fill.opacity(0.74))
                    .dsGlass(.clear, interactive: true, in: .circle, fallbackFill: DSColor.surfaceElevated)
            }
        }
        .overlay {
            if isEditing && isDropTarget {
                Circle().strokeBorder(DSColor.accent, lineWidth: 3)
                    .allowsHitTesting(false)
            } else if isRunning || (isEditing && selectedCommandID == command.id) || contrast == .increased {
                Circle().strokeBorder(tint.opacity(0.8), lineWidth: 1.5)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if !isEditing && !isRunning && command.tone == .unknown {
                Image(systemName: "questionmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(DSColor.textSecondary)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    var body: some View {
        Group {
            if isEditing {
                let payload = QuickCommandDrag(session: editSession, id: command.id)
                Button {
                    if let selectedCommandID, let source = slots.firstIndex(of: selectedCommandID),
                       let destination = slots.firstIndex(of: command.id) {
                        if source != destination {
                            slots.swapAt(source, destination)
                            announcePosition(of: selectedCommandID, at: destination)
                        }
                        self.selectedCommandID = nil
                    } else {
                        selectedCommandID = command.id
                    }
                } label: {
                    VStack(spacing: DSSpacing.xs) {
                        icon.overlay(alignment: .topTrailing) {
                            if selectedCommandID == command.id {
                                Image(systemName: "checkmark.circle.fill")
                                    .symbolRenderingMode(.palette)
                                    .foregroundStyle(.white, DSColor.accent)
                                    .font(.title3)
                            }
                        }
                        title
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(DSPressStyle(scale: 0.94))
                .accessibilityAddTraits(selectedCommandID == command.id ? .isSelected : [])
                .accessibilityHint(editHint)
                .accessibilityActions {
                    if index > 0 { Button("向前移") { move(command.id, to: index - 1) } }
                    if index + 1 < slots.count { Button("向后移") { move(command.id, to: index + 1) } }
                }
                .draggable(payload) {
                    icon.clipShape(Circle())
                }
                // Hover only marks the destination. A cancelled drag must never
                // change the draft that a later tap on Done will save.
                .dropDestination(for: QuickCommandDrag.self) { items, _ in
                    guard items.count == 1, let item = items.first, item.session == editSession,
                          slots.contains(item.id),
                          let target = slots.firstIndex(of: command.id) else { return false }
                    move(item.id, to: target)
                    return true
                } isTargeted: { isDropTarget = $0 }
            } else {
                Button {
                    selectingAction = true
                } label: {
                    VStack(spacing: DSSpacing.xs) {
                        icon
                        if titleOpacity > 0 {
                            title.opacity(titleOpacity)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(DSPressStyle(scale: 0.94))
                .accessibilityHint(simulated ? "选择操作，只更新模拟车辆" : "选择并确认远程操作")
                // New readings can reverse the two actions. Never change the
                // choices under a finger while confirmation is presented.
                .onChange(of: command) { _, _ in selectingAction = false }
                .onChange(of: accountID) { selectingAction = false }
                .onChange(of: phase) { if phase == .background { selectingAction = false } }
                .task(id: WidgetControlRoute.shared.pending) {
                    guard let request = WidgetControlRoute.shared.pending,
                          request.vin == vehicleVIN, request.command == command.id,
                          request.vehicleID == vehicleID, request.accountID == accountID else { return }
                    try? await Task.sleep(for: .milliseconds(300))
                    guard !Task.isCancelled, WidgetControlRoute.shared.pending == request else { return }
                    WidgetControlRoute.shared.pending = nil
                    if phase == .active, request.deadline > .now, runningCommandID == nil { selectingAction = true }
                }
                .confirmationDialog(simulated ? "本地模拟 · \(label)" : (command.reading.map { "上次上报 · \($0)" } ?? "确认\(command.title)？"), isPresented: $selectingAction, titleVisibility: .visible) {
                    ForEach(command.choices) { action in
                        Button(action.title, role: action.requiresCaution ? .destructive : nil) { onRun(action) }
                    }
                    Button("取消", role: .cancel) {}
                } message: {
                    if simulated {
                        Text("只更新模拟车辆，不向实车发送指令。")
                    } else if command.id == "engine" {
                        Text("启动将按空调预设远程点火。请确认车辆在室外通风处，车内无人及宠物。")
                    } else if command.id == "doors" {
                        Text("上报状态可能有延迟，解锁前请确认车辆在视线内。")
                    } else if command.id == "hornLight" {
                        Text("车辆将闪灯并鸣笛，请留意周围环境。")
                    } else if command.id == "trunk" {
                        Text("将远程解锁后备箱，请确认车辆周围安全。")
                    } else if command.id == "windows" {
                        Text("将远程操作车窗，请确认车窗附近无人或物品遮挡。")
                    }
                }
                .opacity(runningCommandID != nil && !isRunning ? 0.45 : 1)
                .disabled(runningCommandID != nil)
            }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.24), value: slots)
        .accessibilityLabel(command.title)
        .accessibilityValue(accessibilityReading)
    }

    private var title: some View {
        Text(label)
            .font(.caption.weight(.medium))
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .foregroundStyle(tint)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }
}

/// One row, with at most four stable column positions.
struct QuickCommandGrid: View {
    let slots: [String]
    let startIndex: Int
    let palette: [VehicleQuickCommand]
    let isEditing: Bool
    let onRun: (VehicleQuickCommand) -> Void
    @Binding var slotsBinding: [String]
    @Binding var editSession: UUID
    @Binding var selectedCommandID: String?
    var runningCommandID: String? = nil
    var diameter: CGFloat = 48
    var titleOpacity: Double = 1

    // Editing and display use the identical columns, with empty slots trailing the last action.
    var body: some View {
        let count = max(0, min(QuickCommandSlots.rowSize, slots.count - startIndex))
        HStack(spacing: 0) {
            ForEach(0 ..< QuickCommandSlots.rowSize, id: \.self) { column in
                if column < count {
                    commandButton(at: startIndex + column)
                } else {
                    Color.clear.frame(maxWidth: .infinity).allowsHitTesting(false)
                }
            }
        }
        .dsGlassGroup()
    }

    @ViewBuilder
    private func commandButton(at index: Int) -> some View {
        if let command = palette.first(where: { $0.id == slots[index] }) {
            VehicleQuickCommandButton(
                command: command,
                index: index,
                isEditing: isEditing,
                diameter: diameter,
                titleOpacity: titleOpacity,
                onRun: onRun,
                slots: $slotsBinding,
                editSession: $editSession,
                selectedCommandID: $selectedCommandID,
                runningCommandID: runningCommandID
            )
            // A confirmation dialog belongs to one vehicle action. Never
            // move its @State to a replacement action in the same column.
            .id(command.id)
        }
    }
}
