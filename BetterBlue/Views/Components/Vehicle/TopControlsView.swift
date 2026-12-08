//
//  TopControlsView.swift
//  BetterBlue
//
//  下拉变身态：上帝视角车模 + 两排宫格快捷控制。
//
//  This is a place, not a transient overlay: it stays until the user
//  swipes the car up or taps 收起. The bottom sheet never changes
//  height for it — the page itself becomes the console.
//

import SwiftUI

struct TopControlsView: View {
    let vin: String
    let vehicleName: String
    var tireStates: [VehicleHeroCard.StatusChip.State] = []
    var hasWarning = false
    let palette: [VehicleQuickCommand]
    @Binding var slots: [String]
    let onRun: (VehicleQuickCommand) -> Void
    let onCollapse: () -> Void

    @State private var isEditing = false
    @State private var selectedSlot: Int?
    @State private var isDraggingCar = false

    private var placedIDs: Set<String> {
        Set(slots.filter { !$0.isEmpty })
    }

    var body: some View {
        VStack(spacing: 0) {
            header

            Spacer(minLength: DSSpacing.sm)

            VehicleTopView(tireStates: tireStates, hasWarning: hasWarning)
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 20)
                        .onChanged { value in
                            isDraggingCar = true
                            if value.translation.height < -70 {
                                isDraggingCar = false
                                onCollapse()
                            }
                        }
                        .onEnded { _ in isDraggingCar = false }
                )
                .accessibilityLabel("车辆俯视图，向上滑动收起控制台")

            Spacer(minLength: DSSpacing.sm)

            QuickCommandGrid(
                slots: slots,
                palette: palette,
                isEditing: isEditing,
                selectedSlot: $selectedSlot,
                onRun: onRun,
                slotsBinding: $slots
            )
            .animation(.easeInOut(duration: 0.18), value: isEditing)

            if isEditing {
                QuickCommandPalette(palette: palette, placedIDs: placedIDs) { command in
                    assign(command)
                }
                .padding(.top, DSSpacing.sm)
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }

            footer
        }
        .padding(.horizontal, DSSpacing.pageMargin)
        .padding(.top, DSSpacing.lg)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(DSColor.surface)
        .onChange(of: slots) { _, new in
            QuickCommandSlots.save(new, vin: vin)
        }
    }

    // MARK: - Pieces

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(isEditing ? "编辑快捷控制" : "快捷控制")
                    .dsText(DSTypography.title)
                Text(isEditing ? "点选坑位后从下方选择功能，也可长按拖动排序" : vehicleName)
                    .dsText(DSTypography.caption, color: DSColor.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: DSSpacing.sm)
            Button(action: onCollapse) {
                Image(systemName: "chevron.up")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(DSColor.textSecondary)
                    .frame(width: 36, height: 36)
                    .background(DSColor.surfaceElevated, in: Circle())
            }
            .buttonStyle(DSButtonPressStyle())
            .accessibilityLabel("收起快捷控制")
        }
    }

    private var footer: some View {
        HStack {
            Spacer()
            Button {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.9)) {
                    isEditing.toggle()
                    if !isEditing { selectedSlot = nil }
                }
            } label: {
                Text(isEditing ? "完成" : "编辑")
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(isEditing ? DSColor.textOnAccent : DSColor.textPrimary)
                    .padding(.horizontal, DSSpacing.lg)
                    .padding(.vertical, 9)
                    .background(
                        isEditing ? DSColor.accent : DSColor.surfaceElevated,
                        in: Capsule()
                    )
                    .overlay(
                        Capsule().stroke(
                            isEditing ? .clear : DSColor.border,
                            lineWidth: 1
                        )
                    )
            }
            .buttonStyle(DSButtonPressStyle())
            Spacer()
        }
        .padding(.top, DSSpacing.md)
    }

    // MARK: - Editing

    private func assign(_ command: VehicleQuickCommand) {
        // 有选中的坑位就替换它；否则放进第一个空位。
        var next = slots
        if let index = selectedSlot, index < next.count {
            next[index] = command.id
        } else if let empty = next.firstIndex(where: { $0.isEmpty }) {
            next[empty] = command.id
        } else if let last = next.indices.last {
            next[last] = command.id
        }
        slots = next
    }
}
