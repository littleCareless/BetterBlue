//
//  VehicleInfoView.swift
//  BetterBlue
//

import BetterBlueKit
import SwiftData
import SwiftUI
import UIKit

enum VehicleProfileStorage {
    private static func key(_ field: String, vin: String) -> String {
        "bb.vehicleProfile.\(vin).\(field)"
    }

    static func plateKey(vin: String) -> String { key("plate", vin: vin) }

}

/// Vehicle management page opened from the home footer.
struct VehicleInfoView: View {
    let bbVehicle: BBVehicle
    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showingCopiedMessage = false
    @Query private var allClimatePresets: [ClimatePreset]
    @AppStorage private var plate: String
    @State private var profile: VehicleProfile?
    @State private var profileFailed = false
    @State private var refreshingDetails = false
    @State private var needsPIN = false
    @State private var statusFailed = false

    init(bbVehicle: BBVehicle) {
        self.bbVehicle = bbVehicle
        _plate = AppStorage(wrappedValue: "", VehicleProfileStorage.plateKey(vin: bbVehicle.vin))
    }

    private var vehiclePresets: [ClimatePreset] {
        allClimatePresets.filter { $0.vehicle?.id == bbVehicle.id }.sorted { $0.sortOrder < $1.sortOrder }
    }

    private var simulated: Bool { bbVehicle.account?.brandEnum == .fake }
    private var displayPlate: String? { plate.isEmpty ? bbVehicle.automaticPlate : plate }

