import BetterBlueKit
import SwiftUI
import UIKit

/// Anchored above the card list. The first four actions never leave the view tree.
/// The grabber follows the bottom of the visible rows throughout the drag.
struct VehicleConsolePanel: View {
    let vin: String
    @Binding var slots: [String]
    @Binding var isEditing: Bool
    let palette: [VehicleQuickCommand]
    let progress: CGFloat
    let runningCommandID: String?
    let handleTopGap: CGFloat
    let onRun: (VehicleQuickCommand) -> Void
    let onToggle: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selectedCommandID: String?
    @State private var editSession = UUID()
    @State private var draftSlots: [String] = []

    enum Layout {
        static let homeButtonDiameter: CGFloat = 56
        static let consoleButtonDiameter: CGFloat = 56
        static let firstRowHeight: CGFloat = 84
        static let secondRowHeight: CGFloat = 84
        static let rowSpacing = DSSpacing.xs
        static let editButtonHeight: CGFloat = 44
        static let handleHeight: CGFloat = 44
        static let homeFootprint = handleHeight + homeButtonDiameter
        static let expandedGridHeight = firstRowHeight + rowSpacing + secondRowHeight
        static let minimumEditingHeight = expandedGridHeight + handleHeight + editButtonHeight
    }

    private var order: [String] { isEditing ? draftSlots : slots }
    private var reveal: CGFloat {
        // Start after the cards have cleared the first row. This is an absolute
        // function of the same gesture sample in either direction.
        let t = min(1, max(0, (progress - 0.10) / 0.90))
        return t * t * (3 - 2 * t)
    }

    private var handle: some View {
        Button(action: onToggle) {
            Capsule()
                .fill(DSColor.textTertiary.opacity(0.55))
                .frame(width: 28 + 12 * progress, height: 3)
                .frame(width: 112, height: Layout.handleHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(DSPressStyle(scale: 0.92))
        .disabled(progress != 0 && progress != 1)
        .accessibilityLabel(progress == 0 ? "展开快捷控制" : "收起快捷控制")
        .accessibilityHint(progress == 0 ? "查看全部快捷键并调整顺序" : "返回控车首页")
        .accessibilityIdentifier("vehicleConsoleToggle")
        .onChange(of: progress) { _, value in
            if value == 0 || value == 1 {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            }
        }
    }

    private var commandRows: some View {
        let hasSecondRow = order.count > QuickCommandSlots.rowSize
        let expandedHeight = hasSecondRow ? Layout.expandedGridHeight : Layout.firstRowHeight
        let height = Layout.homeButtonDiameter + (expandedHeight - Layout.homeButtonDiameter) * reveal
        let settled = progress == 0 || progress == 1
        // Fade each complete icon or title into the space above the grabber.
        // Keep a small gap even at the very first visible sample.
        let clearance = Layout.handleHeight / 2 - DSSpacing.xxs
        func opacity(forBottom edge: CGFloat) -> Double {
            Double(min(1, max(0, 1 + (height - edge) / clearance)))
        }
        let secondRowTop = Layout.firstRowHeight + Layout.rowSpacing
        let secondRowOpacity = opacity(forBottom: secondRowTop + Layout.consoleButtonDiameter)
        return VStack(spacing: Layout.rowSpacing) {
            row(at: 0, titleOpacity: opacity(forBottom: Layout.firstRowHeight))
                .frame(height: Layout.firstRowHeight, alignment: .top)
                .allowsHitTesting(settled)
                .accessibilityHidden(!settled)
            if hasSecondRow && secondRowOpacity > 0 {
                row(at: QuickCommandSlots.rowSize, titleOpacity: opacity(forBottom: Layout.expandedGridHeight))
                    .frame(height: Layout.secondRowHeight, alignment: .top)
                    .opacity(secondRowOpacity)
                    .allowsHitTesting(progress == 1)
                    .accessibilityHidden(progress < 1)
                    .transition(.identity)
            }
        }
        .frame(height: height, alignment: .top)
    }

    private var controls: some View {
        VStack(spacing: 0) {
            commandRows
            if isEditing {
                VStack(spacing: 2) {
                    Text("编辑快捷键").font(.subheadline.weight(.medium))
                    Text(selectedCommandID == nil ? "按住拖动或点两项交换 · 前四项显示在首页" : "点另一项交换 · 再点已选项取消选择")
                        .font(.caption)
                        .foregroundStyle(DSColor.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .frame(height: Layout.handleHeight)
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
            } else {
                handle
            }
            if progress == 1 {
                editButton
                    .transition(.identity)
            }
        }
    }

    var body: some View {
        controls
            .environment(\.controlVehicleVIN, vin)
            .fixedSize(horizontal: false, vertical: true)
            .offset(y: handleTopGap)
            .onChange(of: draftSlots) { previous, current in
                if isEditing && !previous.isEmpty && !current.isEmpty {
                    UISelectionFeedbackGenerator().selectionChanged()
                }
            }
            .onChange(of: isEditing) { _, editing in
                if !editing {
                    selectedCommandID = nil
                    editSession = UUID()
                    draftSlots = []
                }
            }
            .onChange(of: vin) { _, _ in
                isEditing = false
            }
    }

    private func row(at index: Int, titleOpacity: Double) -> some View {
        let diameter = index == 0
            ? Layout.homeButtonDiameter + (Layout.consoleButtonDiameter - Layout.homeButtonDiameter) * progress
            : Layout.consoleButtonDiameter
        return QuickCommandGrid(
            slots: order, startIndex: index, palette: palette, isEditing: isEditing,
            onRun: onRun, slotsBinding: $draftSlots, editSession: $editSession,
            selectedCommandID: $selectedCommandID, runningCommandID: runningCommandID,
            diameter: diameter,
            titleOpacity: titleOpacity
        )
        // Empty columns must not center the icons again when labels appear.
        .fixedSize(horizontal: false, vertical: true)
    }

    private var editButton: some View {
        HStack(spacing: 12) {
            if isEditing {
                Button("取消") { isEditing = false }
                    .buttonStyle(.glass)
                    .accessibilityHint("放弃本次快捷键排序")
                Button {
                    if slots != draftSlots, slots.count == draftSlots.count, Set(slots) == Set(draftSlots) {
                        slots = draftSlots
                        QuickCommandSlots.save(slots, vin: vin)
                    }
                    isEditing = false
                } label: {
                    Text("完成").frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .tint(DSColor.accent)
                .accessibilityHint("保存顺序，前四项显示在首页和小组件")
                .disabled(runningCommandID != nil)
            } else {
                Button {
                    draftSlots = slots
                    isEditing = true
                } label: {
                    Label("编辑快捷键", systemImage: "arrow.up.arrow.down")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
                .disabled(runningCommandID != nil)
            }
        }
        .dsGlassGroup()
        .controlSize(.large)
        .frame(maxWidth: .infinity)
        .frame(height: Layout.editButtonHeight)
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: isEditing)
    }
}
