//
//  QuickCommandGrid.swift
//  BetterBlue
//
//  Six reorderable slots expose nine explicit actions. The first four also appear on the home page.
//

import SwiftUI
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
        .init(id: "stopEngine", title: "关闭引擎", systemImage: "poweroff"),
        .init(id: "unlock", title: "车门解锁", systemImage: "lock.open.fill"),
        .init(id: "lock", title: "车门上锁", systemImage: "lock.fill"),
        .init(id: "hornLight", title: "闪灯鸣笛", systemImage: "light.beacon.max.fill"),
        .init(id: "flash", title: "闪灯", systemImage: "headlight.high.beam.fill"),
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
        .init(id: "doors", title: "车门锁", systemImage: "lock.fill"),
        .init(id: "windows", title: "车窗", systemImage: "car.window.right"),
    ] + actions.filter { slotID($0.id) == $0.id }

    static func controls(locked: Bool?, engine: Bool?, windows: Bool?, trunk: Bool?) -> [Self] {
        catalog.map { item in
            var control = item
            switch item.id {
            case "engine":
                control.reading = engine.map { $0 ? "引擎运行中" : "引擎已关闭" } ?? "引擎未知"
                control.systemImage = engine.map { $0 ? "engine.combustion.fill" : "poweroff" } ?? "questionmark.circle"
                control.tone = engine.map { $0 ? .active : .inactive } ?? .unknown
            case "doors":
                control.reading = locked.map { $0 ? "车门已锁" : "车门未锁" } ?? "锁态未知"
                control.systemImage = locked.map { $0 ? "lock.fill" : "lock.open.fill" } ?? "lock.badge.questionmark"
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
        ["unlock", "winOpen", "trunk", "hornLight"].contains(id)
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
        let command: String
        let nonce = UUID()
    }
    var pending: Request?
}

extension EnvironmentValues {
    @Entry var controlVehicleVIN = ""
}

enum QuickCommandSlots {
    static let changed = Notification.Name("K5QuickCommandSlotsChanged")

    static func widgetControls(vin: String) -> [GarageControl] {
        load(vin: vin).prefix(rowSize).compactMap { id in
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

    static func load(vin: String) -> [String] {
        let defaults = UserDefaults.standard
        return normalized(defaults.stringArray(forKey: key(vin) + ".groups")
                          ?? defaults.stringArray(forKey: key(vin)) ?? [])
    }

    static func save(_ slots: [String], vin: String) {
        guard slots.count == count, Set(slots) == Set(defaultIDs) else { return }
        UserDefaults.standard.set(slots, forKey: key(vin) + ".groups")
        NotificationCenter.default.post(name: changed, object: vin)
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
    @Binding var draggedCommandID: String?
    let onDropCommitted: () -> Void

    var runningCommandID: String? = nil

    @State private var selectingAction = false
    @Environment(\.controlVehicleVIN) private var vehicleVIN

    private var isRunning: Bool { runningCommandID == command.id }

    private var label: String {
        if isEditing { return command.title }
        return isRunning ? "执行中…" : command.reading ?? command.title
    }

    private var tint: Color {
        if isRunning || isEditing { return DSColor.accent }
        switch command.tone {
        case .action: return DSColor.textPrimary
        case .unknown: return DSColor.textTertiary
        case .inactive: return DSColor.textSecondary
        case .active: return DSColor.accent
        case .secure: return DSColor.success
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
                    .font(.system(size: 19 + (diameter - 48) * 0.5, weight: .medium))
                    .foregroundStyle(tint)
            }
        }
        .frame(width: diameter, height: diameter)
        .glassEffect(.regular.tint(isEditing ? DSColor.accent.opacity(0.2) : nil).interactive(), in: Circle())
        .overlay {
            if isEditing || isRunning || [.active, .secure, .attention].contains(command.tone) {
                Circle().strokeBorder(tint.opacity(0.8), lineWidth: 1.5)
                    .allowsHitTesting(false)
            }
        }
    }

    var body: some View {
        Group {
            if isEditing {
                VStack(spacing: DSSpacing.xs) {
                    icon
                        .contentShape(.dragPreview, Circle())
                        .onDrag {
                            draggedCommandID = command.id
                            return NSItemProvider(object: command.id as NSString)
                        } preview: {
                            icon.clipShape(Circle())
                        }
                    title
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .onDrop(
                    of: [.text],
                    delegate: QuickCommandReorderDropDelegate(
                        targetID: command.id,
                        slots: $slots,
                        draggedCommandID: $draggedCommandID,
                        onDropCommitted: onDropCommitted
                    )
                )
                .opacity(draggedCommandID == command.id ? 0.28 : 1)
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
                .buttonStyle(QuickPressStyle())
                .task(id: WidgetControlRoute.shared.pending) {
                    guard let request = WidgetControlRoute.shared.pending,
                          request.vin == vehicleVIN, request.command == command.id else { return }
                    try? await Task.sleep(for: .milliseconds(300))
                    guard !Task.isCancelled, WidgetControlRoute.shared.pending == request else { return }
                    WidgetControlRoute.shared.pending = nil
                    if runningCommandID == nil { selectingAction = true }
                }
                .confirmationDialog(command.reading.map { "上次上报 · \($0)" } ?? "确认\(command.title)？", isPresented: $selectingAction, titleVisibility: .visible) {
                    ForEach(command.choices) { action in
                        Button(action.title, role: action.requiresCaution ? .destructive : nil) { onRun(action) }
                    }
                    Button("取消", role: .cancel) {}
                } message: {
                    if command.id == "engine" {
                        Text("启动将按空调预设远程点火，请确认车辆处于通风的室外环境。")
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
        .animation(.interactiveSpring(response: 0.24, dampingFraction: 0.82), value: slots)
        .accessibilityLabel(command.title)
        .accessibilityValue(isRunning ? "执行中" : command.reading ?? "")
    }

    private var title: some View {
        Text(label)
            .font(.system(size: 12, weight: .semibold, design: .rounded))
            .foregroundStyle(tint)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }
}

/// Scale-only feedback avoids a gray pressed frame when a vertical pan cancels a tap.
private struct QuickPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.97 : 1)
    }
}

/// Reorders the underlying slot list as the dragged cell enters each target,
/// so the cells visibly move under the finger before the user releases.
private struct QuickCommandReorderDropDelegate: DropDelegate {
    let targetID: String
    @Binding var slots: [String]
    @Binding var draggedCommandID: String?
    let onDropCommitted: () -> Void

    func dropEntered(info: DropInfo) {
        guard let draggedCommandID,
              let source = slots.firstIndex(of: draggedCommandID),
              let target = slots.firstIndex(of: targetID),
              source != target
        else { return }

        withAnimation(.interactiveSpring(response: 0.24, dampingFraction: 0.82)) {
            let item = slots.remove(at: source)
            slots.insert(item, at: target)
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        onDropCommitted()
        draggedCommandID = nil
        return true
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
    @Binding var draggedCommandID: String?
    let onDropCommitted: () -> Void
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
                draggedCommandID: $draggedCommandID,
                onDropCommitted: onDropCommitted,
                runningCommandID: runningCommandID
            )
        }
    }
}
