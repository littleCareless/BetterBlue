//
//  ClimateSettingsToggles.swift
//  BetterBlue
//
//  Per-vehicle Climate Settings toggles + their info-panel chrome.
//  Extracted into a single shared component so the same controls back
//  both:
//    • the inline "Climate Settings" section in `VehicleInfoView`, and
//    • the half-sheet quick-config invoked from the toolbar on
//      `ClimateSettingsContent` for older vehicles where these
//      overrides matter most.
//

import BetterBlueKit
import SwiftData
import SwiftUI

// MARK: - Toggles

/// Two-toggle block: optional Seat Heat (only for older vehicles) and
/// Show Climate Duration. Designed to live inside a `Form` `Section`.
struct ClimateSettingsToggles: View {
    @Bindable var bbVehicle: BBVehicle
    @Environment(\.modelContext) private var modelContext

    var body: some View {
        if bbVehicle.generation < 3 {
            Toggle("显示座椅加热与通风", systemImage: "carseat.left", isOn: Binding(
                get: { bbVehicle.enableSeatHeatControls },
                set: { newValue in
                    bbVehicle.enableSeatHeatControls = newValue
                    try? modelContext.save()
                }
            ))
        }

        Toggle("显示空调运行时长", systemImage: "timer", isOn: Binding(
            get: { bbVehicle.showClimateDuration },
            set: { newValue in
                bbVehicle.showClimateDurationOverride = newValue
                try? modelContext.save()
            }
        ))
    }
}

// MARK: - Info button + sheet

/// Small `info.circle` button (suited to a `Form` section header) that
/// opens `ClimateSettingsInfoSheet` describing both toggles.
struct ClimateSettingsInfoButton: View {
    @State private var showingInfo = false

    var body: some View {
        Button {
            showingInfo = true
        } label: {
            Image(systemName: "info.circle")
                .foregroundStyle(DSColor.accent)
                .expandedTapTarget()
        }
        .buttonStyle(DSPressStyle())
        .accessibilityLabel("查看空调显示选项说明")
        // `textCase(nil)` so SwiftUI doesn't try to uppercase the
        // SF Symbol when it lives inside a Form section header.
        .textCase(nil)
        .sheet(isPresented: $showingInfo) {
            ClimateSettingsInfoSheet()
        }
    }
}

/// Full-text explanation of every toggle in the Climate Settings group.
struct ClimateSettingsInfoSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            DSPage {
                VStack(alignment: .leading, spacing: DSSpacing.lg) {
                    SettingDescription(
                        title: "座椅加热与通风",
                        text: "在空调设置中显示座椅控制项。可调座位和档位取决于车辆配置。"
                    )

                    SettingDescription(
                        title: "空调运行时长",
                        text: "开启后，可在空调预设中选择运行时间。实际运行时长以车辆支持的范围为准。"
                    )
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle("显示选项说明")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Quick-config half sheet

/// Half-height sheet that presents the same toggles + info button.
/// Used by the toolbar gear on `ClimateSettingsContent` so older
/// vehicles can flip the seat-heat / duration switches without leaving
/// the climate presets editor.
struct ClimateSettingsConfigSheet: View {
    let bbVehicle: BBVehicle
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            DSForm {
                Section {
                    ClimateSettingsToggles(bbVehicle: bbVehicle)
                } header: {
                    HStack {
                        Text("显示选项")
                        ClimateSettingsInfoButton()
                        Spacer()
                    }
                } footer: {
                    Text("只改变设置页显示的选项，不会向车辆发送指令。")
                }
            }
            .navigationTitle("空调设定")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
