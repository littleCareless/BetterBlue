//
//  QuickCommandGrid.swift
//  BetterBlue
//
//  俯视控制台的两排宫格，以及"编辑"模式下的换坑位。
//
//  八个坑位按 VIN 存在 UserDefaults 里；编辑时点选一个坑位，再点下方
//  候选池里的功能即可替换，也可以直接长按拖动排序。
//

import SwiftUI
import UniformTypeIdentifiers

/// One entry in the customisable grid. The action itself lives in the
/// sheet (it owns the vehicle's commands); the grid only knows how to
/// draw it.
struct VehicleQuickCommand: Identifiable, Equatable {
    let id: String
    let title: String
    let systemImage: String
}

enum QuickCommandSlots {
    static let count = 8

    static let defaultIDs = [
        "lock", "unlock", "startEngine", "stopEngine",
        "climateSettings", "diagnostics", "reservation", "vehiclesStatus",
    ]

    private static func key(_ vin: String) -> String {
        "bb.quickCommandSlots.\(vin)"
    }

    static func load(vin: String) -> [String] {
        let stored = UserDefaults.standard.stringArray(forKey: key(vin)) ?? []
        var slots = Array(stored.prefix(count))
        // Pad from the defaults, skipping anything already placed.
        for id in defaultIDs where slots.count < count && !slots.contains(id) {
            slots.append(id)
        }
        while slots.count < count { slots.append("") }
        return slots
    }

    static func save(_ slots: [String], vin: String) {
        UserDefaults.standard.set(Array(slots.prefix(count)), forKey: key(vin))
    }
}

struct QuickCommandGrid: View {
    let slots: [String]
    /// Every command the vehicle can run, in the order the palette shows
    /// them.
    let palette: [VehicleQuickCommand]
    var isEditing: Bool
    /// The slot the palette is editing (usually, the one last tapped).
    @Binding var selectedSlot: Int?
    let onRun: (VehicleQuickCommand) -> Void
    @Binding var slotsBinding: [String]

    private let columns = Array(
        repeating: GridItem(.flexible(), spacing: DSSpacing.sm),
        count: 4
    )

    var body: some View {
        LazyVGrid(columns: columns, spacing: DSSpacing.sm) {
            ForEach(0 ..< QuickCommandSlots.count, id: \.self) { index in
                slotView(at: index)
            }
        }
    }

    // MARK: - One slot

    @ViewBuilder
    private func slotView(at index: Int) -> some View {
        let id = index < slots.count ? slots[index] : ""
        let command = palette.first { $0.id == id }

        Button {
            if isEditing {
                selectedSlot = index
            } else if let command {
                onRun(command)
            }
        } label: {
            VStack(spacing: DSSpacing.xs) {
                ZStack {
                    Circle()
                        .fill(command == nil ? DSColor.surfaceSunken : DSColor.surfaceElevated)
                    Circle()
                        .stroke(
                            isEditing && selectedSlot == index
                                ? DSColor.accent
                                : DSColor.border,
                            lineWidth: isEditing && selectedSlot == index ? 2 : 1
                        )
                    if let command {
                        Image(systemName: command.systemImage)
                            .font(.system(size: 19, weight: .medium))
                            .foregroundStyle(DSColor.textPrimary)
                    } else {
                        Image(systemName: "plus")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(DSColor.textTertiary)
                    }
                }
                .frame(width: 54, height: 54)

                Text(command?.title ?? "添加")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(command == nil ? DSColor.textTertiary : DSColor.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(DSButtonPressStyle())
        .onDrag {
            NSItemProvider(object: "\(index)" as NSString)
        }
        .onDrop(of: [.text], delegate: SlotDropDelegate(
            target: index,
            slots: $slotsBinding
        ))
        .accessibilityLabel(command?.title ?? "空位")
    }
}

/// 把拖动中的坑位与落点交换。
private struct SlotDropDelegate: DropDelegate {
    let target: Int
    @Binding var slots: [String]

    func performDrop(info: DropInfo) -> Bool {
        guard let provider = info.itemProviders(for: [.text]).first else { return false }
        provider.loadObject(ofClass: NSString.self) { object, _ in
            guard let text = object as? String, let source = Int(text),
                  source != target,
                  source < slots.count, target < slots.count
            else { return }
            DispatchQueue.main.async {
                slots.swapAt(source, target)
            }
        }
        return true
    }
}

/// 编辑模式下方的候选池。
struct QuickCommandPalette: View {
    let palette: [VehicleQuickCommand]
    let placedIDs: Set<String>
    let onPick: (VehicleQuickCommand) -> Void

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: DSSpacing.xs) {
                ForEach(palette) { command in
                    let placed = placedIDs.contains(command.id)
                    Button {
                        onPick(command)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: command.systemImage)
                                .font(.system(size: 12, weight: .medium))
                            Text(command.title)
                                .font(.system(size: 12, weight: .medium, design: .rounded))
                                .lineLimit(1)
                        }
                        .foregroundStyle(placed ? DSColor.textTertiary : DSColor.textPrimary)
                        .padding(.horizontal, DSSpacing.sm)
                        .padding(.vertical, 8)
                        .background(
                            placed ? DSColor.surfaceSunken : DSColor.surfaceElevated,
                            in: Capsule()
                        )
                        .overlay(Capsule().stroke(DSColor.border, lineWidth: 1))
                    }
                    .buttonStyle(DSButtonPressStyle())
                    .disabled(placed)
                }
            }
            .padding(.horizontal, 1)
        }
        .scrollIndicators(.hidden)
    }
}