    var body: some View {
        PersistentModelGuard(model: bbVehicle) {
            ScrollView {
                LazyVStack(spacing: DSSpacing.md) {
                    vehicleSummaryCard

                    DSInfoGroup("自定义显示") {
                        NavigationLink {
                            VehicleProfileEditView(vehicle: bbVehicle)
                        } label: {
                            DSInfoRow("车辆名称", isLink: true, value: bbVehicle.displayName, symbol: "pencil")
                        }
                        NavigationLink {
                            VehicleProfileEditView(vehicle: bbVehicle)
                        } label: {
                            DSInfoRow(simulated ? "车牌号（选填）" : "车牌号", isLink: true,
                                      value: displayPlate ?? "未填写", symbol: "rectangle.and.pencil.and.ellipsis")
                        }
                    }

                    DSInfoGroup("基本信息") {
                        Button(action: copyVIN) {
                            DSInfoRow(simulated ? "模拟车架号" : "车架号", value: bbVehicle.vin, symbol: "doc.on.doc")
                        }
                        .buttonStyle(DSPressStyle())

                        if let model = bbVehicle.modelName, !model.isEmpty {
                            DSInfoRow("型号", value: model, symbol: "car.side")
                        }
                        if !bbVehicle.model.isEmpty, bbVehicle.model != bbVehicle.modelName {
                            DSInfoRow("车辆名称", value: bbVehicle.model, symbol: "car.side")
                        }
                        if let year = bbVehicle.modelYear {
                            DSInfoRow("年款", value: String(year), symbol: "calendar")
                        }
                        if let plateNo = bbVehicle.plateNo, !plateNo.isEmpty {
                            DSInfoRow(simulated ? "模拟车牌" : "登记车牌", value: plateNo)
                        }
                        if let project = bbVehicle.projectNm { DSInfoRow("车型代号", value: project) }
                        if let bodyType = bbVehicle.bodyType {
                            let types = ["sedan":"轿车","suv":"运动型多用途车","hatchback":"两厢车","wagon":"旅行车","coupe":"双门轿跑","mpv":"多用途车"]
                            DSInfoRow("车身类型", value: types[bodyType.lowercased()] ?? "类型待确认（\(bodyType)）")
                        }
                        if let odometerText { DSInfoRow("累计里程", value: odometerText, symbol: "speedometer") }
                    }

                    if bbVehicle.isChinaKia {
                        KiaPageReadings(bbVehicle, .registration)
                        VehicleReadings(vehicle: bbVehicle)
                        if let profile { VehicleEquipment(profile: profile) }
                        DSInfoGroup {
                            Button("刷新车辆档案", systemImage: "arrow.clockwise") { Task { await reload(includeStatus: false) } }
                                .buttonStyle(.glass)
                                .disabled(refreshingDetails)
                            if let date = bbVehicle.profileFetchedAt, profile != nil {
                                DSInfoRow("档案更新时间", value: ChinaDisplayTime.record(date))
                            }
                        }
                        if profileFailed || statusFailed {
                            DSInfoGroup {
                                if profileFailed { Text("车辆档案更新失败") }
                                if statusFailed { Text("车况更新失败") }
                                Text("已保留上次获取的信息，下拉可重试。")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    DSInfoGroup("车辆配置") {
                        if simulated {
                            NavigationLink {
                                FakeVehicleDetailView(vehicle: bbVehicle)
                            } label: {
                                DSInfoRow("编辑模拟状态", isLink: true, value: "仅本地", symbol: "car.side")
                            }
                        }
                        NavigationLink {
                            VehicleConfigurationView(vehicle: bbVehicle)
                        } label: {
                            DSInfoRow("车辆配置", isLink: true, value: "功能与智能场景", symbol: "slider.horizontal.3")
                        }
                    }
                    if bbVehicle.isChinaKia, let profile {
                        VehicleEquipment(profile: profile, unavailableOnly: true)
                    }
                }
                .padding(.horizontal, DSSpacing.pageMargin)
                .padding(.bottom, 12)
            }
            .dsSafeScrollEdges()
            .background(DSPageBackdrop())
            .scrollEdgeEffectHidden(true, for: .bottom)
            .toolbarBackground(.hidden, for: .tabBar)
            .navigationTitle("车辆管理")
            .navigationBarTitleDisplayMode(.inline)
            .overlay(alignment: .top) {
                if showingCopiedMessage {
                    Text(simulated ? "模拟车架号已复制" : "车架号已复制")
                        .font(.footnote.weight(.medium))
                        .padding(.horizontal, 16)
                        .padding(.vertical, DSSpacing.xs)
                        .dsGlass(.regular, in: .capsule)
                        .padding(.top, DSSpacing.xs2_5)
                        .allowsHitTesting(false)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                        .zIndex(1)
                }
            }
            .onAppear(perform: createDefaultPresetIfNeeded)
            .task(id: bbVehicle.regId) {
                profile = bbVehicle.account?.cachedChinaProfile(for: bbVehicle)
            }
            .chinaPINPrompt($needsPIN, vehicle: bbVehicle)
            .refreshable { await reload(includeStatus: true) }
        }
    }

    private func reload(includeStatus: Bool) async {
        guard !refreshingDetails else { return }
        refreshingDetails = true
        defer { refreshingDetails = false }
        guard bbVehicle.isLive, bbVehicle.isChinaKia, let account = bbVehicle.account else { return }
        do {
            let result = try await account.fetchChinaVehicleProfile(vin: bbVehicle.vin, modelContext: modelContext, force: true)
            guard !Task.isCancelled else { return }
            profile = result
            profileFailed = false
        } catch {
            profileFailed = !Task.isCancelled
        }
        guard includeStatus, !Task.isCancelled, bbVehicle.isLive else { return }
        do {
            _ = try await VehicleRefreshCoordinator.shared.refresh(bbVehicle, context: modelContext, reason: .manualRefresh, cached: true)
            statusFailed = false
        } catch {
            needsPIN = (error as? APIError)?.requiresChinaPINSetup == true
            statusFailed = !Task.isCancelled && !needsPIN
        }
    }

    private var vehicleSummaryCard: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 8) {
                Text(bbVehicle.displayName)
                    .font(DSTypography.headline)
                    .foregroundStyle(DSColor.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                if simulated {
                    Text("模拟车辆 · 仅本地")
                        .font(.subheadline)
                        .foregroundStyle(DSColor.accent)
                }
                if !simulated || displayPlate != nil {
                    Label(displayPlate ?? "车牌号未填写", systemImage: "number")
                        .font(.subheadline)
                        .foregroundStyle(DSColor.textSecondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VehicleThumbnail(vehicle: bbVehicle)
            .frame(width: 148, height: 88)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .padding(.leading, 16)
        .padding(.vertical, 8)
        .background(DSColor.surface, in: DSRadius.rounded(DSRadius.card))
    }

    private var odometerText: String? {
        let km = bbVehicle.odometer.units.convert(bbVehicle.odometer.length, to: .kilometers)
        guard km.isFinite, km > 0 else { return nil }
        return "\(km.rounded().formatted()) km"
    }

    private func copyVIN() {
        UIPasteboard.general.string = bbVehicle.vin
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) { showingCopiedMessage = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) { showingCopiedMessage = false }
        }
    }

    private func createDefaultPresetIfNeeded() {
        guard vehiclePresets.isEmpty else { return }
        let preset = ClimatePreset(
            name: "默认场景",
            iconName: "fan",
            climateOptions: ClimateOptions(preferredUnits: AppSettings.shared.preferredTemperatureUnit),
            isSelected: true,
            vehicle: bbVehicle
        )
        preset.sortOrder = 0
        modelContext.insert(preset)
        try? modelContext.save()
    }
}

private struct VehicleProfileEditView: View {
    @Bindable var vehicle: BBVehicle
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var plate = ""
    var body: some View {
        DSForm {
            Section("自定义显示") {
                TextField("车辆名称", text: $name)
                TextField(vehicle.account?.brandEnum == .fake ? "车牌号（选填）" : (vehicle.automaticPlate ?? "车牌号"), text: $plate)
                    .textInputAutocapitalization(.characters)
            }
        }
        .navigationTitle(vehicle.account?.brandEnum == .fake ? "编辑模拟车辆资料" : "编辑车辆资料")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("取消") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("保存", action: save)
                    .fontWeight(.semibold)
            }
        }
        .onAppear {
            name = vehicle.customName ?? vehicle.model
            plate = AppPreferences.local.string(forKey: VehicleProfileStorage.plateKey(vin: vehicle.vin)) ?? ""
        }
    }

    private func save() {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        vehicle.customName = trimmedName.isEmpty || trimmedName == vehicle.model ? nil : trimmedName
        AppPreferences.local.set(plate.trimmingCharacters(in: .whitespacesAndNewlines), forKey: VehicleProfileStorage.plateKey(vin: vehicle.vin))
        dismiss()
    }
}

private struct VehicleReadings: View {
    let vehicle: BBVehicle

