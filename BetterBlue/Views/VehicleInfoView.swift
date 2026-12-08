//
//  VehicleInfoView.swift
//  BetterBlue
//
//  Created by Mark Schmidt on 9/7/25.
//

import BetterBlueKit
import SwiftData
import SwiftUI

struct VehicleInfoView: View {
    let bbVehicle: BBVehicle
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var customName: String = ""
    @State private var showingCopiedMessage = false
    @State private var appSettings = AppSettings.shared
    @Query private var allClimatePresets: [ClimatePreset]

    private var vehiclePresets: [ClimatePreset] {
        allClimatePresets.filter { $0.vehicle?.id == bbVehicle.id }.sorted { $0.sortOrder < $1.sortOrder }
    }

    var body: some View {
        PersistentModelGuard(model: bbVehicle) {
            activeBody
        }
    }

    @ViewBuilder
    private var activeBody: some View {
        Form {
            VehicleBasicInfoSection(
                bbVehicle: bbVehicle,
                showingCopiedMessage: $showingCopiedMessage
            )
            
            Section("自定义名称") {
                TextField("Vehicle Name", text: $customName)
                    .autocapitalization(.words)
                    .onChange(of: customName) { _, newValue in
                        bbVehicle.customName = newValue.isEmpty ? nil : newValue
                        do {
                            try modelContext.save()
                        } catch {
                            BBLogger.error(.app, "Failed to save custom name: \(error)")
                        }
                    }
            }
            
            VehicleCustomizationSection(bbVehicle: bbVehicle)
            
            
            if let account = bbVehicle.account {
                Section("账号信息") {
                    NavigationLink(account.username, destination: AccountInfoView(
                        account: account,
                    ))
                }
            }

            // Surround View and the climate switches answer the same
            // question — "does this vehicle actually have that?" — so they
            // share one section. `ClimateSettingsToggles` is still its own
            // component because the toolbar half-sheet on
            // `ClimateSettingsContent` presents it alone.
            OptionalFeaturesSection(bbVehicle: bbVehicle)

            ClimatePresetsSection(bbVehicle: bbVehicle, vehiclePresets: vehiclePresets)

            // EV Settings (only for electric vehicles)
            if bbVehicle.fuelType.hasElectricCapability {
                Section("电动车设置") {
                    Picker("充电口类型", selection: Binding(
                        get: { bbVehicle.chargePortType },
                        set: { newValue in
                            bbVehicle.chargePortType = newValue
                            try? modelContext.save()
                        }
                    )) {
                        ForEach(ChargePortType.allCases, id: \.self) { portType in
                            Label(portType.displayName, systemImage: portType.dcPlugIcon).tag(portType)
                        }
                    }

                    NavigationLink(destination: ChargeLimitSettingsContent(vehicle: bbVehicle)) {
                        HStack {
                            Text("充电上限")
                            Spacer()
                            if let evStatus = bbVehicle.evStatus,
                               let acTarget = evStatus.targetSocAC,
                               let dcTarget = evStatus.targetSocDC {
                                Text("AC: \(Int(acTarget))% / DC: \(Int(dcTarget))%")
                                    .foregroundColor(.secondary)
                                    .font(.caption)
                            }
                        }
                    }

                    if bbVehicle.showsChargingSchedule {
                        NavigationLink(destination: ChargingScheduleContent(vehicle: bbVehicle)) {
                            HStack {
                                Text("充电计划")
                                Spacer()
                                if let schedule = bbVehicle.evStatus?.chargingSchedule, schedule.offPeakEnabled {
                                    let window = schedule.offPeakWindow
                                    Text("\(window.start.localizedString) – \(window.end.localizedString)")
                                        .foregroundColor(.secondary)
                                        .font(.caption)
                                }
                            }
                        }
                    }
                }
            }

            // Fake Vehicle Configuration (only for fake vehicles)
            if let account = bbVehicle.account, account.brandEnum == .fake {
                Section("模拟车辆配置") {
                    NavigationLink("配置车辆", destination: FakeVehicleDetailView(vehicle: bbVehicle))
                }
            }

            #if DEBUG
            Toggle("实时活动调试", isOn: Binding(
                get: { bbVehicle.debugLiveActivity },
                set: { newValue in
                    bbVehicle.debugLiveActivity = newValue
                    try? modelContext.save()
                    LiveActivityManager.shared.updateDebugActivity(for: bbVehicle)
                }
            ))

            #endif

        }
        .navigationTitle("车辆信息")
        .navigationBarTitleDisplayMode(.inline)
        .overlay(alignment: .top) {
            if showingCopiedMessage {
                Text("VIN 已复制")
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(Color.black.opacity(0.8))
                    .foregroundColor(.white)
                    .clipShape(RoundedRectangle(cornerRadius: DSRadius.small, style: .continuous))
                    .transition(.opacity.combined(with: .move(edge: .top)))
                    .zIndex(1)
            }
        }
        .navigationTitle("车辆信息")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            customName = bbVehicle.customName ?? ""
            createDefaultPresetIfNeeded()
        }
    }

    private func createDefaultPresetIfNeeded() {
        if vehiclePresets.isEmpty {
            let defaultPreset = ClimatePreset(
                name: "Default",
                iconName: "fan",
                climateOptions: ClimateOptions(preferredUnits: AppSettings.shared.preferredTemperatureUnit),
                isSelected: true,
                vehicle: bbVehicle
            )
            defaultPreset.sortOrder = 0
            modelContext.insert(defaultPreset)

            do {
                try modelContext.save()
            } catch {
                BBLogger.error(.app, "Failed to create default preset: \(error)")
            }
        }
    }
}

#Preview {
    struct PreviewWrapper: View {
        var body: some View {
            let testAccount = BBAccount(
                username: "test@example.com",
                password: "password",
                refreshToken: "",
                pin: "1234",
                brand: .hyundai,
                region: .usa
            )

            let testVehicle = BBVehicle(from: Vehicle(
                vin: "KMHL14JA5KA123456",
                regId: "REG123",
                model: "Ioniq 5",
                accountId: testAccount.id,
                fuelType: .electric,
                generation: 3,
                odometer: Distance(length: 25000, units: .miles)
            ))

            NavigationView {
                VehicleInfoView(bbVehicle: testVehicle)
            }
            .modelContainer(for: [BBAccount.self, BBVehicle.self, ClimatePreset.self])
        }
    }
    return PreviewWrapper()
}
