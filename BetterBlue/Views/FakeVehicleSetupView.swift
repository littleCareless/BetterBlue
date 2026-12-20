//
//  FakeVehicleSetupView.swift
//  BetterBlue
//
//  SwiftData-based fake vehicle configuration
//

import BetterBlueKit
import SwiftData
import SwiftUI

struct FakeVehicleDetailView: View {
    @Bindable var vehicle: BBVehicle
    @Environment(\.modelContext) private var modelContext
    @State private var modelName: String = ""
    @State private var fuelPercentage: Double = 75
    @State private var odometer: Double = 25000
    @State private var isLocked: Bool = false
    @State private var climateOn: Bool = false
    @State private var temperature: Double = 70
    @State private var latitude: Double = 37.7749
    @State private var longitude: Double = -122.4194

    // Additional status fields
    @State private var battery12V: Double = 80
    @State private var frontLeftDoorOpen: Bool = false
    @State private var frontRightDoorOpen: Bool = false
    @State private var backLeftDoorOpen: Bool = false
    @State private var backRightDoorOpen: Bool = false
    @State private var trunkOpen: Bool = false
    @State private var hoodOpen: Bool = false
    @State private var tirePressureWarningFL: Bool = false
    @State private var tirePressureWarningFR: Bool = false
    @State private var tirePressureWarningRL: Bool = false
    @State private var tirePressureWarningRR: Bool = false