    var body: some View {
        if vehicle.isChinaKia, let rows = vehicle.cabinStatus?.kiaReadings {
            let additional = rows.filter { $0.warningIcon != nil || $0.activeIcon != nil ||
                [KiaVehicleReading.socTitle, "智能钥匙电池", "休眠模式检查", "变速箱条件", "驾驶模式原始值", "雨刷除冰"].contains($0.title) }
            if !additional.isEmpty {
                DSInfoGroup("车辆提示与读数") { VehicleReadingRows(rows: additional) }
            }
        }
        if vehicle.lastSuccessfulStatusFetch != nil || vehicle.syncDate != nil || vehicle.lockStatus != nil || vehicle.gasRange != nil || vehicle.engineOn != nil || vehicle.reportedOnline != nil || vehicle.tirePressureWarning != nil || vehicle.location?.hasCoordinates == true || vehicle.cabinStatus?.fuelPercent != nil {
            statusSection
        }
        if vehicle.reportedDoors?.hasReading == true || vehicle.reportedWindows?.hasReading == true || vehicle.anyReportedWindowOpen != nil || vehicle.sunroofOpen != nil || vehicle.trunkOpen != nil || vehicle.hoodOpen != nil {
            openingSection
        }
        cabinSection
    }

    private var statusSection: some View {
        DSInfoGroup("最近车况") {
            if let date = vehicle.syncDate {
                DSInfoRow("车辆上报", value: ChinaDisplayTime.record(date, seconds: true))
            } else if let date = vehicle.lastSuccessfulStatusFetch {
                DSInfoRow("上次获取", value: ChinaDisplayTime.record(date))
            }
            if let online = vehicle.reportedOnline { DSInfoRow("联网状态", value: online ? "在线" : "离线") }
            if let lock = vehicle.lockStatus, lock != .unknown {
                DSInfoRow("车锁", value: lock == .locked ? "已锁车" : "未锁车")
            }
            flag("发动机", vehicle.engineOn ?? vehicle.cabinStatus?.engineOn)
            if let fuel = vehicle.cabinStatus?.fuelPercent ?? vehicle.gasRange?.percentage {
                DSInfoRow("剩余油量", value: "\(fuel.formatted())%")
            }
            if let range = vehicle.gasRange?.range {
                DSInfoRow("剩余续航", value: "\(range.length.formatted()) \(range.units.abbreviation)")
            }
            if let rows = vehicle.cabinStatus?.kiaReadings {
                let lamps = rows.filter { $0.title.contains("胎压") }
                if lamps.count == 5 && lamps.allSatisfy({ $0.warningIcon == nil }) {
                    DSInfoRow("胎压报警", value: "无报警")
                }
            } else if let tires = vehicle.tirePressureWarning {
                let warnings = positions([tires.frontLeft, tires.frontRight, tires.rearLeft, tires.rearRight])
                DSInfoRow("胎压报警", value: warnings.isEmpty ? (tires.all ? "有报警" : "无报警") : warnings)
            }
            if let location = vehicle.location, location.latitude != 0, location.longitude != 0 {
                DSInfoRow("车辆坐标（纬度、经度）", value: "\(location.latitude), \(location.longitude)")
                    .textSelection(.enabled)
            }
        }
    }

