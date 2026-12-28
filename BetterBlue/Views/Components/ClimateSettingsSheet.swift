import Accessibility
import BetterBlueKit
import SwiftData
import SwiftUI

struct ClimateSettingsSheet: View {
    typealias Level = KiaEngineReservation.TemperatureLevel
    let vehicle: BBVehicle
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var scenePhase
    @State private var options = ClimateOptions(preferredUnits: .celsius)
    @State private var level: Level
    @State private var sending = false
    @State private var stopping = false
    @State private var needsPIN = false
    @State private var confirming = false
    @State private var feedback = ""

    private let presetID: UUID?
    private let icon: String
    @State private var sceneName: String
    @State private var naming = false

    init(vehicle: BBVehicle, extreme: ClimateOptions.KiaExtreme? = nil, initial: ClimateOptions? = nil,
         preset: ClimatePreset? = nil, suggestedName: String = "", icon: String = "fan.fill") {
        self.vehicle = vehicle
        self.presetID = preset?.id
        self.icon = icon
        _sceneName = State(initialValue: suggestedName)
        var value = initial ?? ClimateOptions(preferredUnits: .celsius)
        if ![5, 10].contains(value.duration) { value.duration = 10 }
        _options = State(initialValue: value)
        _level = State(initialValue: extreme.map { $0 == .low ? Level.low : .high } ?? value.kiaSceneLevel)
    }

    private var rearAvailable: Bool { vehicle.sceneRearHeating ?? true }

    private var simulated: Bool { vehicle.account?.brandEnum == .fake }

    private var tint: Color {
        switch level {
        case .low: .cyan
        case .high: .orange
        case .celsius(let value): value > 22 ? .orange : .cyan
        }
    }