    var body: some View {
        Form {
            Section {
                TextField("Model Name", text: $modelName)
                    .onChange(of: modelName) { _, newValue in
                        vehicle.model = newValue
                        saveChanges()
                    }

            } header: {
                Text("Basic Information")
            }

            Section {
                    HStack {
                        Text("Fuel Level")
                        Spacer()
                        Text("\(Int(fuelPercentage))%")
                            .foregroundColor(.secondary)
                    }
                    Slider(value: $fuelPercentage, in: 0 ... 100, step: 1)
                        .onChange(of: fuelPercentage) { _, _ in updateGasRange() }
            } header: {
                Text("燃油")
            }

            Section {
                HStack {
                    Text("Odometer")
                    Spacer()
                    Text("\(Int(odometer)) mi")
                        .foregroundColor(.secondary)
                }
                Slider(value: $odometer, in: 0 ... 200_000, step: 100)
                    .onChange(of: odometer) { _, newValue in
                        vehicle.odometer = Distance(length: newValue, units: .miles)
                        saveChanges()
                    }
            } header: {
                Text("Vehicle Status")
            }

            Section {
                HStack {
                    Text("Latitude")
                    Spacer()
                    TextField("", value: $latitude, format: .number.precision(.fractionLength(4)))
                        .multilineTextAlignment(.trailing)
                        .keyboardType(.decimalPad)
                        .onChange(of: latitude) { _, _ in updateLocation() }
                }
                HStack {
                    Text("Longitude")
                    Spacer()
                    TextField("", value: $longitude, format: .number.precision(.fractionLength(4)))
                        .multilineTextAlignment(.trailing)
                        .keyboardType(.decimalPad)
                        .onChange(of: longitude) { _, _ in updateLocation() }
                }
            } header: {
                Text("Location")
            }

            Section {
                Toggle("Locked", isOn: $isLocked)
                    .onChange(of: isLocked) { _, newValue in
                        vehicle.lockStatus = newValue ? .locked : .unlocked
                        saveChanges()
                    }

                Toggle("Climate On", isOn: $climateOn)
                    .onChange(of: climateOn) { _, _ in updateClimate() }

                if climateOn {
                    HStack {
                        Text("Temperature")
                        Spacer()
                        Text("\(Int(temperature))°F")
                            .foregroundColor(.secondary)
                    }
                    Slider(value: $temperature, in: 50 ... 85, step: 1)
                        .onChange(of: temperature) { _, _ in updateClimate() }
                }
            } header: {
                Text("Status")
            }

            Section {
                HStack {
                    Text("12V Battery")
                    Spacer()
                    Text("\(Int(battery12V))%")
                        .foregroundColor(battery12V < 50 ? .orange : .secondary)
                }
                Slider(value: $battery12V, in: 0 ... 100, step: 1)
                    .onChange(of: battery12V) { _, _ in updateAdditionalStatus() }
            } header: {
                Text("12V Battery")
            }

            Section {
                Toggle("Front Left", isOn: $frontLeftDoorOpen)
                    .onChange(of: frontLeftDoorOpen) { _, _ in updateDoorStatus() }
                Toggle("Front Right", isOn: $frontRightDoorOpen)
                    .onChange(of: frontRightDoorOpen) { _, _ in updateDoorStatus() }
                Toggle("Back Left", isOn: $backLeftDoorOpen)
                    .onChange(of: backLeftDoorOpen) { _, _ in updateDoorStatus() }
                Toggle("Back Right", isOn: $backRightDoorOpen)
                    .onChange(of: backRightDoorOpen) { _, _ in updateDoorStatus() }
                Toggle("Trunk", isOn: $trunkOpen)
                    .onChange(of: trunkOpen) { _, newValue in
                        vehicle.trunkOpen = newValue
                        saveChanges()
                    }
                Toggle("Hood", isOn: $hoodOpen)
                    .onChange(of: hoodOpen) { _, newValue in
                        vehicle.hoodOpen = newValue
                        saveChanges()
                    }
            } header: {
                Text("Doors & Openings")
            }

            Section {
                Toggle("Front Left", isOn: $tirePressureWarningFL)
                    .onChange(of: tirePressureWarningFL) { _, _ in updateTirePressure() }
                Toggle("Front Right", isOn: $tirePressureWarningFR)
                    .onChange(of: tirePressureWarningFR) { _, _ in updateTirePressure() }
                Toggle("Rear Left", isOn: $tirePressureWarningRL)
                    .onChange(of: tirePressureWarningRL) { _, _ in updateTirePressure() }
                Toggle("Rear Right", isOn: $tirePressureWarningRR)
                    .onChange(of: tirePressureWarningRR) { _, _ in updateTirePressure() }
            } header: {
                Text("Tire Pressure Warnings")
            }

            debugFailureSection
        }
        .dsGroupedPage()
        .navigationTitle("Vehicle Details")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            loadVehicleData()
        }
    }

    // MARK: - Debug failure simulation
    //
    // Flipping any of these toggles writes to the vehicle's
    // `debugConfiguration`. `SwiftDataFakeVehicleProvider` reads it at
    // request time and throws a matching `APIError`. End-to-end that
    // means you can force every error path in the app (login failure,
    // status fetch failure, lock failure, etc.) against the fake client
    // — and since all error surfaces now route through
    // `ErrorDetailsView`, this is the fastest way to see the new error
    // UI in action without a real Hyundai/Kia outage.

    private var debugFailureSection: some View {
        let bindings = debugBindings()
        return Group {
            Section {
                Toggle("Login", isOn: bindings.login)
                Toggle("Credential Validation", isOn: bindings.credential)
                Toggle("Vehicle Fetch", isOn: bindings.vehicleFetch)
                Toggle("Status Fetch", isOn: bindings.statusFetch)
                Toggle("PIN Validation", isOn: bindings.pinValidation)
                Toggle("Surround View Request", isOn: bindings.surroundView)
                Toggle("Surround View Upload", isOn: bindings.surroundViewUpload)
            } header: {
                Text("Login Flow Failures")
            }

            Section {
                Toggle("Lock Command", isOn: bindings.lock)
                Toggle("Unlock Command", isOn: bindings.unlock)
                Toggle("Start Climate", isOn: bindings.startClimate)
                Toggle("Stop Climate", isOn: bindings.stopClimate)
            } header: {
                Text("Command Failures")
            } footer: {
                Text("Turn a toggle on, then perform the matching action. The fake API will throw — you'll see the updated error UI (headline, type, technical details disclosure).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Button("Seed 3 Surround View Captures") {
                    FakeSurroundViewStore.shared.seedHistory(vin: vehicle.vin, count: 3)
                }
                Button("Clear Surround View Captures", role: .destructive) {
                    FakeSurroundViewStore.shared.reset(vin: vehicle.vin)
                }
            } header: {
                Text("Surround View")
            } footer: {
                // Seeding is a button rather than something automatic so
                // the empty state stays reachable by default — and so the
                // history picker doesn't need three real 35-second waits.
                Text("Seeding back-dates three captures so the history picker and the detail rows are reachable without waiting out a capture each.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// Builds keypath-style bindings that read/write the optional
    /// `debugConfiguration` on the vehicle. Allocates a default config
    /// on first write so users don't have to press a "Create" button.
    private func debugBindings() -> DebugToggleBindings {
        func binding(for keyPath: WritableKeyPath<BBDebugConfiguration, Bool>) -> Binding<Bool> {
            Binding(
                get: { vehicle.debugConfiguration?[keyPath: keyPath] ?? false },
                set: { newValue in
                    var config = vehicle.debugConfiguration ?? BBDebugConfiguration()
                    config[keyPath: keyPath] = newValue
                    vehicle.debugConfiguration = config
                    saveChanges()
                }
            )
        }

        return DebugToggleBindings(
            login: binding(for: \.shouldFailLogin),
            credential: binding(for: \.shouldFailCredentialValidation),
            vehicleFetch: binding(for: \.shouldFailVehicleFetch),
            statusFetch: binding(for: \.shouldFailStatusFetch),
            pinValidation: binding(for: \.shouldFailPinValidation),
            surroundView: binding(for: \.shouldFailSurroundView),
            surroundViewUpload: binding(for: \.shouldFailSurroundViewUpload),
            lock: binding(for: \.shouldFailLock),
            unlock: binding(for: \.shouldFailUnlock),
            startClimate: binding(for: \.shouldFailStartClimate),
            stopClimate: binding(for: \.shouldFailStopClimate),
        )
    }

    private struct DebugToggleBindings {
        let login: Binding<Bool>
        let credential: Binding<Bool>
        let vehicleFetch: Binding<Bool>
        let statusFetch: Binding<Bool>
        let pinValidation: Binding<Bool>
        let surroundView: Binding<Bool>
        let surroundViewUpload: Binding<Bool>
        let lock: Binding<Bool>
        let unlock: Binding<Bool>
        let startClimate: Binding<Bool>
        let stopClimate: Binding<Bool>
    }

    private func loadVehicleData() {
        modelName = vehicle.model
        odometer = vehicle.odometer.length
        isLocked = vehicle.lockStatus == .locked

        if let location = vehicle.location {
            latitude = location.latitude
            longitude = location.longitude
        }

        if let climateStatus = vehicle.climateStatus {
            climateOn = climateStatus.airControlOn
            temperature = climateStatus.temperature.value
        }

        if let gasRange = vehicle.gasRange {
            fuelPercentage = gasRange.percentage
        }

        // Load additional status fields
        battery12V = Double(vehicle.battery12V ?? 80)

        if let doorOpen = vehicle.doorOpen {
            frontLeftDoorOpen = doorOpen.frontLeft
            frontRightDoorOpen = doorOpen.frontRight
            backLeftDoorOpen = doorOpen.backLeft
            backRightDoorOpen = doorOpen.backRight
        }

        trunkOpen = vehicle.trunkOpen ?? false
        hoodOpen = vehicle.hoodOpen ?? false

        if let tirePressure = vehicle.tirePressureWarning {
            tirePressureWarningFL = tirePressure.frontLeft
            tirePressureWarningFR = tirePressure.frontRight
            tirePressureWarningRL = tirePressure.rearLeft
            tirePressureWarningRR = tirePressure.rearRight
        }
    }

    private func updateGasRange() {
        let gasRangeDistance = Distance(length: fuelPercentage * 4.0, units: .miles)
        vehicle.gasRange = VehicleStatus.FuelRange(
            range: gasRangeDistance,
            percentage: fuelPercentage
        )
        saveChanges()
    }

    private func updateLocation() {
        vehicle.location = VehicleStatus.Location(latitude: latitude, longitude: longitude)
        saveChanges()
    }

    private func updateClimate() {
        vehicle.climateStatus = VehicleStatus.ClimateStatus(
            defrostOn: climateOn,
            airControlOn: climateOn,
            steeringWheelHeatingOn: false,
            temperature: Temperature(value: temperature, units: .fahrenheit)
        )
        saveChanges()
    }

    private func updateAdditionalStatus() {
        vehicle.battery12V = Int(battery12V)
        saveChanges()
    }

    private func updateDoorStatus() {
        vehicle.doorOpen = VehicleStatus.DoorStatus(
            frontLeft: frontLeftDoorOpen,
            frontRight: frontRightDoorOpen,
            backLeft: backLeftDoorOpen,
            backRight: backRightDoorOpen
        )
        saveChanges()
    }

    private func updateTirePressure() {
        vehicle.tirePressureWarning = VehicleStatus.TirePressureWarning(
            frontLeft: tirePressureWarningFL,
            frontRight: tirePressureWarningFR,
            rearLeft: tirePressureWarningRL,
            rearRight: tirePressureWarningRR,
            all: false
        )
        saveChanges()
    }

    private func saveChanges() {
        vehicle.lastUpdated = Date()
        do {
            try modelContext.save()
        } catch {
            BBLogger.error(.app, "Failed to save vehicle changes: \(error)")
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
                brand: .fake,
                region: .usa
            )

            let testVehicle = BBVehicle(from: Vehicle(
                vin: "FAKE123456789",
                regId: "FAKE123",
                model: "Test Vehicle",
                accountId: testAccount.id,
                fuelType: .gas,
                generation: 3,
                odometer: Distance(length: 15000, units: .miles)
            ))

            NavigationView {
                FakeVehicleDetailView(vehicle: testVehicle)
            }
            .modelContainer(for: [BBAccount.self, BBVehicle.self])
        }
    }
    return PreviewWrapper()
}