    private var openingSection: some View {
        DSInfoGroup("门窗状态") {
            if let doors = vehicle.reportedDoors, doors.hasReading {
                openings("车门", [doors.frontLeft, doors.frontRight, doors.backLeft, doors.backRight])
            }
            if let windows = vehicle.reportedWindows, windows.hasReading {
                openings("车窗", [windows.frontLeft, windows.frontRight, windows.backLeft, windows.backRight])
            } else {
                flag("车窗", vehicle.anyReportedWindowOpen)
            }
            flag("天窗", vehicle.sunroofOpen)
            flag("后备箱", vehicle.trunkOpen)
            flag("引擎盖", vehicle.hoodOpen)
        }
    }

    @ViewBuilder private var cabinSection: some View {
        if let cabin = vehicle.cabinStatus,
           cabin.airControlOn != nil || cabin.setPoint != nil || cabin.defrostOn != nil || cabin.steeringWheelHeatingOn != nil || cabin.mirrorHeating != nil || cabin.rearWindowHeating != nil || cabin.seatHeatStates?.isEmpty == false {
            DSInfoGroup("座舱状态") {
                flag("空调", cabin.airControlOn)
                if let point = cabin.setPoint {
                    DSInfoRow("空调设定温度", value: "\(point.value.formatted())\(point.units.symbol)")
                }
                flag("前挡除霜", cabin.defrostOn)
                flag("方向盘加热", cabin.steeringWheelHeatingOn)
                flag("后视镜加热", cabin.mirrorHeating)
                flag("后窗加热", cabin.rearWindowHeating)
                if let seats = cabin.seatHeatStates {
                    ForEach(seats.keys.sorted(), id: \.self) { key in
                        if let code = seats[key] { seatReading(key, code: code) }
                    }
                }
            }
        }
    }

    private func seatReading(_ key: String, code: Int) -> some View {
        let names = ["drvSeatHeatState": "主驾座椅", "astSeatHeatState": "副驾座椅",
                     "rlSeatHeatState": "左后座椅", "rrSeatHeatState": "右后座椅"]
        return DSInfoRow(names[key] ?? "座椅", value: KiaVehicleReading.seat(code))
    }

    @ViewBuilder private func flag(_ title: String, _ value: Bool?) -> some View {
        if let value { DSInfoRow(title, value: value ? "开启" : "关闭") }
    }

    private func positions(_ flags: [Bool]) -> String {
        zip(["左前", "右前", "左后", "右后"], flags).filter { $0.1 }.map { $0.0 }.joined(separator: "、")
    }

