//
//  FakeVehicleListView.swift
//  BetterBlue
//
//  Reusable fake vehicle management component
//

import BetterBlueKit
import SwiftData
import SwiftUI

struct FakeVehicleListView: View {
    @Binding var vehicles: [BBVehicle]
    @Environment(\.modelContext) private var modelContext
    @State private var pendingDeletion: Removal?
    @State private var showSaveError = false

    /// Until AddAccountView assigns an account, the entire list lives in its draft.
    let accountId: UUID?

    private struct Removal {
        let id: UUID
        let name: String
        let vin: String
    }

    var body: some View {
        Section {
            if vehicles.isEmpty {
                DSInfoRow("起亚 K5 凯酷", value: accountId == nil ? "默认添加一辆燃油版" : "暂无模拟车辆",
                          symbol: "car.side")
            } else {
                ForEach(vehicles) { vehicle in
                    NavigationLink {
                        FakeVehicleDetailView(vehicle: vehicle, isDraft: accountId == nil)
                    } label: {
                        VehicleRow(vehicle: vehicle)
                    }
                    .accessibilityHint("编辑这辆模拟车的状态和测试选项")
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) {
                            pendingDeletion = Removal(id: vehicle.id, name: vehicle.displayName, vin: vehicle.vin)
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                    }
                }
                .onMove(perform: moveVehicles)
            }

            Button(action: addNewVehicle) {
                Label("添加模拟凯酷", systemImage: "plus.circle")
                    .frame(maxWidth: .infinity, minHeight: TapTarget.minimumSize, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .foregroundStyle(DSColor.accent)
        } header: {
            Text("模拟车辆")
        } footer: {
            if accountId == nil && vehicles.isEmpty {
                Text("可先添加车辆并设置模拟状态。留空时，创建账号会自动添加一辆凯酷。")
            } else if !vehicles.isEmpty {
                Text("点按车辆可编辑状态，向左轻扫可删除。")
            }
        }
        .confirmationDialog("删除这辆模拟车？", isPresented: Binding(
            get: { pendingDeletion != nil },
            set: { if !$0 { pendingDeletion = nil } }
        ), titleVisibility: .visible, presenting: pendingDeletion) { removal in
            Button("删除模拟车", role: .destructive) { deleteVehicle(removal) }
            Button("取消", role: .cancel) {}
        } message: { removal in
            Text("\(removal.name)（\(removal.vin)）的模拟状态和测试设置将被删除。")
        }
        .alert("未能保存模拟车辆", isPresented: $showSaveError) {
            Button("好", role: .cancel) {}
        } message: {
            Text("请确认模拟账号仍然可用，然后重试。")
        }
    }

    private func addNewVehicle() {
        guard let accountId else {
            vehicles.append(SimulatedK5.make(accountId: UUID(), index: vehicles.count))
            return
        }

        let car = SimulatedK5.make(accountId: accountId, index: vehicles.count)
        do {
            let accounts = FetchDescriptor<BBAccount>(predicate: #Predicate { $0.id == accountId })
            let matches = try modelContext.fetch(accounts)
            guard matches.count == 1, let account = matches.first, account.brandEnum == .fake else {
                showSaveError = true
                return
            }
            car.sortOrder = try SimulatedK5.nextSortOrder(in: modelContext)
            modelContext.insert(car)
            // SwiftData maintains the inverse collection when we set the owning side.
            car.account = account
            try modelContext.save()
            if !vehicles.contains(where: { $0.id == car.id }) { vehicles.append(car) }
        } catch {
            if car.modelContext != nil { modelContext.delete(car) }
            reportSaveError(error)
        }
    }

    private func deleteVehicle(_ removal: Removal) {
        guard let index = vehicles.firstIndex(where: { $0.id == removal.id }) else { return }
        let car = vehicles[index]
        if let accountId {
            guard car.accountId == accountId, car.account?.id == accountId, car.account?.brandEnum == .fake else { return }
            do {
                // Do not roll back unrelated edits if a cascade deletion fails.
                if modelContext.hasChanges { try modelContext.save() }
                modelContext.delete(car)
                do {
                    try modelContext.save()
                } catch {
                    modelContext.rollback()
                    throw error
                }
                FakeSurroundViewStore.shared.reset(vin: removal.vin)
            } catch {
                reportSaveError(error)
                return
            }
        }
        vehicles.removeAll { $0 === car }
    }

    private func moveVehicles(from source: IndexSet, to destination: Int) {
        guard source.allSatisfy(vehicles.indices.contains), (0...vehicles.count).contains(destination) else { return }
        guard vehicles.allSatisfy({ car in
            if let accountId { return car.accountId == accountId && car.account?.id == accountId && car.account?.brandEnum == .fake }
            return car.modelContext == nil && car.account == nil && car.projectNm == "DL3C"
        }) else { return }
        let previous = vehicles
        let oldOrder = previous.map(\.sortOrder)
        vehicles.move(fromOffsets: source, toOffset: destination)
        // A per-account reorder must not reuse another account's positions.
        let slots = accountId == nil ? Array(previous.indices) : oldOrder.sorted()
        for (vehicle, position) in zip(vehicles, slots) where vehicle.sortOrder != position {
            vehicle.sortOrder = position
        }
        guard accountId != nil else { return }
        do {
            try modelContext.save()
        } catch {
            for (vehicle, order) in zip(previous, oldOrder) { vehicle.sortOrder = order }
            vehicles = previous
            reportSaveError(error)
        }
    }

    private func reportSaveError(_ error: Error) {
        BBLogger.error(.app, "保存模拟车辆列表失败：\(error)")
        showSaveError = true
    }
}

extension BBVehicle {
    var isSimulatedK5: Bool { account?.id == accountId && account?.brandEnum == .fake && projectNm == "DL3C" }
}

/// Shared by account creation, the manual vehicle list, and the debug seed.
/// The account remains .fake so no Kia session or real car data is needed.
@MainActor
enum SimulatedK5 {
    static let name = "起亚 K5 凯酷"

    static func nextSortOrder(in context: ModelContext, count: Int = 1) throws -> Int {
        var latest = FetchDescriptor<BBVehicle>(sortBy: [SortDescriptor(\.sortOrder, order: .reverse)])
        latest.fetchLimit = 1
        let last = try context.fetch(latest).first?.sortOrder ?? -1
        guard count > 0, last <= Int.max - count else { throw CancellationError() }
        return last + 1
    }

    static func make(accountId: UUID, index: Int = 0, vin: String? = nil, regId: String? = nil) -> BBVehicle {
        let identifier = UUID().uuidString.prefix(8)
        let car = BBVehicle(from: Vehicle(
            vin: vin ?? "FAKE-K5-\(identifier)", regId: regId ?? "FAKE\(identifier)",
            model: name, accountId: accountId, fuelType: .gas, generation: 3,
            odometer: Distance(length: index.isMultiple(of: 2) ? 21_500 : 32_000, units: .kilometers)
        ))
        car.sortOrder = index
        car.lockStatus = index.isMultiple(of: 2) ? .locked : .unlocked
        car.gasRange = fuelRange(percentage: index.isMultiple(of: 2) ? 78 : 75)
        configure(car)
        return car
    }

    static func fuelRange(percentage: Double) -> VehicleStatus.FuelRange {
        .init(range: Distance(length: (percentage * 5.28).rounded(), units: .kilometers), percentage: percentage)
    }

    static func distanceText(_ distance: Distance) -> String {
        let km = distance.units.convert(distance.length, to: .kilometers)
        return "\(km.formatted(.number.precision(.fractionLength(0 ... 1)))) 公里"
    }

    // Keep VIN, UUID and relationships stable for widgets, scenes and user preferences.
    static func upgradeLegacyCars(in context: ModelContext) {
        do {
            let cars = try context.fetch(FetchDescriptor<BBVehicle>())
            var changed = false
            for car in cars where car.account?.id == car.accountId && car.account?.brandEnum == .fake && car.projectNm == nil {
                guard ["Hyundai Sonata", "Kia K5", name].contains(car.model) else { continue }
                configure(car)
                changed = true
            }
            if changed { try context.save() }
        } catch {
            BBLogger.error(.app, "Failed to upgrade simulated K5: \(error)")
        }
    }

    private static func configure(_ car: BBVehicle) {
        car.model = name
        car.projectNm = "DL3C"
        car.bodyType = "sedan"
        car.generation = 3
        car.odometer = Distance(length: car.odometer.units.convert(car.odometer.length, to: .kilometers), units: .kilometers)
        if let gas = car.gasRange {
            let km = gas.range.units.convert(gas.range.length, to: .kilometers)
            car.gasRange = .init(range: Distance(length: km, units: .kilometers), percentage: gas.percentage)
        } else {
            car.gasRange = fuelRange(percentage: 78)
        }
        if car.lockStatus == nil || car.lockStatus == .unknown { car.lockStatus = .locked }
        var climate = car.climateStatus ?? VehicleStatus.ClimateStatus(
            defrostOn: false, airControlOn: false, steeringWheelHeatingOn: false,
            temperature: Temperature(value: 22, units: .celsius)
        )
        let temp = climate.temperature
        climate.temperature = Temperature(value: temp.units.convert(temp.value, to: .celsius).rounded(), units: .celsius)
        car.climateStatus = climate
        car.engineOn = car.engineOn ?? climate.airControlOn
        car.doorOpen = car.doorOpen ?? .init(frontLeft: false, frontRight: false, backLeft: false, backRight: false)
        car.windowOpen = car.windowOpen ?? .init(frontLeft: false, frontRight: false, backLeft: false, backRight: false)
        car.trunkOpen = car.trunkOpen ?? false
        car.hoodOpen = car.hoodOpen ?? false
        car.sunroofOpen = car.sunroofOpen ?? false
        car.tirePressureWarning = car.tirePressureWarning ?? .init(
            frontLeft: false, frontRight: false, rearLeft: false, rearRight: false, all: false
        )
        car.location = car.location ?? .init(latitude: 31.2304, longitude: 121.4737)
        car.battery12V = car.battery12V ?? 82
        car.lastUpdated = Date()
        car.syncDate = car.lastUpdated
    }
}

private struct VehicleRow: View {
    let vehicle: BBVehicle

    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.xxs) {
            Text(vehicle.displayName)
                .font(.headline)
                .foregroundStyle(DSColor.textPrimary)
            Text("模拟车架号 \(vehicle.vin)")
                .font(.footnote)
            let distance = SimulatedK5.distanceText(vehicle.odometer)
            let fuel = vehicle.gasRange.map { "\($0.percentage.formatted(.number.precision(.fractionLength(0 ... 1))))%" }
            Text("油量 \(fuel ?? "未设置") · 累计行驶 \(distance)")
                .font(.subheadline)
                .monospacedDigit()
        }
        .foregroundStyle(DSColor.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, DSSpacing.xxs)
        .frame(maxWidth: .infinity, minHeight: TapTarget.minimumSize, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

#Preview("模拟车辆列表") {
    @Previewable @State var vehicles = [SimulatedK5.make(accountId: UUID())]
    NavigationStack {
        DSForm {
            FakeVehicleListView(vehicles: $vehicles, accountId: nil)
        }
    }
    .modelContainer(for: [BBAccount.self, BBVehicle.self], inMemory: true)
}
