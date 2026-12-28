//
//  VehicleInfoComponents.swift
//  BetterBlue
//
//  Created by Mark Schmidt on 9/8/25.
//

import BetterBlueKit
import SwiftData
import SwiftUI
import WidgetKit

struct VehicleBasicInfoSection: View {
    let bbVehicle: BBVehicle
    @Binding var showingCopiedMessage: Bool

    var body: some View {
        Section("基本信息") {
            DSInfoRow("原始名称", value: bbVehicle.model, symbol: "car.side")
            if let account = bbVehicle.account {
                DSInfoRow("品牌", value: account.brandEnum.displayName, symbol: "car.side")
            }
            Button(action: copyVINToClipboard) {
                DSInfoRow("车架号", value: bbVehicle.vin, symbol: "doc.on.doc")
            }
            .buttonStyle(DSPressStyle())
            .accessibilityHint("复制车架号")
            .sensoryFeedback(.success, trigger: showingCopiedMessage) { _, visible in visible }
            DSInfoRow("动力类型", value: "燃油")
        }
    }

    private func copyVINToClipboard() {
        UIPasteboard.general.string = bbVehicle.vin

        withAnimation(.easeInOut(duration: 0.3)) {
            showingCopiedMessage = true
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            withAnimation(.easeInOut(duration: 0.3)) {
                showingCopiedMessage = false
            }
        }
    }
}

/// Per-vehicle "Customization" section: widget background + the five
/// accent colors users can override (primary, charging, lock, unlock,
/// start-climate). Each color row pushes a `ColorSelectionView`; the
/// row's trailing accessory previews the currently-resolved color.
struct VehicleCustomizationSection: View {
    @Bindable var bbVehicle: BBVehicle
    @Environment(\.modelContext) private var modelContext
    @State private var showingResetConfirm = false

    private var hasAnyOverride: Bool {
        bbVehicle.primaryColorName != nil
            || bbVehicle.gasColorName != nil
            || bbVehicle.lockColorName != nil
            || bbVehicle.unlockColorName != nil
            || bbVehicle.startClimateColorName != nil
            || bbVehicle.stopColorName != nil
    }

    private func resetAllColors() {
        bbVehicle.primaryColorName = nil
        bbVehicle.gasColorName = nil
        bbVehicle.lockColorName = nil
        bbVehicle.unlockColorName = nil
        bbVehicle.startClimateColorName = nil
        bbVehicle.stopColorName = nil
        do {
            try modelContext.save()
            WidgetCenter.shared.reloadAllTimelines()
        } catch {
            BBLogger.error(.app, "VehicleCustomizationSection: failed to reset colors: \(error)")
        }
    }

    var body: some View {
        Section {
            // The widget background is no longer set here — it's edited
            // directly on the widget (Edit Widget → Background). The
            // vehicle's stored `backgroundColorName` remains only as the
            // legacy fallback the widget's "Vehicle Setting" option reads.
            colorRow(
                title: "Primary Color",
                selection: $bbVehicle.primaryColorName,
                defaultName: "blue",
                previewStyle: .mapMarker
            )

            colorRow(
                title: "Gas Color",
                selection: $bbVehicle.gasColorName,
                defaultName: "orange",
                previewStyle: .quickAction(symbol: "fuelpump.fill")
            )

            colorRow(
                title: "Lock Color",
                selection: $bbVehicle.lockColorName,
                defaultName: "green",
                previewStyle: .quickAction(symbol: "lock.fill")
            )

            colorRow(
                title: "Unlock Color",
                selection: $bbVehicle.unlockColorName,
                defaultName: "orange",
                previewStyle: .quickAction(symbol: "lock.open.fill")
            )

            colorRow(
                title: "Climate Color",
                selection: $bbVehicle.startClimateColorName,
                defaultName: "blue",
                previewStyle: .quickAction(symbol: "fan")
            )

            colorRow(
                title: "Stop Color",
                selection: $bbVehicle.stopColorName,
                defaultName: "gray",
                previewStyle: .quickAction(symbol: "stop.fill")
            )
        } header: {
            HStack {
                Text("个性化")
                Spacer()
                // Header-level escape hatch — wipes every override at once.
                // Hidden when nothing is overridden so the header doesn't
                // shout at users who haven't customized anything yet.
                if hasAnyOverride {
                    Button {
                        showingResetConfirm = true
                    } label: {
                        Text("重置")
                            .expandedTapTarget()
                    }
                    .font(.caption)
                    .textCase(nil)
                    .confirmationDialog(
                        "Reset all customization colors to their defaults?",
                        isPresented: $showingResetConfirm,
                        titleVisibility: .visible
                    ) {
                        Button("重置配色", role: .destructive) {
                            resetAllColors()
                        }
                        Button("取消", role: .cancel) {}
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func colorRow(
        title: String,
        selection: Binding<String?>,
        defaultName: String,
        previewStyle: ColorPreviewStyle
    ) -> some View {
        let resolved = CustomColor.option(forName: selection.wrappedValue, default: defaultName)
        NavigationLink(
            destination: ColorSelectionView(
                title: title,
                selectedName: selection,
                defaultName: defaultName,
                previewStyle: previewStyle,
                onChange: {
                    do {
                        try modelContext.save()
                        // Widgets and Live Activities cache the previously
                        // resolved color in their timeline snapshots, so kick
                        // a reload now to pick up the new selection.
                        WidgetCenter.shared.reloadAllTimelines()
                    } catch {
                        BBLogger.error(.app, "VehicleCustomizationSection: failed to save \(title): \(error)")
                    }
                }
            )
        ) {
            // Layout: <preview> <label> ─── <color name> ›
            // The miniature acts as the row's leading icon so the user
            // immediately sees which control they're customizing.
            HStack(spacing: 12) {
                ColorPreviewView(color: resolved.color, style: previewStyle, size: 28)
                Text(title)
                Spacer()
                Text(resolved.displayName)
                    .foregroundColor(.secondary)
            }
        }
    }
}
