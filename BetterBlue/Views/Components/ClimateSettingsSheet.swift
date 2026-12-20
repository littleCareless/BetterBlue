import BetterBlueKit
import SwiftData
import SwiftUI

struct ClimateSettingsSheet: View {
    typealias Level = KiaEngineReservation.TemperatureLevel
    let vehicle: BBVehicle
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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

    private var rearAvailable: Bool {
        vehicle.cabinFeatureNames?.contains(KiaCabinFeature.rearWindow.rawValue) ?? true
    }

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
                        cabin
                            .frame(height: min(410, max(252, geometry.size.height - 340)))
                        climateSettings
                        accessories
                    }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) { actions }
                .navigationTitle(presetID != nil ? "编辑场景" : "本次启动")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("返回", systemImage: "chevron.left") { dismiss() }
                    }
                    if vehicle.isChinaKia {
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
                .chinaPINPrompt($needsPIN, vehicle: vehicle)
                .disabled(sending)
                .alert(stopping ? "关闭远程启动" : "远程启动", isPresented: $confirming) {
                    Button("取消", role: .cancel) {}
                    Button("确认") { send() }
                } message: {
                    Text(stopping ? "将停止 \(vehicle.displayName) 的远程启动。" : confirmation)
                }
            }
            .interactiveDismissDisabled(sending)
            .presentationDetents([.large])
        }
    }

    private var cabin: some View {
        VStack(spacing: DSSpacing.xxs) {
            HStack(spacing: DSSpacing.xs) {
                Image(systemName: "fan.fill")
                    .foregroundStyle(vehicle.reportedAirOn == true ? DSColor.accent : DSColor.textSecondary)
                Text(vehicle.reportedAirOn.map { $0 ? "空调已开启" : "空调已关闭" } ?? "暂无空调状态")
                    .dsText(DSTypography.rowLabel)
                if let reported = vehicle.reportedSetPoint {
                    Text("设定 \(reported)").dsText(DSTypography.numeric)
                }
                if vehicle.reportedAirOn != nil {
                    Text("上次上报").dsText(DSTypography.caption, color: DSColor.textSecondary)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            GeometryReader { proxy in
                let height = proxy.size.height
                let width = min(proxy.size.width * 0.93, height * 350 / 455)
                ZStack {
                    (UIImage(named: "car_sedan").map { Image(uiImage: $0) } ?? Image(systemName: "car.top.fill"))
                        .resizable()
                        .frame(width: width, height: width * 686 / 350)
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
                if options.defrost {
                    defrostIndicator("windshield.front.and.heat.waves")
                        .position(x: proxy.size.width / 2, y: height * 0.15)
                }
                if rearAvailable && options.rearDefrostEnabled {
                    defrostIndicator("heat.waves")
                        .position(x: proxy.size.width / 2, y: height * 0.84)
                }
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
        let still = reduceMotion || scenePhase != .active || confirming || sending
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
                        .sensoryFeedback(.selection, trigger: level)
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
                let title = options.climate ? "空调时长" : "启动时长"
                DSRow(icon: "timer", title: title, showsSeparator: options.climate) {
                    Picker(title, selection: $options.duration) {
                        ForEach([5, 10], id: \.self) { Text("\($0) 分钟").tag($0) }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .tint(DSColor.accent)
                }
                if options.climate {
                    defrostRow("前挡除霜", "windshield.front.and.heat.waves", $options.defrost, separator: rearAvailable)
                    if rearAvailable {
                        defrostRow("后挡加热", "heat.waves", $options.rearDefrostEnabled, separator: false)
                    }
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
            HStack(spacing: DSSpacing.columnGap) {
                DSSecondaryButton("停止", systemImage: "stop.fill", isBusy: sending && stopping,
                                  isEnabled: vehicle.account != nil) {
                    stopping = true
                    confirming = true
                }
                .accessibilityLabel("停止远程启动")
                DSPrimaryButton(options.climate ? "仅本次启动" : "仅启动引擎",
                                systemImage: options.climate ? "fan.fill" : "power",
                                isBusy: sending && !stopping, isEnabled: vehicle.account != nil) {
                    stopping = false
                    confirming = true
                }
                .tint(DSColor.accent)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: 640)
        .padding(.horizontal, DSSpacing.pageMargin)
        .padding(.vertical, DSSpacing.sm)
        .frame(maxWidth: .infinity)
        .background(DSColor.canvas)
    }

    private var confirmation: String {
        var items = [options.climate ? "空调 \(level.displayText)" : "仅启动引擎", "\(options.duration) 分钟"]
        if options.defrost { items.append("前除霜") }
        if rearAvailable && options.rearDefrostEnabled { items.append("后挡加热") }
        return "将远程启动发动机 · \(vehicle.displayName) · \(items.joined(separator: " · "))\n请确认车辆在室外通风处，车内无人及宠物。"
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
            preset.name = name
            preset.climateOptions = draft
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
        dismiss()
    }

    private func send() {
        guard let account = vehicle.account, !sending else { return }
        let request = draft
        sending = true
        feedback = ""
        Task {
            defer { sending = false }
            do {
                let outcome: VehicleCommandOutcome
                if stopping { outcome = try await account.stopClimate(vehicle, modelContext: context) }
                else { outcome = try await account.startClimate(vehicle, options: request, modelContext: context) }
                if vehicle.isChinaKia { return }
                feedback = outcome == .confirmed ? "车辆已确认指令" : "指令已受理，等待车辆回报"
            } catch let error as APIError where error.requiresChinaPINSetup { needsPIN = true }
            catch is CancellationError { return }
            catch { feedback = "操作未确认：\(error.localizedDescription)" }
        }
    }
}
