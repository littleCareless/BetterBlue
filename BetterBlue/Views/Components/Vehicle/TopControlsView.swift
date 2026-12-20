import BetterBlueKit
import SwiftUI

/// Anchored above the card list. The first four actions never leave the view tree.
/// No height animation, clipping mask or scroll offset participates in revealing a row.
struct VehicleConsolePanel: View {
    let vin: String
    @Binding var slots: [String]
    @Binding var isEditing: Bool
    let palette: [VehicleQuickCommand]
    let progress: CGFloat
    let runningCommandID: String?
    let handleTopGap: CGFloat
    let onRun: (VehicleQuickCommand) -> Void
    let onCollapse: () -> Void

    @State private var draggedCommandID: String?
    @State private var draftSlots: [String] = []

    enum Layout {
        static let homeButtonDiameter: CGFloat = 66
        static let consoleButtonDiameter: CGFloat = 62
        static let firstRowHeight: CGFloat = 92
        static let secondRowTopGap: CGFloat = 10
        static let secondRowHeight: CGFloat = 88
        static let editButtonTopGap: CGFloat = 16
        static let editButtonHeight: CGFloat = 36
        static let handleHeight: CGFloat = 18
        static let spacing: CGFloat = 8
        static let homeFootprint = handleHeight + spacing + homeButtonDiameter
        static let minimumEditingHeight = handleHeight + spacing + firstRowHeight
            + secondRowTopGap + secondRowHeight + editButtonTopGap + editButtonHeight
    }

    private var order: [String] { isEditing ? draftSlots : slots }
    private var reveal: CGFloat {
        // Start after the cards have cleared the first row. This is an absolute
        // function of the same gesture sample in either direction.
        let t = min(1, max(0, (progress - 0.10) / 0.90))
        return t * t * (3 - 2 * t)
    }

    var body: some View {
        VStack(spacing: 0) {
            Button(action: onCollapse) {
                Capsule()
                    .fill(DSColor.textTertiary.opacity(0.65))
                    .frame(width: 42, height: 4)
                    .frame(maxWidth: .infinity)
                    .frame(height: Layout.handleHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(progress == 0)
            .padding(.bottom, Layout.spacing)

            row(at: 0)
                .frame(height: Layout.firstRowHeight, alignment: .top)
                .allowsHitTesting(progress == 0 || progress == 1)

            if reveal > 0 {
                row(at: QuickCommandSlots.rowSize)
                    .frame(height: Layout.secondRowHeight, alignment: .top)
                    .padding(.top, Layout.secondRowTopGap)
                    .opacity(Double(reveal))
                    .offset(y: -18 * (1 - reveal))
                    .allowsHitTesting(progress == 1)
                    .accessibilityHidden(progress < 1)
                    .transition(.identity)
            }

            if progress == 1 {
                editButton
                    .padding(.top, Layout.editButtonTopGap)
                    .transition(.identity)
            }
        }
        .environment(\.controlVehicleVIN, vin)
        .fixedSize(horizontal: false, vertical: true)
        .offset(y: handleTopGap)
        .onChange(of: slots) { _, value in QuickCommandSlots.save(value, vin: vin) }
        .onChange(of: progress) { _, value in
            if value < 1 && isEditing { isEditing = false; draggedCommandID = nil }
        }
        .onChange(of: vin) { _, _ in
            isEditing = false
            draggedCommandID = nil
        }
    }

    private func row(at index: Int) -> some View {
        let diameter = index == 0
            ? Layout.homeButtonDiameter + (Layout.consoleButtonDiameter - Layout.homeButtonDiameter) * progress
            : Layout.consoleButtonDiameter
        return QuickCommandGrid(
            slots: order, startIndex: index, palette: palette, isEditing: isEditing,
            onRun: onRun, slotsBinding: $draftSlots, draggedCommandID: $draggedCommandID,
            onDropCommitted: commitDraftOrder, runningCommandID: runningCommandID,
            diameter: diameter,
            titleOpacity: index == 0 ? Double(reveal) : 1
        )
    }

    private func commitDraftOrder() {
        guard isEditing, draftSlots != slots else { return }
        slots = draftSlots
    }

    private var editButton: some View {
        Button(isEditing ? "完成" : "编辑快捷键") {
            if isEditing {
                commitDraftOrder()
            } else {
                draftSlots = slots
            }
            withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                isEditing.toggle()
            }
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(isEditing ? Color.white : DSColor.textPrimary)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .glassEffect(.regular.tint(isEditing ? DSColor.accent : nil).interactive(), in: Capsule())
        .disabled(runningCommandID != nil)
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .frame(height: Layout.editButtonHeight)
    }

}
