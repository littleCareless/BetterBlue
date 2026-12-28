//
//  OptionalFeaturesSection.swift
//  BetterBlue
//
//  The "Optional Features" section of Vehicle Settings: the switches for
//  capabilities BetterBlue can't always tell a vehicle has.
//
//  These used to be two adjacent sections — "Surround View" and "Climate
//  Settings" — each with its own header and info button, which read as
//  more structure than the four rows between them justified. They answer
//  the same question, so they share one section and one explanation now.
//
//  Every switch here follows the same rule: it starts from what the
//  vehicle reports about itself, and flipping it pins the answer for good.
//  BetterBlue infers what a vehicle supports from what the API tells it,
//  and that inference is sometimes wrong in both directions — a trim
//  without the hardware, or a car whose generation is under-reported.
//

import BetterBlueKit
import SwiftData
import SwiftUI

// MARK: - Section

struct OptionalFeaturesSection: View {
    let bbVehicle: BBVehicle

    /// Climate's two switches are for vehicles whose generation makes
    /// their support ambiguous. Newer ones support both unconditionally,
    /// so showing switches there would invite people to break something
    /// that already works — which is why the old Climate Settings section
    /// was gated this way, and why the merge keeps the gate rather than
    /// quietly exposing the toggles to everyone.
    private var showsClimateToggles: Bool {
        bbVehicle.generation < 3
    }

    @MainActor
    private var showsSurroundViewToggle: Bool {
        bbVehicle.account?.supportsSurroundView == true
    }

    var body: some View {
        if showsSurroundViewToggle || showsClimateToggles {
            Section {
                if showsSurroundViewToggle {
                    SurroundViewToggle(bbVehicle: bbVehicle)
                }
                if showsClimateToggles {
                    ClimateSettingsToggles(bbVehicle: bbVehicle)
                }
            } header: {
                HStack {
                    Text("可选功能")
                    Spacer()
                    OptionalFeaturesInfoButton(
                        includesSurroundView: showsSurroundViewToggle,
                        includesClimate: showsClimateToggles,
                        simulated: bbVehicle.account?.brandEnum == .fake
                    )
                }
            }
        }
    }
}

// MARK: - Surround View

/// Reads the effective setting and writes the override — the same shape
/// as "Show Climate Duration", so the switch always reflects what the
/// vehicle would actually do.
///
/// This replaced a three-way Automatic / Always Show / Always Hide picker.
/// A consequence worth knowing: once flipped there is no way back to
/// "automatic", because a `Bool` has nowhere to put that third state. The
/// automatic answer is almost always right, and the same trade already
/// applies to every other switch in this section.
struct SurroundViewToggle: View {
    @Bindable var bbVehicle: BBVehicle
    @Environment(\.modelContext) private var modelContext

    var body: some View {
        Toggle(bbVehicle.account?.brandEnum == .fake ? "模拟环视影像" : "环视影像", systemImage: "camera", isOn: Binding(
            get: { bbVehicle.surroundViewEnabled },
            set: { newValue in
                bbVehicle.surroundViewOverride = newValue
                try? modelContext.save()
            }
        ))
    }
}

// MARK: - Info button + sheet

/// Small `info.circle` button suited to a `Form` section header.
struct OptionalFeaturesInfoButton: View {
    var includesSurroundView: Bool
    var includesClimate: Bool
    let simulated: Bool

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
        .accessibilityLabel("查看可选功能说明")
        // `textCase(nil)` so SwiftUI doesn't try to uppercase the
        // SF Symbol when it lives inside a Form section header.
        .textCase(nil)
        .sheet(isPresented: $showingInfo) {
            OptionalFeaturesInfoSheet(
                includesSurroundView: includesSurroundView,
                includesClimate: includesClimate,
                simulated: simulated
            )
        }
    }
}

/// Explains only the switches actually on screen — describing a control
/// the reader can't see is worse than saying nothing.
struct OptionalFeaturesInfoSheet: View {
    var includesSurroundView: Bool
    var includesClimate: Bool
    let simulated: Bool

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    SettingDescription(
                        title: "功能显示设置",
                        text: simulated
                            ? "这些开关只控制本机上这辆模拟车的功能显示，不会向实车发送指令。"
                            : "应用根据车辆上报的配置决定显示哪些控制项。如果与实车不符，可以手动调整。更改后会保留你的选择，不会改变车辆硬件。"
                    )

                    if includesSurroundView {
                        SettingDescription(
                            title: simulated ? "模拟环视影像" : "环视影像",
                            text: simulated
                                ? "显示本地示例影像，不会调用实车摄像头。"
                                : "显示车辆摄像头上传的全景影像。车辆没有配备环视摄像头时，可关闭此项。"
                        )
                    }

                    if includesClimate {
                        SettingDescription(
                            title: "座椅加热与通风",
                            text: simulated ? "在模拟空调设置中显示座椅控制项。" : "在空调设置中显示座椅控制项。可调座位和档位取决于车辆配置。"
                        )

                        SettingDescription(
                            title: "空调运行时长",
                            text: simulated
                                ? "模拟空调的运行时长仅供预览，启动后需手动停止。"
                                : "在空调设置中显示运行时长。车辆支持时，可选择远程启动后空调运行多少分钟。"
                        )
                    }
                }
                .padding()
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .dsSafeScrollEdges()
            .background(DSPageBackdrop())
            .navigationTitle("可选功能")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Shared

/// A titled paragraph in a settings explanation sheet. Shared so the
/// Optional Features and Climate Settings sheets can't drift apart.
struct SettingDescription: View {
    let title: String
    /// Named `text` rather than `body` — that name is taken by `View`.
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.headline)
            Text(text)
                .font(.body)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