    private func openings(_ title: String, _ flags: [Bool?]) -> some View {
        let opened = positions(flags.map { $0 == true })
        let missing = positions(flags.map { $0 == nil })
        let details = [opened.isEmpty ? nil : "\(opened)未关", missing.isEmpty ? nil : "\(missing)未知"]
            .compactMap { $0 }.joined(separator: " · ")
        return DSInfoRow(title, value: details.isEmpty ? "全部关闭" : details, warning: !opened.isEmpty)
    }
}

struct VehicleReadingRows: View {
    let rows: [KiaVehicleReading]

    var body: some View {
        let technical = rows.filter(\.technical)
        let standard = rows.filter { !$0.technical }
        ForEach(standard) { row in reading(row) }
        if !technical.isEmpty {
            ForEach(technical) { row in reading(row) }
        }
        if rows.isEmpty { Text("暂无可识别的车辆信息").foregroundStyle(.secondary) }
    }

    private func reading(_ row: KiaVehicleReading) -> some View {
        DSInfoRow(
            row.title == KiaVehicleReading.socTitle ? KiaVehicleReading.rawBatteryLabel : row.title,
            value: row.technical && row.value.hasPrefix("含义待确认") ? "含义待确认" : row.value,
            symbol: row.warningIcon ?? row.activeIcon,
            warning: row.warningIcon != nil, active: row.activeIcon != nil
        )
    }
}

private struct VehicleEquipment: View {
    let profile: VehicleProfile
    var unavailableOnly = false

    private var groups: [(String, [KiaVehicleReading])] {
        [("车辆档案", KiaVehicleReading.profile(profile.basic.fields)),
         ("车载设备", KiaVehicleReading.profile(profile.device.fields)),
         ("车辆选装", KiaVehicleReading.profile(profile.option.fields)),
         ("联网服务", KiaVehicleReading.profile(profile.serviceOption.fields)),
         ("车辆功能", KiaVehicleReading.profile(profile.vehicleOption.fields)),
         ("车载终端与功能配置", KiaVehicleReading.additionalEquipment(profile))]
    }

    var body: some View {
        let sections = groups
        if unavailableOnly {
            let rows = sections.flatMap { $0.1 }.filter(\.isUnavailable)
            if !rows.isEmpty {
                DSInfoGroup {
                    DisclosureGroup {
                        ForEach(sections.indices, id: \.self) { index in
                            let entries = sections[index].1.filter(\.isUnavailable)
                            if !entries.isEmpty {
                                Text(sections[index].0).font(.subheadline.weight(.semibold)).padding(.top, DSSpacing.xs2_5)
                                VehicleReadingRows(rows: entries)
                            }
                        }
                    } label: {
                        DSInfoRow("本车不适用", value: "\(rows.count) 项", symbol: "minus.circle")
                    }
                }
            }
        } else {
            ForEach(sections.indices, id: \.self) { index in
                let rows = sections[index].1.filter { !$0.isUnavailable }
                if !rows.isEmpty {
                    DSInfoGroup(sections[index].0) { VehicleReadingRows(rows: rows) }
                }
            }
        }
    }
}

private extension KiaVehicleReading {
    var isUnavailable: Bool {
        ["不支持", "不可设置", "本车不适用", "无独立按钮", "不支持全开全关"].contains(value)
    }
}

private struct VehicleConfigurationView: View {
    @Bindable var vehicle: BBVehicle
    @Query(sort: \ClimatePreset.sortOrder) private var presets: [ClimatePreset]
    @Environment(\.modelContext) private var modelContext

    var body: some View {
        DSForm {
            OptionalFeaturesSection(bbVehicle: vehicle)
            ClimatePresetsSection(bbVehicle: vehicle, vehiclePresets: presets.filter { $0.vehicle?.id == vehicle.id })
        }
        .navigationTitle(vehicle.account?.brandEnum == .fake ? "模拟车辆配置" : "车辆配置")
        .navigationBarTitleDisplayMode(.inline)
    }
}