    var body: some View {
        PersistentModelGuard(model: vehicle) {
            NavigationStack {
                GeometryReader { geometry in
                    DSPage {
                        VStack(spacing: DSSpacing.xs) {
                            reportedStatus
                            cabin
                                .frame(height: min(306, max(150, geometry.size.height * 0.35)))
                                .accessibilityHidden(true)
                            Text("启动预览 · " + (simulated ? SimulatedClimate.startSummary(draft) : draft.kiaSceneSummary))
                                .dsText(DSTypography.caption, color: DSColor.textSecondary)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity)
                        climateSettings
                        accessories
                        if typeSize.isAccessibilitySize { actions }
                    }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if !typeSize.isAccessibilitySize { actions }
                }
                .navigationTitle(presetID != nil ? "编辑场景" : "本次启动")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("返回", systemImage: "chevron.left") { dismiss() }
                    }
                    if vehicle.showsClimateScenes {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button(presetID == nil ? "存为场景" : "保存") { naming = true }
                        }
                    }
                }
                .alert("保存场景", isPresented: $naming) {
                    TextField("场景名称", text: $sceneName)
                    Button("取消", role: .cancel) {}
                    Button("保存") { saveScene() }
                        .disabled(sceneName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } message: {
                    Text("保存设置不会启动车辆。")
                }
                .onChange(of: feedback) { _, text in
                    if !text.isEmpty { AccessibilityNotification.Announcement(text).post() }
                }
                .chinaPINPrompt($needsPIN, vehicle: vehicle)
                .disabled(sending)
                .alert(confirmationTitle, isPresented: $confirming) {
                    Button("取消", role: .cancel) {}
                    Button(stopping ? "确认停止" : "确认启动") { send() }
                } message: {
                    if simulated {
                        Text(stopping ? "只停止本地模拟引擎和空调。" : "只更新模拟车辆，不向实车发送指令。启动后需手动停止。\n\(SimulatedClimate.startSummary(draft))")
                    } else {
                        Text(stopping ? "将停止 \(vehicle.displayName) 的远程启动。" : confirmation)
                    }
                }
            }
            .interactiveDismissDisabled(sending)
            .presentationDetents([.large])
        }
    }

    private var reportedStatus: some View {
        let reported = vehicle.reportedAirOn.map { $0 ? "空调开启" : "空调关闭" } ?? "空调状态未知"
        let setPoint = vehicle.reportedSetPoint.map { " · 设定 \($0)" } ?? ""
        return Label((simulated ? "本地模拟 · " : "上次上报 · ") + reported + setPoint, systemImage: "fan.fill")
            .dsText(.subheadline, color: DSColor.textSecondary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var cabin: some View {
        GeometryReader { proxy in
            let height = proxy.size.height
            let width = min(proxy.size.width * 0.93, height * 350 / 455)
            ZStack {
                VehicleCabinArtwork(style: vehicle.cabinBodyStyle)
                    .frame(width: width, height: width * vehicle.cabinBodyStyle.height / 350)
                    .offset(y: -width * 16 / 350)
                    .brightness(0.035)
                    .accessibilityHidden(true)
                if options.climate {
                    airflow
                        .frame(width: width * 0.49, height: height * 0.56)
                        .offset(y: -height * 0.015)
                }
            }
            .frame(width: width, height: height)
            .clipped()
            .mask(LinearGradient(stops: [
                .init(color: .clear, location: 0), .init(color: .black, location: 0.20),
                .init(color: .black, location: 0.79), .init(color: .clear, location: 1)
            ], startPoint: .top, endPoint: .bottom))
            .frame(maxWidth: .infinity)
            if options.climate && options.defrost {
                defrostIndicator("windshield.front.and.heat.waves")
                    .position(x: proxy.size.width / 2, y: height * 0.15)
            }
            if options.climate && rearAvailable && options.rearDefrostEnabled {
                defrostIndicator("heat.waves")
                    .position(x: proxy.size.width / 2, y: height * 0.84)
            }
        }
    }

    private func defrostIndicator(_ icon: String) -> some View {
        Image(systemName: icon)
            .font(DSTypography.title)
            .foregroundStyle(DSColor.warning)
            .environment(\.colorScheme, .dark)
            .accessibilityHidden(true)
    }

    private var airflow: some View {
        let still = reduceMotion || scenePhase != .active || confirming || sending || naming || needsPIN
        return TimelineView(.animation(minimumInterval: 1.0 / 24, paused: still)) { timeline in
            let seconds = timeline.date.timeIntervalSinceReferenceDate
            let phase = still ? 0.5 : seconds.truncatingRemainder(dividingBy: 3.6) / 3.6
            Canvas { context, size in
                let h = size.height
                let w = size.width
                let stream = GraphicsContext.Shading.linearGradient(
                    Gradient(colors: [.clear, tint.opacity(0.5), .white.opacity(0.70), tint.opacity(0.3), .clear]),
                    startPoint: .zero, endPoint: CGPoint(x: 0, y: h))
                for index in 0...28 {
                    let u = CGFloat(index) / 28
                    let x = w * u
                    let center = pow(sin(u * .pi), 2)
                    let sway = sin(phase * 2 * .pi + u * 2) * 5
                    var path = Path()
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addCurve(to: CGPoint(x: x, y: h),
                                  control1: CGPoint(x: x - 16 + sway, y: h * 0.42),
                                  control2: CGPoint(x: x + 18 + sway, y: h * 0.58))
                    context.opacity = 0.16 + center * 0.84
                    context.stroke(path, with: stream, lineWidth: 0.8 + center * 0.65)
                    if !still {
                        let offset = (phase + u * 0.14).truncatingRemainder(dividingBy: 1)
                        context.opacity = center * sin(offset * .pi) * 0.65
                        context.stroke(path.trimmedPath(from: max(0, offset - 0.14), to: offset),
                                       with: stream, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                    }
                }
            }
        }
        .background(RadialGradient(colors: [tint.opacity(0.24), .clear], center: .center, startRadius: 0, endRadius: 95))
        .allowsHitTesting(false)
    }

    private var climateSettings: some View {
        DSCard(padding: DSSpacing.md) {
            VStack(spacing: DSSpacing.sm) {
                DSRow(icon: "fan", iconTint: options.climate ? DSColor.accent : DSColor.textSecondary,
                      title: "启动时开启空调", showsSeparator: options.climate) {
                    Toggle("启动时开启空调", systemImage: "thermometer.medium", isOn: $options.climate)
                        .labelsHidden()
                        .tint(DSColor.accent)
                }
                if options.climate {
                    ClimateTemperatureControl(temperature: $level)
                }
            }
        }
        .onChange(of: options.climate) {
            if !options.climate {
                options.defrost = false
                options.rearDefrostEnabled = false
            }
        }
        .onChange(of: level) { feedback = "" }
        .onChange(of: options) { feedback = "" }
    }

    private var accessories: some View {
        DSCard(padding: DSSpacing.md) {
            VStack(spacing: 0) {
                Label("启动时长", systemImage: "timer")
                    .dsText(DSTypography.rowLabel)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, DSSpacing.sm)
                ClimateChoiceLayout {
                    ForEach([5, 10], id: \.self) { minutes in
                        ClimateChoiceButton(title: "\(minutes) 分钟", isSelected: options.duration == minutes) {
                            options.duration = minutes
                        }
                    }
                }
                .sensoryFeedback(.selection, trigger: options.duration)
                .padding(.bottom, options.climate ? DSSpacing.xs : 0)
                if options.climate {
                    defrostRow("前挡除霜", "windshield.front.and.heat.waves", $options.defrost, separator: rearAvailable)
                    if rearAvailable {
                        defrostRow("后挡加热", "heat.waves", $options.rearDefrostEnabled, separator: false)
                    }
                }
                if simulated {
                    Text(SimulatedClimate.notice)
                        .dsText(DSTypography.caption, color: DSColor.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, DSSpacing.xs)
                }
            }
        }
    }

    private func defrostRow(_ title: String, _ icon: String, _ enabled: Binding<Bool>, separator: Bool) -> some View {
        DSRow(icon: icon, iconTint: enabled.wrappedValue ? DSColor.accent : DSColor.textSecondary,
              title: title, showsSeparator: separator) {
            Toggle(title, isOn: enabled)
                .labelsHidden()
                .tint(DSColor.accent)
        }
    }

    private var actions: some View {
        VStack(spacing: DSSpacing.xs) {
            if !feedback.isEmpty {
                Text(feedback)
                    .dsText(DSTypography.caption, color: DSColor.textSecondary)
                    .multilineTextAlignment(.center)
            }
            let layout = typeSize >= .xxLarge
                ? AnyLayout(VStackLayout(spacing: DSSpacing.xs))
                : AnyLayout(HStackLayout(spacing: DSSpacing.columnGap))
            layout {
                DSSecondaryButton("停止", systemImage: "stop.fill", isBusy: sending && stopping,
                                  isEnabled: vehicle.account != nil) {
                    stopping = true
                    confirming = true
                }
                .accessibilityLabel(simulated ? "停止本地模拟" : "停止远程启动")
                DSPrimaryButton(options.climate ? "仅本次启动" : "仅启动引擎",
                                systemImage: options.climate ? "fan.fill" : "power",
                                isBusy: sending && !stopping, isEnabled: vehicle.account != nil) {
                    stopping = false
                    confirming = true
                }
                .tint(DSColor.accent)
            }
            .multilineTextAlignment(.center)
        }
        .frame(maxWidth: 640)
        .padding(.horizontal, typeSize.isAccessibilitySize ? 0 : DSSpacing.pageMargin)
        .padding(.vertical, DSSpacing.sm)
        .frame(maxWidth: .infinity)
        .background(DSColor.canvas)
    }

    private var confirmationTitle: String {
        if simulated { return stopping ? "停止本地模拟？" : "模拟启动凯酷？" }
        return stopping ? "关闭远程启动" : "远程启动"
    }

    private var confirmation: String {
        "将远程启动发动机 · \(vehicle.displayName)\n\(draft.kiaSceneSummary)\n请确认车辆在室外通风处，车内无人及宠物。"
    }

    private var draft: ClimateOptions {
        var request = options
        if !rearAvailable || !request.climate { request.rearDefrostEnabled = false }
        if !request.climate { request.defrost = false }
        switch level {
        case .low: request.kiaExtreme = .low
        case .high: request.kiaExtreme = .high
        case .celsius(let c):
            request.kiaExtreme = nil
            request.temperature = .init(value: Double(c), units: .celsius)
        }
        return request
    }

    private func saveScene() {
        let name = sceneName.trimmingCharacters(in: .whitespacesAndNewlines)
        let saved = vehicle.safeClimatePresets
        guard !name.isEmpty, !saved.contains(where: { $0.id != presetID && $0.name == name }) else {
            feedback = "请使用不同的场景名称。"
            return
        }
        if let presetID {
            guard let preset = saved.first(where: { $0.id == presetID }) else {
                feedback = "该场景已移除，请返回重新选择。"
                return
            }
            let old = (preset.name, preset.climateOptions)
            var edited = draft
            // Editing another field must not erase a legacy, unavailable option.
            if simulated && edited.climate { edited.rearDefrost = preset.climateOptions.rearDefrost }
            preset.name = name
            preset.climateOptions = edited
            do { try context.save() }
            catch {
                (preset.name, preset.climateOptions) = old
                feedback = "场景未保存，请重试。"
                return
            }
        } else {
            let preset = ClimatePreset(name: name, iconName: icon, climateOptions: draft,
                                       isSelected: saved.isEmpty, vehicle: vehicle)
            preset.sortOrder = (saved.map(\.sortOrder).max() ?? -1) + 1
            context.insert(preset)
            do { try context.save() }
            catch {
                context.delete(preset)
                feedback = "场景未保存，请重试。"
                return
            }
        }
        AccessibilityNotification.Announcement("场景已保存").post()
        dismiss()
    }

    private func send() {
        guard !sending, let selected = BBVehicle.BindingIdentity(vehicle, in: context),
              let account = vehicle.account else { return }
        let request = draft
        let stopping = self.stopping
        sending = true
        feedback = ""
        Task {
            defer { sending = false }
            do {
                guard selected.matches(vehicle, in: context) else { return }
                let outcome: VehicleCommandOutcome
                if stopping { outcome = try await account.stopClimate(vehicle, modelContext: context) }
                else { outcome = try await account.startClimate(vehicle, options: request, modelContext: context) }
                guard selected.matches(vehicle, in: context) else { return }
                if account.brandEnum == .fake {
                    feedback = stopping ? "模拟引擎和空调已关闭" : "已模拟启动 · \(SimulatedClimate.startSummary(request))"
                    return
                }
                if vehicle.isChinaKia { return }
                feedback = outcome == .confirmed ? "车辆已确认指令" : "指令已受理，等待车辆回报"
            } catch let error as APIError where error.requiresChinaPINSetup { needsPIN = true }
            catch is CancellationError { return }
            catch { feedback = "操作未确认：\(error.localizedDescription)" }
        }
    }
}
