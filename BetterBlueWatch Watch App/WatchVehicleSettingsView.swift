//
//  WatchVehicleSettingsView.swift
//  BetterBlueWatch Watch App
//
//  Vehicle settings for Apple Watch
//

import BetterBlueKit
import SwiftData
import SwiftUI

struct WatchVehicleSettingsView: View {
    let vehicle: BBVehicle
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var appSettings = AppSettings.shared
    @State private var showingDiagnostics = false

    private static let backgroundTitles = [
        "charcoal": "炭灰", "deepBlue": "深蓝", "midnightBlue": "午夜蓝", "forestGreen": "森林绿",
        "deepPurple": "深紫", "darkBrown": "深棕", "slate": "岩灰", "darkRed": "深红"
    ]

    @Query(sort: \BBVehicle.sortOrder) private var allVehicles: [BBVehicle]

    private var complicationSelection: String {
        guard let saved = appSettings.watchComplicationSelection else { return "" }
        guard let car = WatchVehicleSelection.resolve(saved, among: allVehicles) else { return "unavailable" }
        return WatchVehicleSelection.key(car)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("单位") {
                    Picker("距离", selection: $appSettings.preferredDistanceUnit) {
                        ForEach([Distance.Units.miles, Distance.Units.kilometers], id: \.self) { unit in
                            Text(unit.displayName)
                                .tag(unit)
                        }
                    }
                }

                Section("表盘复杂功能") {
                    Picker("车辆", selection: Binding(
                        get: { complicationSelection },
                        set: {
                            guard $0 != "unavailable" else { return }
                            appSettings.watchComplicationSelection = $0.isEmpty ? nil : $0
                        }
                    )) {
                        Text("跟随首辆车").tag("")
                        if complicationSelection == "unavailable" {
                            Text("请重新选车").tag("unavailable").disabled(true)
                        }
                        ForEach(allVehicles.filter { WatchVehicleSelection.available($0) }) { v in
                            let note = v.account?.isSimulatedAccount == true ? "模拟" : "尾号 " + String(v.vin.suffix(6))
                            Text("\(v.displayName) · \(note)").tag(WatchVehicleSelection.key(v))
                        }
                    }

                    Picker("颜色", selection: $appSettings.watchComplicationColor) {
                        ForEach(WatchComplicationColor.allCases) { option in
                            HStack {
                                Circle()
                                    .fill(option.color ?? .white)
                                    .frame(width: 12, height: 12)
                                Text(option.watchTitle)
                            }
                            .tag(option)
                        }
                    }
                }
                Section("手表背景") {
                    ForEach(BBVehicle.availableWatchBackgrounds, id: \.name) { background in
                        Button {
                            updateWatchBackground(to: background.name)
                        } label: {
                            HStack {
                                // Background preview
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(LinearGradient(
                                        gradient: Gradient(colors: background.gradient),
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing,
                                    ))
                                    .frame(width: 24, height: 16)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 6)
                                            .stroke(Color.primary.opacity(0.3), lineWidth: 0.5),
                                    )

                                Text(Self.backgroundTitles[background.name] ?? background.displayName)
                                    .foregroundColor(.primary)

                                Spacer()

                                if vehicle.watchBackgroundColorName == background.name {
                                    Image(systemName: "checkmark")
                                        .foregroundColor(.blue)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(vehicle.watchBackgroundColorName == background.name ? .isSelected : [])
                    }
                }

                Section("诊断") {
                    Button {
                        showingDiagnostics = true
                    } label: {
                        HStack {
                            Image(systemName: "info.circle")
                            Text("同步诊断")
                        }
                        .foregroundColor(.blue)
                    }
                    .buttonStyle(.plain)
                }
            }
            .navigationTitle("车辆设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") {
                        dismiss()
                    }
                }
            }
            .sheet(isPresented: $showingDiagnostics) {
                DiagnosticInfoView()
            }
        }
    }

    private func updateWatchBackground(to colorName: String) {
        guard WatchVehicleSelection.available(vehicle), vehicle.modelContext === modelContext else { return }
        vehicle.watchBackgroundColorName = colorName

        do {
            try modelContext.save()
        } catch {
            print("❌ [WatchSettings] Failed to save watch background: \(error)")
        }
    }
}

private extension WatchComplicationColor {
    var watchTitle: String {
        switch self {
        case .automatic: "跟随表盘"
        case .green: "绿色"
        case .blue: "蓝色"
        case .red: "红色"
        case .orange: "橙色"
        case .yellow: "黄色"
        case .purple: "紫色"
        case .pink: "粉色"
        case .teal: "蓝绿"
        }
    }
}

#Preview {
    let schema = Schema([
        BBAccount.self,
        BBVehicle.self,
        BBHTTPLog.self,
        ClimatePreset.self
    ])
    let modelConfiguration = ModelConfiguration(isStoredInMemoryOnly: true)
    let container: ModelContainer = {
        do {
            return try ModelContainer(for: schema, configurations: [modelConfiguration])
        } catch {
            fatalError("Failed to create ModelContainer for preview: \(error)")
        }
    }()

    let sampleVehicle = BBVehicle(from: Vehicle(
        vin: "test",
        regId: "test",
        model: "凯酷",
        accountId: UUID(),
        fuelType: .gas,
        generation: 3,
        odometer: Distance(length: 25000, units: .miles),
        vehicleKey: nil,
    ), backgroundColorName: "lightBlue")

    WatchVehicleSettingsView(vehicle: sampleVehicle)
        .modelContainer(container)
}
