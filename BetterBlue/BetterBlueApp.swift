//
//  BetterBlueApp.swift
//  BetterBlue
//
//  Created by Mark Schmidt on 6/12/25.
//

import AppIntents
@preconcurrency import BackgroundTasks
import BetterBlueKit
import CloudKit
import SwiftData
import SwiftUI
import UserNotifications

extension Notification.Name {
    static let fakeAccountConfigurationChanged = Notification.Name("FakeAccountConfigurationChanged")
    static let selectVehicle = Notification.Name("SelectVehicle")
}

@main
struct BetterBlueApp: App {
    /// An opt-in, in-memory garage for on-device layout checks. Never open the
    /// persistent store, publish a fake car to widgets, or schedule a receipt check.
    static var offlineReview: Bool { BBAccount.offlineReview }

    @Environment(\.scenePhase) private var reservationPhase
    @AppStorage("profileAppearance", store: AppPreferences.local) private var appearance = "system"
    @AppStorage(KiaSplashDefaults.enabledKey, store: AppPreferences.local) private var splashEnabled = true
    @State private var showingSplash = BetterBlueApp.shouldShowLaunchSplash()
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    private static func shouldShowLaunchSplash() -> Bool {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        let bypassFlags = [
            "-SkipSplash", "-VehicleDay", "-VehicleNight", "-VehicleHomeBottom",
            "-VehicleEdgeCheck", "-VehicleImageCheck", "-TestCommandWatcher"
        ]
        if args.contains(where: { bypassFlags.contains($0) || $0.hasPrefix("k5-") }) {
            return false
        }
        #endif
        let defaults = AppPreferences.local
        if defaults.object(forKey: KiaSplashDefaults.enabledKey) == nil {
            return true
        }
        return defaults.bool(forKey: KiaSplashDefaults.enabledKey)
    }

    /// Holds the result of the container init — either the actual
    /// `ModelContainer` (success path) or a `String` describing why
    /// we couldn't build one. Replaces a `fatalError` that was
    /// observed crashing real TestFlight users one second after
    /// launch when `createSharedModelContainer()` happened to throw
    /// (transient iCloud availability, App Group container not
    /// ready yet, SQLite migration in progress, …). Crashing in
    /// that situation guaranteed every subsequent launch would
    /// crash too until the underlying condition cleared — bad UX
    /// when a polite error screen lets the user retry.
    enum ContainerResult {
        case ready(ModelContainer)
        case failed(String)
    }

    let containerResult: ContainerResult = {
        #if DEBUG
        if BetterBlueApp.offlineReview {
            do {
                let container = try ModelContainer(
                    for: BBVehicle.self, BBAccount.self, BBHTTPLog.self, ClimatePreset.self,
                    configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
                )
                let account = BBAccount(username: "demo@localhost", password: "", refreshToken: "",
                                        pin: "", brand: .fake, region: .china)
                let car = SimulatedK5.make(accountId: account.id)
                car.location = nil
                car.lastSuccessfulStatusFetch = .now
                let context = container.mainContext
                context.insert(account)
                context.insert(car)
                car.account = account
                try context.save()
                return .ready(container)
            } catch {
                return .failed("无法创建离线演示车库")
            }
        }
        #endif
        // Configure BetterBlueKit to use OSLog via AppLogger
        BBLogger.sink = OSLogSink.shared
        RemoteControlAuth.publishCurrentPreference()

        // Spin up the CloudKit sync monitor BEFORE creating the
        // container so we catch the initial `setup` event(s) that
        // fire as SwiftData wires up its NSPersistentCloudKitContainer.
        // Without this, the Diagnostics view shows "Last setup:
        // never" even on a healthy launch.
        Task { @MainActor in _ = CloudKitSyncMonitor.shared }

        do {
            let container = try createSharedModelContainer()
            appModelContainer = container

            // Configure the HTTP log sink manager with auto-detected device type
            let deviceType = HTTPLogSinkManager.detectMainAppDeviceType()
            HTTPLogSinkManager.shared.configure(with: container, deviceType: deviceType)

            // Order matters: purge zombie vehicles first so their cascaded
            // presets are removed, then drop duplicate accounts (their cars
            // and presets cascade with them), then collapse duplicate VINs
            // (which only considers vehicles that still have an account),
            // *then* sweep up any presets still left dangling (which can
            // happen independently via an interrupted delete on an earlier
            // schema).
            cleanupOrphanedVehicles(container: container)
            cleanupDuplicateAccounts(container: container)
            cleanupDuplicateVehicles(container: container)
            cleanupOrphanedClimatePresets(container: container)
            SimulatedK5.upgradeLegacyCars(in: container.mainContext)

            return .ready(container)
        } catch {
            BBLogger.error(.app, "Failed to create ModelContainer: \(error)")
            return .failed(error.localizedDescription)
        }
    }()

    var body: some Scene {
        WindowGroup {
            switch containerResult {
            case .ready(let container):
                let coveringHome = showingSplash && splashEnabled
                ZStack {
                    rootView(in: container)
                        .environment(\.launchSplashVisible, coveringHome)
                        .allowsHitTesting(!coveringHome)
                        .accessibilityHidden(coveringHome)
                    if coveringHome {
                        KiaSplashView {
                            showingSplash = false
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .ignoresSafeArea()
                        .zIndex(100)
                        .transition(.identity)
                    }
                }
                .defaultAppStorage(AppPreferences.local)
                .tint(DSColor.accent)
                .modifier(PhoneAppearanceSync(mode: appearance))
                .preferredColorScheme(appearance == "dark" ? .dark : appearance == "light" ? .light : nil)
                    .onAppear { AppContainer.current = container }
                    .onChange(of: reservationPhase, initial: true) { _, phase in
                        guard !Self.offlineReview else { return }
                        ReservationAutoCheck.shared.sceneChanged(phase)
                    }
                    #if DEBUG
                    .onAppear { runCommandWatcherSelfTest() }
                    .task {
                        guard !Self.offlineReview else { return }
                        let arguments = ProcessInfo.processInfo.arguments
                        let nccwOnly = arguments.contains("k5-nccw-probe")
                        if arguments.contains("k5-binding-check") {
                            let context = container.mainContext
                            let accounts = (try? context.fetch(FetchDescriptor<BBAccount>())) ?? []
                            let eligible = accounts.filter { $0.brandEnum == .kia && $0.regionEnum == .china }
                            var result = "EXPECTED_ONE_ACCOUNT"
                            if eligible.count == 1, let account = eligible.first {
                                result = await account.bindingCheckResult(context: context)
                            }
                            try? Data(result.utf8).write(to: URL.documentsDirectory
                                .appendingPathComponent("k5-binding-result.txt"), options: .atomic)
                        } else if arguments.contains("k5-nccw-native-check") {
                            await runNativeNccwCheck(in: container.mainContext)
                        } else if nccwOnly || arguments.contains("k5-phase-a-read") {
                            await runK5HandoffOnLaunch(in: container.mainContext, nccwOnly: nccwOnly)
                        }
                    }
                    #endif
                    .modifier(WindowDeepLinks(covered: coveringHome))
                    .modelContainer(container)
            case .failed(let reason):
                ContainerFailureView(reason: reason)
            }
        }
    }

    @ViewBuilder
    private func rootView(in container: ModelContainer) -> some View {
        #if DEBUG
        if Self.offlineReview {
            MainView()
        } else if ProcessInfo.processInfo.arguments.contains("-CheckSyncDiagnostics") {
            NavigationStack { DiagnosticInfoView() }
        } else if ProcessInfo.processInfo.arguments.contains("k5-nccw-score-ui") {
            let vehicles = (try? container.mainContext.fetch(FetchDescriptor<BBVehicle>())) ?? []
            let eligible = vehicles.filter {
                !$0.isHidden && $0.account?.brandEnum == .kia && $0.account?.regionEnum == .china
            }
            if eligible.count == 1, let vehicle = eligible.first {
                NavigationStack { SafetyScoreView(vehicle: vehicle) }
            } else {
                Text("未找到唯一的起亚中国车辆")
            }
        } else if ProcessInfo.processInfo.arguments.contains("k5-cpw-native-check") {
            let vehicles = (try? container.mainContext.fetch(FetchDescriptor<BBVehicle>())) ?? []
            let eligible = vehicles.filter {
                !$0.isHidden && $0.account?.brandEnum == .kia && $0.account?.regionEnum == .china
            }
            if eligible.count == 1, let vehicle = eligible.first {
                NavigationStack { KiaCpwSettingsView(vehicle: vehicle) }
            } else {
                Text("未找到唯一的起亚中国车辆")
            }
        } else if ProcessInfo.processInfo.arguments.contains("k5-nccw-capture") {
            let vehicles = (try? container.mainContext.fetch(FetchDescriptor<BBVehicle>())) ?? []
            let eligible = vehicles.filter {
                !$0.isHidden && $0.account?.brandEnum == .kia && $0.account?.regionEnum == .china
            }
            NccwHandoffCapture(vehicle: eligible.count == 1 ? eligible.first : nil)
        } else {
            MainView()
        }
        #else
        MainView()
        #endif
    }

    #if DEBUG
    @MainActor
    private func runNativeNccwCheck(in context: ModelContext) async {
        let vehicles = (try? context.fetch(FetchDescriptor<BBVehicle>())) ?? []
        let eligible = vehicles.filter {
            !$0.isHidden && $0.account?.brandEnum == .kia && $0.account?.regionEnum == .china
        }
        var results: [[String: Any]] = []
        if eligible.count == 1, let vehicle = eligible.first, let account = vehicle.account {
            let vin = vehicle.vin
            func read(_ endpoint: String, run: () async throws -> [String: Any]) async {
                var row: [String: Any] = ["endpoint": endpoint]
                do {
                    let evidence = try await run()
                    row["status"] = evidence.isEmpty ? "EMPTY_RESULT" : "PASS"
                    row["evidence"] = evidence
                } catch let failure as KiaNccwService.Failure {
                    row["status"] = "FAIL"
                    row["reason"] = failure.localizedDescription
                } catch {
                    row["status"] = "FAIL_TRANSPORT"
                    row["errorCode"] = (error as NSError).code
                }
                results.append(row)
            }
            await read("getSafeDrivingPoint") {
                guard let score = try await account.nccwScore(vin: vin) else { return [:] }
                let values: [String: Double?] = ["score": score.score, "userPercentile": score.userPercentile,
                    "vehiclePercentile": score.vehiclePercentile, "driverCount": score.driverCount,
                    "hours": score.drivingHours, "distanceKm": score.distance]
                return values.compactMapValues { $0 }.mapValues { $0 as Any }
            }
            await read("getSafeDrivingHistory") {
                let months = try await account.nccwHistory(vin: vin)
                return months.isEmpty ? [:] : ["months": months.map(\.label), "monthCount": months.count,
                    "hasDrivingHours": months.contains { $0.hours != nil }]
            }
            await read("getDiagnosisResult") {
                let systems = try await account.nccwDiagnosis(vin: vin)
                return systems.isEmpty ? [:] : ["systemCount": systems.count,
                    "normal": systems.filter { $0.stable == true }.count,
                    "abnormal": systems.filter { $0.stable == false }.count]
            }
        } else {
            results = [["status": "NOT_RUN", "eligibleVehicles": eligible.count]]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: [
            "capturedAt": ISO8601DateFormatter().string(from: Date()),
            "host": "nccw.hyundaibluelink.com.cn:8091",
            "results": results
        ], options: [.prettyPrinted, .sortedKeys]) else { return }
        try? data.write(to: URL.documentsDirectory.appendingPathComponent("k5-nccw-native-check.json"), options: .atomic)
    }

    @MainActor
    private func runK5HandoffOnLaunch(in context: ModelContext, nccwOnly: Bool) async {
        let vehicles = (try? context.fetch(FetchDescriptor<BBVehicle>())) ?? []
        let eligible = vehicles.filter { vehicle in
            !vehicle.isHidden && vehicle.account?.brandEnum == .kia && vehicle.account?.regionEnum == .china
        }
        let rows: [[String: Any]]
        if eligible.count == 1, let vehicle = eligible.first, let account = vehicle.account {
            rows = await account.runK5HandoffReads(vin: vehicle.vin, nccwOnly: nccwOnly)
        } else {
            rows = [["business": "prerequisites", "status": "NOT_RUN",
                     "reason": "Expected exactly one visible Kia China vehicle",
                     "eligibleVehicleCount": eligible.count]]
        }
        _ = try? APIDiagnosticsView.writeHandoffReport(rows)
    }

    /// 调试钩子：-TestCommandWatcher
    /// 用一个**已成立**的条件（车门已上锁）验证「轮询 → 状态确认 → 本地通知」链路，
    /// 不发送任何车辆命令。
    private func runCommandWatcherSelfTest() {
        guard !Self.offlineReview else { return }
        if ProcessInfo.processInfo.arguments.contains("-TestReservationReceipt"), let context = deepLinkContext {
            let cars = ((try? context.fetch(FetchDescriptor<BBVehicle>())) ?? []).filter { !$0.isHidden && $0.isChinaKia }
            guard cars.count == 1, let car = cars.first, let account = car.account else { return }
            Task { @MainActor in
                let center = UNUserNotificationCenter.current()
                let future = KiaReservationReceipt(scheduled: .now.addingTimeInterval(600), minutes: 5, submission: nil)
                let ids = ReservationNotice.identifiers(future)
                _ = await ReservationNotice.schedule(future, test: true)
                let pending = await center.pendingNotificationRequests().filter { ids.contains($0.identifier) }.count
                ReservationNotice.remove(future)
                let removed = await center.pendingNotificationRequests().allSatisfy { !ids.contains($0.identifier) }
                let soon = KiaReservationReceipt(scheduled: .now.addingTimeInterval(5), minutes: 5, submission: nil)
                _ = await ReservationNotice.schedule(soon, test: true)
                let schedule: String
                do {
                    let saved = try await account.fetchChinaEngineReservation(vin: car.vin, modelContext: context)
                    schedule = saved == nil ? "NO_DATA" : "PRESENT"
                } catch { schedule = "ERROR" }
                let receipt = car.offlinePages.load(ReservationNotice.key, as: KiaReservationReceipt.self)?.value
                let result = try? await account.checkReservationReceipt(receipt, car: car, context: context)
                try? await Task.sleep(for: .seconds(7))
                let delivered = await center.deliveredNotifications().contains {
                    ReservationNotice.identifiers(soon).contains($0.request.identifier)
                }
                let report: [String: Any] = ["time": ISO8601DateFormatter().string(from: Date()),
                    "scheduled": pending, "removed": removed, "delivered": delivered,
                    "reservation": schedule, "records": result?.evidence.rawValue ?? "ERROR"]
                try? JSONSerialization.data(withJSONObject: report).write(to:
                    URL.documentsDirectory.appendingPathComponent("reservation-receipt.json"), options: .atomic)
            }
            return
        }
        if ProcessInfo.processInfo.arguments.contains("-TestBackgroundReceipt"), let context = deepLinkContext {
            let cars = ((try? context.fetch(FetchDescriptor<BBVehicle>())) ?? []).filter { !$0.isHidden && $0.isChinaKia }
            guard cars.count == 1, let car = cars.first, let account = car.account else { return }
            _ = ReceiptExecution.run(car.regId) {
                do { try await Task.sleep(for: .seconds(10)) } catch { return }
                let background = UIApplication.shared.applicationState == .background
                let access = await account.checkReceiptAccess(vin: car.vin, context: context)
                guard !Task.isCancelled else { return }
                let center = UNUserNotificationCenter.current()
                let id = UUID().uuidString
                let content = UNMutableNotificationContent()
                content.title = "后台通知自检"
                content.body = "仅测试回执查询与通知，未启动车辆"
                try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
                try? await Task.sleep(for: .seconds(2))
                let delivered = await center.deliveredNotifications().contains { $0.request.identifier == id }
                let report: [String: Any] = ["records": access, "background": background,
                    "stillBackground": UIApplication.shared.applicationState == .background,
                    "delivered": delivered, "time": ISO8601DateFormatter().string(from: Date())]
                try? JSONSerialization.data(withJSONObject: report).write(to:
                    URL.documentsDirectory.appendingPathComponent("kia-background.json"), options: .atomic)
            }
            return
        }
        if ProcessInfo.processInfo.arguments.contains("-TestKiaNotice") {
            Task { @MainActor in
                let center = UNUserNotificationCenter.current()
                let id = UUID().uuidString
                let content = UNMutableNotificationContent()
                content.title = "远程启动通知自检"
                content.body = "仅测试本机通知，未发送车辆指令"
                let request = UNNotificationRequest(identifier: id, content: content, trigger: nil)
                try? await center.add(request)
                try? await Task.sleep(for: .seconds(5))
                let delivered = await center.deliveredNotifications().contains { $0.request.identifier == id }
                let settings = await center.notificationSettings()
                var access = "NOT_RUN"
                if let context = deepLinkContext {
                    let cars = ((try? context.fetch(FetchDescriptor<BBVehicle>())) ?? []).filter { !$0.isHidden && $0.isChinaKia }
                    if cars.count == 1, let car = cars.first, let account = car.account {
                        access = await account.checkReceiptAccess(vin: car.vin, context: context)
                    }
                }
                let report: [String: Any] = ["records": access, "time": ISO8601DateFormatter().string(from: Date()),
                    "localDelivered": delivered, "permission": settings.authorizationStatus.rawValue,
                    "remoteRegistered": UIApplication.shared.isRegisteredForRemoteNotifications]
                try? JSONSerialization.data(withJSONObject: report).write(to:
                    URL.documentsDirectory.appendingPathComponent("kia-notice-test.json"), options: .atomic)
            }
            return
        }
        guard ProcessInfo.processInfo.arguments.contains("-TestCommandWatcher") else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(6))
            guard let context = deepLinkContext else {
                BBLogger.error(.app, "[WatcherTest] no context")
                return
            }
            guard let vehicle = (try? context.fetch(FetchDescriptor<BBVehicle>()))?.first else {
                BBLogger.error(.app, "[WatcherTest] no vehicle")
                return
            }
            BBLogger.info(.app, "[WatcherTest] starting watcher for \(vehicle.displayName)")
            CommandCompletionWatcher.watch(
                vehicle: vehicle,
                modelContext: context,
                expected: { $0.lockStatus == .locked },   // 当前已成立
                successTitle: "车辆已上锁",
                successBody: "\(vehicle.displayName)（自检）",
                initialDelaySeconds: 1,
                pollIntervalSeconds: 2,
                timeoutSeconds: 20
            )
        }
    }

    private var deepLinkContext: ModelContext? {
        if case .ready(let container) = containerResult {
            return container.mainContext
        }
        return nil
    }
    #endif
}

// Keep the prompt in the window that received the URL. The App's scenePhase
// aggregates all windows, even when this window is in the background.
private struct WindowDeepLinks: ViewModifier {
    private static let offlineReview = BetterBlueApp.offlineReview
    let covered: Bool
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var phase
    @State private var climate = ClimateLinkGate()

    func body(content: Content) -> some View {
        let prompt = climate.pending
        return content
            .onOpenURL { url in
                guard !Self.offlineReview else { return }
                handleDeepLink(url)
            }
            .onChange(of: phase, initial: true) { _, next in climate.sceneChanged(next) }
            .onDisappear { climate.cancel() }
            .alert(prompt?.selection == nil ? "启动链接已失效" : "确认远程启动发动机？",
                   isPresented: Binding(
                       get: { phase == .active && !covered && prompt != nil },
                       set: { if !$0, let prompt { climate.presentationEnded(prompt.id) } }
                   ), presenting: prompt) { prompt in
                if prompt.selection != nil {
                    Button("取消", role: .cancel) { climate.dismiss(prompt.id) }
                    Button("确认启动发动机", role: .destructive) {
                        climate.confirm(prompt.id, in: context)
                    }
                } else {
                    Button("好", role: .cancel) { climate.dismiss(prompt.id) }
                }
            } message: { prompt in
                if let choice = prompt.selection {
                    Text("\(choice.vehicleName)（车架号末六位 \(prompt.link.vin.suffix(6))）· \(choice.presetName)\n\(choice.summary)\n请确认车辆在室外通风处，车内无人及宠物。")
                } else {
                    Text("请在应用内重新选择车辆和空调场景，未发送指令。")
                }
            }
    }

    private func handleDeepLink(_ url: URL) {
        if let profile = ChinaBrandProfile.matching(url) {
            // Viewer links only open the app. Never trust external query parameters as commands.
            BBLogger.info(.app, "Opened \(profile.displayName) viewer")
            return
        }
        guard url.scheme == "betterblue" else { return }

        if url.host == "vehicle" {
            climate.dismiss()
            NotificationCenter.default.post(name: .selectVehicle, object: VehicleHomeLink(url))
        } else if let link = LegacyClimateLink(url) {
            climate.open(link, in: context)
        }
    }
}

/// A widget opens a confirmation sheet. A link never supplies an action to send.
/// VIN-only notifications from older releases must resolve unambiguously, even
/// when one of the matching accounts has hidden its copy of the vehicle.
struct VehicleHomeLink {
    let vin: String
    let vehicleID: UUID?
    let accountID: UUID?
    let control: String?

    init?(notificationVIN vin: String) {
        guard !vin.isEmpty else { return nil }
        self.vin = vin
        vehicleID = nil
        accountID = nil
        control = nil
    }

    init?(_ url: URL) {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme == "betterblue", parts.host == "vehicle", parts.path.hasPrefix("/"),
              parts.user == nil, parts.password == nil, parts.port == nil, parts.fragment == nil else { return nil }
        let vin = String(parts.path.dropFirst())
        let items = parts.queryItems ?? []
        guard !vin.isEmpty, vin.count <= 128,
              vin.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }),
              Set(items.map(\.name)).count == items.count,
              items.allSatisfy({ ["vehicleID", "accountID", "control"].contains($0.name) && $0.value?.isEmpty == false })
        else { return nil }
        func item(_ key: String) -> String? { items.first { $0.name == key }?.value }
        if item("vehicleID") != nil || item("accountID") != nil {
            guard let vehicle = item("vehicleID").flatMap(UUID.init(uuidString:)),
                  let owner = item("accountID").flatMap(UUID.init(uuidString:)) else { return nil }
            vehicleID = vehicle
            accountID = owner
        } else {
            vehicleID = nil
            accountID = nil
        }
        self.vin = vin
        control = item("control")
    }

    @MainActor func resolve(in context: ModelContext) -> BBVehicle? {
        let requested = vin
        var descriptor: FetchDescriptor<BBVehicle>
        if let id = vehicleID {
            descriptor = FetchDescriptor(predicate: #Predicate { $0.id == id })
        } else {
            descriptor = FetchDescriptor(predicate: #Predicate { $0.vin == requested })
        }
        descriptor.fetchLimit = 2
        guard let matches = try? context.fetch(descriptor), matches.count == 1,
              let car = matches.first, car.isLive, !car.isHidden, car.vin == requested,
              car.modelContext === context, let owner = car.account, owner.modelContext === context,
              !owner.isDeleted, owner.id == car.accountId,
              accountID == nil || owner.id == accountID else { return nil }
        return car
    }
}

/// The old Control Center sender always supplied a preset ID. Its optional
/// display strings are untrusted and must never describe the actual command.
private struct LegacyClimateLink {
    let vin: String
    let presetID: UUID

    init?(_ url: URL) {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme == "betterblue", parts.host == "startClimate",
              parts.user == nil, parts.password == nil, parts.port == nil, parts.fragment == nil,
              parts.path.hasPrefix("/"), let items = parts.queryItems,
              items.allSatisfy({ ["presetId", "presetName", "presetIcon"].contains($0.name) }) else { return nil }
        let vin = String(parts.path.dropFirst())
        let ids = items.filter { $0.name == "presetId" }
        guard !vin.isEmpty, vin.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }),
              ids.count == 1, let value = ids.first?.value, let id = UUID(uuidString: value) else { return nil }
        self.vin = vin
        presetID = id
    }

    // No SwiftData objects in the alert. Re-read the binding before starting
    // authentication and again before the authenticated write.
    struct Selection: Equatable {
        let vehicleID, accountID: UUID
        let vehicleRow, accountRow: PersistentIdentifier
        let registration, loginKey: String
        let region: Region
        let vehicleName: String
        let presetRow: PersistentIdentifier?
        let presetName, presetIcon: String
        let options: ClimateOptions

        var summary: String {
            if region == .china { return options.kiaSceneSummary }
            return options.climate ? "启动发动机并开启空调" : "仅启动发动机"
        }
    }

    @MainActor
    func resolve(in context: ModelContext) -> (selection: Selection, vehicle: BBVehicle, account: BBAccount)? {
        let vin = self.vin
        let descriptor = FetchDescriptor<BBVehicle>(predicate: #Predicate { $0.vin == vin })
        guard let cars = try? context.fetch(descriptor), cars.count == 1, let car = cars.first,
              car.isLive, car.modelContext === context, car.vin == vin, !car.isHidden,
              !car.regId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let account = car.account, !account.isDeleted, account.modelContext === context,
              account.id == car.accountId, account.safeVehicles.contains(where: { $0 === car }),
              !account.isSimulatedAccount, account.brand == account.brandEnum.rawValue,
              account.region == account.regionEnum.rawValue,
              (!account.requiresChinaManualRefresh && account.regionEnum != .china)
                  || account.canUseChinaServices else { return nil }

        let presets = car.safeClimatePresets
        let preset: ClimatePreset?
        if presetID == car.id {
            // ClimatePresetEntity only emits this synthetic ID for a car with no saved scenes.
            guard presets.isEmpty else { return nil }
            preset = nil
        } else {
            let matches = presets.filter {
                !$0.isDeleted && $0.modelContext === context && $0.vehicle === car && $0.id == presetID
            }
            guard matches.count == 1 else { return nil }
            preset = matches[0]
        }
        let selection = Selection(
            vehicleID: car.id, accountID: account.id,
            vehicleRow: car.persistentModelID, accountRow: account.persistentModelID,
            registration: car.regId, loginKey: account.loginKey, region: account.regionEnum,
            vehicleName: car.displayName, presetRow: preset?.persistentModelID,
            presetName: preset?.name ?? "默认预设", presetIcon: preset?.iconName ?? "fan",
            options: preset?.climateOptions ?? ClimateOptions(preferredUnits: AppSettings.shared.preferredTemperatureUnit)
        )
        return (selection, car, account)
    }
}

@MainActor
@Observable
private final class ClimateLinkGate {
    struct Prompt: Identifiable {
        let id = UUID()
        let link: LegacyClimateLink
        let selection: LegacyClimateLink.Selection?
    }

    private static weak var owner: ClimateLinkGate?
    private(set) var pending: Prompt?
    private var active = false
    private var submission: Task<Void, Never>?

    func open(_ link: LegacyClimateLink, in context: ModelContext) {
        guard Self.owner == nil, !BetterBlueApp.offlineReview else { return }
        Self.owner = self
        pending = Prompt(link: link, selection: link.resolve(in: context)?.selection)
    }

    // SwiftUI can reset the binding as part of the button action. Give the
    // action this turn to consume its token, and never clear a newer prompt.
    func presentationEnded(_ id: UUID) {
        Task { @MainActor in dismiss(id) }
    }

    func dismiss(_ id: UUID? = nil) {
        guard pending != nil, id == nil || id == pending?.id else { return }
        pending = nil
        Self.owner = nil
    }

    func sceneChanged(_ phase: ScenePhase) {
        active = phase == .active
        if phase == .background { cancel() }
    }

    func cancel() {
        active = false
        dismiss()
        submission?.cancel()
    }

    private func checked(_ prompt: Prompt, in context: ModelContext) throws -> (BBVehicle, BBAccount) {
        try Task.checkCancellation()
        guard active, UIApplication.shared.applicationState == .active,
              UIApplication.shared.isProtectedDataAvailable, !BetterBlueApp.offlineReview else { throw CancellationError() }
        // A preset edited in another context can still have its old values in
        // the main context's loaded relationship. Check both views of the store.
        guard let approved = prompt.selection,
              let current = prompt.link.resolve(in: context), current.selection == approved,
              prompt.link.resolve(in: ModelContext(context.container))?.selection == approved else {
            throw APIError(message: "车辆或空调场景已变更，请重新选择。")
        }
        return (current.vehicle, current.account)
    }

    func confirm(_ id: UUID, in context: ModelContext) {
        guard let prompt = pending, prompt.id == id, let choice = prompt.selection, active else { return }
        pending = nil
        submission = Task { @MainActor in
            defer { submission = nil; Self.owner = nil }
            let vin = prompt.link.vin
            do {
                let (vehicle, account) = try checked(prompt, in: context)
                try await account.startClimate(
                    vehicle, options: choice.options, modelContext: context,
                    presetName: choice.presetName, presetIcon: choice.presetIcon,
                    preflight: { _ = try self.checked(prompt, in: context) }
                )
                // BBAccount owns China receipts. Never poll China vehicle status.
                guard choice.region != .china, !Task.isCancelled, vehicle.isLive,
                      vehicle.account === account, vehicle.regId == choice.registration,
                      !account.isDeleted, account.modelContext === context,
                      !account.requiresChinaManualRefresh, !account.isSimulatedAccount else { return }
                CommandCompletionWatcher.watch(
                    vehicle: vehicle,
                    modelContext: context,
                    expected: { $0.climateStatus.airControlOn },
                    successTitle: "车辆已启动",
                    successBody: "\(choice.vehicleName)：\(choice.presetName)",
                    timeoutBody: "命令已发送，但车辆暂未回报启动状态"
                )
            } catch is CancellationError {
                return
            } catch {
                AppLogger.app.error("DeepLink: Failed to start climate: \(error)")
                if let apiError = error as? APIError,
                   apiError.errorType == .statusVerificationTimeout {
                    // 命令已被接受，只是车机还没回报：不能当失败
                    CommandNotification.pending(
                        "空调命令已发送",
                        "车辆暂未回报状态，请稍后手动刷新车况",
                        vin: vin
                    )
                } else {
                    CommandNotification.failure(
                        "启动空调失败",
                        error.localizedDescription,
                        vin: vin
                    )
                }
            }
        }
    }
}

@MainActor
class AppDelegate: UIResponder, UIApplicationDelegate, UNUserNotificationCenterDelegate {

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        if BetterBlueApp.offlineReview { return true }
        ReservationAutoCheck.shared.register()
        NotificationCenter.default.addObserver(
            self, selector: #selector(showCommandRejection(_:)), name: .kiaCommandRejected, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(showTransmission(_:)), name: .kiaCommandSent, object: nil
        )
        ReceiptExecution.run = { registration, operation in
            let window = BackgroundTask(name: "BetterBlue.startReceipt")
            let task = Task { @MainActor in
                defer { window.end() }
                guard !Task.isCancelled else { return }
                await KiaVehicleHTTP.$receiptRegistration.withValue(window.isActive ? registration : nil) {
                    await operation()
                }
            }
            window.onExpiration = { task.cancel() }
            return task
        }
        ReceiptExecution.notify = { [weak self] title, result, detail in await self?.commandResult(title, result, detail) }
        UNUserNotificationCenter.current().delegate = self
        SystemDiagnostics.shared.start()
        SyncBackgroundGuard.shared.start()

        // Request notification permissions and register for remote notifications
        Task {
            #if DEBUG
            // 调试启动参数：-SkipNotificationPrompt 跳过通知授权弹窗（用于 UI 自动化验证）
            guard !ProcessInfo.processInfo.arguments.contains("-SkipNotificationPrompt") else { return }
            #endif
            let notificationCenter = UNUserNotificationCenter.current()
            let granted = try? await notificationCenter.requestAuthorization(options: [.alert, .sound, .badge])
            AppLogger.push.info("AppDelegate: Notification permissions granted: \(granted ?? false)")

            // Register for remote notifications to receive background wakeups
            application.registerForRemoteNotifications()
        }

        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        let tokenString = deviceToken.map { String(format: "%02x", $0) }.joined()
        AppLogger.push.info("APNs device token received")
        LiveActivityManager.shared.setDeviceToken(tokenString)

        // Kia registration is explicit in 提醒设置. Receiving an Apple token never contacts a vehicle.
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        #if DEBUG
        print("APNs registration failed", (error as NSError).domain, (error as NSError).code, error.localizedDescription)
        #endif
        AppLogger.push.error("Failed to register for remote notifications: \(error)")
    }

    // Handle background push notifications for Live Activity wakeup
    func application(
        _ application: UIApplication,
        didReceiveRemoteNotification userInfo: [AnyHashable: Any],
        fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
    ) {
        if BetterBlueApp.offlineReview { completionHandler(.noData); return }
        AppLogger.push.info("Received remote notification")
        // Taken here, synchronously, where background time is still
        // guaranteed. Pushes are when the app runs in the background, and
        // CloudKit writes to the App Group store for a while after each
        // one; a write still under way when the app is suspended gets it
        // killed (0xdead10cc). Keep the app awake until it's done, within
        // the ~30 s a push allows.
        let backgroundTask = BackgroundTask(name: "BetterBlue.push")
        let deadline = ContinuousClock.now + .seconds(25)

        if userInfo["liveActivityWakeup"] != nil {
            AppLogger.push.info("Processing Live Activity wakeup push")
            Task {
                await LiveActivityManager.shared.handleWakeupPush()
                // The wakeup's save sets off a CloudKit export.
                await CloudKitSyncMonitor.shared.waitUntilIdle(deadline: deadline)
                completionHandler(.newData)
                backgroundTask.end()
            }
        } else if CKNotification(fromRemoteNotificationDictionary: userInfo) != nil {
            // A change from another device: Core Data imports it, though
            // not at once — stay awake until it has.
            Task {
                await CloudKitSyncMonitor.shared.waitForImport(deadline: deadline)
                completionHandler(.newData)
                backgroundTask.end()
            }
        } else if let kia = KiaPushPayload(userInfo) {
            // Visible APNs alerts already use the system presentation path.
            if !kia.hasAlert, kia.title != nil || kia.body != nil {
                if UIApplication.shared.applicationState == .active, Self.presentResult(kia) {
                    completionHandler(.newData)
                    backgroundTask.end()
                    return
                }
                CommandNotification.post(
                    title: kia.title ?? "车辆通知",
                    body: kia.body ?? "",
                    isError: false
                )
            }
            completionHandler(.newData)
            backgroundTask.end()
        } else {
            completionHandler(.noData)
            backgroundTask.end()
        }
    }

    // Allow notifications to show when app is in foreground
    private static func presentResult(_ payload: KiaPushPayload) -> Bool {
        guard payload.action == "roa", payload.title != nil || payload.body != nil else { return false }
        return presentAlert(title: payload.title ?? "远程操作结果", message: payload.body)
    }

    @objc private func showCommandRejection(_ notification: Notification) {
        guard let error = notification.object as? APIError else { return }
        _ = Self.presentAlert(title: error.isKiaBatteryProtection ? "电池放电保护" : "远程控制", message: error.message)
    }

    private weak var transmissionToast: UIView?

    private func commandResult(_ title: String, _ result: String, _ detail: String?) async {
        var message: String
        switch result {
        case "SUCCESS": message = "服务端记录显示「\(title)」成功"
        case "FAIL": message = "服务端记录显示「\(title)」失败"
        case "TIMEOUT": message = "未及时收到「\(title)」结果，请核对车辆状态"
        default: message = "无法查询「\(title)」结果，请核对车辆状态"
        }
        if let detail, !detail.isEmpty { message += "\n" + detail }
        let content = UNMutableNotificationContent()
        content.title = "远程控制结果"
        if result == "FAIL" { content.userInfo["commandFailure"] = true }
        content.body = message
        content.sound = .default
        let request = UNNotificationRequest(identifier: "start-" + UUID().uuidString, content: content, trigger: nil)
        do { try await UNUserNotificationCenter.current().add(request) }
        catch { AppLogger.push.error("无法提交启动结果通知") }
        if result == "FAIL", Self.presentAlert(title: "远程控制失败", message: message) { return }
        showTransmission(Notification(name: .kiaCommandSent, object: message))
    }

    @objc private func showTransmission(_ notification: Notification) {
        guard let message = notification.object as? String,
              let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive })?.keyWindow else { return }
        transmissionToast?.removeFromSuperview()
        let reduceTransparency = UIAccessibility.isReduceTransparencyEnabled
        let toast = UIVisualEffectView(effect: reduceTransparency ? nil : UIGlassEffect(style: .regular))
        if reduceTransparency { toast.backgroundColor = UIColor(DSColor.surface) }
        if reduceTransparency || window.traitCollection.accessibilityContrast == .high {
            toast.layer.borderWidth = 0.5
            toast.layer.borderColor = UIColor(DSColor.glassHighContrastStroke).resolvedColor(with: window.traitCollection).cgColor
        }
        let label = UILabel()
        label.text = message
        label.textAlignment = .center
        label.font = .preferredFont(forTextStyle: .subheadline)
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 0
        toast.isUserInteractionEnabled = false
        toast.layer.cornerCurve = .continuous
        toast.layer.cornerRadius = DSRadius.card
        toast.clipsToBounds = true
        window.addSubview(toast)
        toast.contentView.addSubview(label)
        toast.translatesAutoresizingMaskIntoConstraints = false
        label.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            toast.centerXAnchor.constraint(equalTo: window.centerXAnchor),
            toast.topAnchor.constraint(equalTo: window.safeAreaLayoutGuide.topAnchor, constant: 12),
            toast.widthAnchor.constraint(lessThanOrEqualTo: window.widthAnchor, constant: -32),
            label.leadingAnchor.constraint(equalTo: toast.contentView.leadingAnchor, constant: 16),
            label.trailingAnchor.constraint(equalTo: toast.contentView.trailingAnchor, constant: -16),
            label.topAnchor.constraint(equalTo: toast.contentView.topAnchor, constant: 12),
            label.bottomAnchor.constraint(equalTo: toast.contentView.bottomAnchor, constant: -12)
        ])
        transmissionToast = toast
        UIAccessibility.post(notification: .announcement, argument: message)
        UIView.animate(withDuration: 0.25, delay: 3, options: []) {
            toast.alpha = 0
        } completion: { _ in toast.removeFromSuperview() }
    }

    private static func presentAlert(title: String, message: String?) -> Bool {
        guard
              let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive }),
              var host = scene.keyWindow?.rootViewController else { return false }
        while let presented = host.presentedViewController { host = presented }
        guard !(host is UIAlertController), !host.isBeingDismissed, host.viewIfLoaded?.window != nil else { return false }
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "好", style: .default))
        host.present(alert, animated: true)
        return true
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping @Sendable (UNNotificationPresentationOptions) -> Void
    ) {
        let request = notification.request
        guard request.trigger is UNPushNotificationTrigger,
              let payload = KiaPushPayload(request.content.userInfo), payload.action == "roa" else {
            completionHandler([.banner, .sound, .badge])
            return
        }
        Task { @MainActor in
            completionHandler(Self.presentResult(payload) ? [] : [.banner, .sound, .badge])
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let request = response.notification.request
        if request.identifier.hasPrefix("start-"), request.content.userInfo["commandFailure"] as? Bool == true {
            let body = request.content.body
            Task { @MainActor in
                _ = Self.presentAlert(title: "远程控制失败", message: body)
            }
            completionHandler()
            return
        }
        if !(request.trigger is UNPushNotificationTrigger), request.identifier.hasPrefix("reservation-") {
            UserDefaults.standard.set(request.identifier, forKey: "pendingReservationNotification")
            completionHandler()
            return
        }
        // Handle notification tap - navigate to vehicle if VIN provided.
        // Project the Sendable bits out before crossing the actor
        // boundary — `UNNotificationResponse` itself isn't Sendable.
        if let vin = response.notification.request.content.userInfo["vin"] as? String {
            Task { @MainActor in
                guard !BetterBlueApp.offlineReview else { return }
                NotificationCenter.default.post(name: .selectVehicle, object: vin)
            }
        }
        completionHandler()
    }
}

/// A `UIApplication` background task: asks for background time on
/// creation and gives it back on `end()` — or when the time runs out,
/// which iOS requires to happen right away. Safe to end more than once.
@MainActor
final class BackgroundTask {
    var onExpiration: (@MainActor () -> Void)?
    private var identifier: UIBackgroundTaskIdentifier = .invalid

    /// False once ended, expired, or if iOS refused the task.
    var isActive: Bool { identifier != .invalid }

    init(name: String) {
        identifier = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            MainActor.assumeIsolated {
                self?.onExpiration?()
                self?.end()
            }
        }
    }

    func end() {
        onExpiration = nil
        guard identifier != .invalid else { return }
        UIApplication.shared.endBackgroundTask(identifier)
        identifier = .invalid
    }
}

/// Keeps the app awake while CloudKit sync writes to the App Group
/// store, whatever set the sync off. The push handler and
/// `MainView.finishStoreWorkBeforeSuspension` each cover one way the app
/// comes to be running in the background; sync also runs when iOS
/// decides to start Core Data's own scheduled activity, with no call
/// into the app at all. A store write still under way at suspension gets
/// the app killed (0xdead10cc), so hold a background task for as long as
/// a sync event is in flight. iOS caps how long that can be: a sync that
/// outlasts the task (a new device's first import) is still exposed.
@MainActor
final class SyncBackgroundGuard {
    static let shared = SyncBackgroundGuard()

    private var task: BackgroundTask?
    private var release: Task<Void, Never>?
    /// How long to hold on after sync goes idle. Imports and the exports
    /// they set off run back to back; this bridges the gaps.
    private static let idleGrace: Duration = .seconds(1)

    func start() {
        CloudKitSyncMonitor.shared.onSyncActivity = { [weak self] inFlight in
            self?.syncActivityChanged(inFlight: inFlight)
        }
    }

    private func syncActivityChanged(inFlight: Bool) {
        release?.cancel()
        release = nil
        if inFlight {
            // A task iOS already expired is no use: take a new one.
            if task?.isActive != true {
                task = BackgroundTask(name: "BetterBlue.cloudKitSync")
            }
        } else {
            release = Task { [weak self] in
                try? await Task.sleep(for: Self.idleGrace)
                guard !Task.isCancelled else { return }
                self?.task?.end()
                self?.task = nil
            }
        }
    }
}

/// Shown when `createSharedModelContainer()` throws at launch.
/// Used to be a `fatalError`, which guaranteed the app would
/// crash one second after launch every time until the underlying
/// condition cleared. A polite error screen with a retry button
/// is a much better failure mode — the user can at least kill +
/// relaunch the app explicitly once they fix whatever was wrong
/// (e.g. signed back into iCloud), and the bug report sent in
/// from this screen is more actionable than a SIGTRAP.
struct ContainerFailureView: View {
    let reason: String

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "exclamationmark.icloud.fill")
                .font(.system(size: 56))
                .foregroundStyle(.orange)
            Text("无法加载数据")
                .font(.title2)
                .fontWeight(.semibold)
            Text("驰弦无法打开本机数据，请尝试重新登录 iCloud 或重启设备。")
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            // Surface the raw error so the user can include it in a
            // bug report. Read-only, selectable, monospaced so we
            // recognize it instantly when it lands in our inbox.
            ScrollView {
                Text(reason)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            .frame(maxHeight: 160)
            .padding(12)
            .background(Color.secondary.opacity(0.08))
            .clipShape(DSRadius.rounded(DSRadius.inset))

            Button {
                exit(0)
            } label: {
                Text("退出")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
        }
        .padding(24)
    }
}

/// AppDelegate 需要访问 ModelContainer，但 containerResult 是 App 的实例属性。
/// 用一个 MainActor 隔离的持有者桥接。
@MainActor
enum AppContainer {
    static var current: ModelContainer?
}

// MARK: - 命令结果本地通知
//
// 深链（快捷指令 / 小组件 / 控制中心）触发的命令运行时，App 通常不在前台，
// 用户看不到任何 UI 反馈。这里用本地通知把结果送达。
// 复用 AppDelegate 已注册的 UNUserNotificationCenter（前台也会出横幅）。

enum CommandNotification {
    /// 发一条命令结果通知。前台/后台都会显示（AppDelegate 已设 willPresent → .banner）。
    static func post(title: String, body: String, isError: Bool, vin: String? = nil) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        // 不使用 .defaultCritical（需额外 entitlement）；错误用标准提示音即可
        content.sound = .default
        if let vin { content.userInfo["vin"] = vin }

        // 立即送达：1 秒后触发，避免与命令回调同一 runloop 造成丢弃
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        let request = UNNotificationRequest(
            identifier: "cmd-\(UUID().uuidString)",
            content: content,
            trigger: trigger
        )
        UNUserNotificationCenter.current().add(request) { error in
            if let error {
                BBLogger.error(.app, "CommandNotification: add failed: \(error)")
            } else {
                BBLogger.info(.app, "CommandNotification: delivered [\(title)] \(body)")
            }
        }
    }

    /// 成功
    static func success(_ title: String, _ body: String, vin: String? = nil) {
        post(title: title, body: body, isError: false, vin: vin)
    }

    /// 失败
    static func failure(_ title: String, _ body: String, vin: String? = nil) {
        post(title: title, body: body, isError: true, vin: vin)
    }

    /// 命令已发出但车机未回报（既非成功也非失败）
    static func pending(_ title: String, _ body: String, vin: String? = nil) {
        post(title: title, body: body, isError: false, vin: vin)
    }
}

// MARK: - 命令完成监视器
//
// 官方在"车机真的启动后"由服务端推送通知。本 App 收不到该推送
// （服务端推送通道只接受 GCM，不接受 APNs，见 CONTROL_COMMAND_VERIFICATION.md §13），
// 因此改为：命令发出后轮询车辆真实状态，等条件成立时发本地通知。
// 效果对用户一致："车真的启动了"才提示。
//
// 限制：仅在 App 进程存活期间有效（iOS 挂起后会暂停），完全退出则不会触发。

@MainActor
enum CommandCompletionWatcher {
    /// 每车只允许一个监视任务，避免重复通知
    private struct Owner: Hashable {
        let account: UUID
        let vehicle: UUID
    }
    private static var running: [Owner: (id: UUID, task: Task<Void, Never>)] = [:]

    static func watch(
        vehicle: BBVehicle,
        modelContext: ModelContext,
        expected: @escaping @Sendable (VehicleStatus) -> Bool,
        successTitle: String,
        successBody: String,
        timeoutBody: String? = nil,
        initialDelaySeconds: Int = 8,
        pollIntervalSeconds: Int = 10,
        timeoutSeconds: Int = 180
    ) {
        guard !BBAccount.offlineReview, vehicle.isLive, let account = vehicle.account,
              account.id == vehicle.accountId, !account.isSimulatedAccount, !account.requiresChinaManualRefresh else { return }
        let key = Owner(account: account.id, vehicle: vehicle.id)
        guard running[key] == nil else { return }
        let vin = vehicle.vin
        let id = UUID()
        let task = Task { @MainActor in
            defer { if running[key]?.id == id { running[key] = nil } }
            func current() -> Bool {
                !Task.isCancelled && vehicle.isLive && vehicle.account === account &&
                    vehicle.accountId == key.account && vehicle.id == key.vehicle && vehicle.vin == vin &&
                    !account.isSimulatedAccount && !account.requiresChinaManualRefresh
            }

            try? await Task.sleep(for: .seconds(initialDelaySeconds))

            let deadline = Date().addingTimeInterval(TimeInterval(timeoutSeconds))
            while Date() < deadline {
                guard current() else { return }

                if let status = try? await VehicleRefreshCoordinator.shared.refresh(
                    vehicle, context: modelContext, reason: .remoteCommandCompleted
                ) {
                    if current(), expected(status) {
                        CommandNotification.success(successTitle, successBody, vin: vin)
                        return
                    }
                }
                try? await Task.sleep(for: .seconds(pollIntervalSeconds))
            }
            if current(), let timeoutBody {
                CommandNotification.pending(successTitle, timeoutBody, vin: vin)
            }
        }
        running[key] = (id, task)
    }

    static func cancel(vehicle: BBVehicle) {
        let key = Owner(account: vehicle.accountId, vehicle: vehicle.id)
        running.removeValue(forKey: key)?.task.cancel()
    }
}

// MARK: - 中国区推送载荷解析
//
// APK 侧结构（PushMessage.java）：
//   data.message.data        { appLink, msgId }
//   data.message.notification{ title, body, icon }
// APNs 版本可能直接放在 aps.alert 或顶层，三种形态都兼容。

struct KiaPushPayload: Sendable {
    let hasAlert: Bool
    let title: String?
    let body: String?
    let action: String?

    init?(_ userInfo: [AnyHashable: Any]) {
        func str(_ v: Any?) -> String? {
            guard let s = v as? String, !s.isEmpty else { return nil }
            return s
        }

        let data = userInfo["data"] as? [String: Any]
        let message = data?["message"] as? [String: Any]
        let details = message?["data"] as? [String: Any]
        func field(_ key: String) -> String? {
            str(userInfo[key]) ?? str(data?[key]) ?? str(message?[key]) ?? str(details?[key])
        }
        var title = field("push_title") ?? str(userInfo["title"])
        var body = field("push_content") ?? str(userInfo["body"])
        var action = field("push_action") ?? str(userInfo["action"])
        hasAlert = (userInfo["aps"] as? [String: Any])?["alert"] != nil

        if let aps = userInfo["aps"] as? [String: Any] {
            if let alert = aps["alert"] as? [String: Any] {
                title = title ?? str(alert["title"])
                body = body ?? str(alert["body"])
            } else if let alert = aps["alert"] as? String {
                body = body ?? alert
            }
        }

        if let data = userInfo["data"] as? [String: Any],
           let message = data["message"] as? [String: Any] {
            action = action ?? str(message["action"])
            if let noti = message["notification"] as? [String: Any] {
                title = title ?? str(noti["title"])
                body = body ?? str(noti["body"])
            }
        }

        // 只有带了可展示文案或明确 action 才认作中国区事件
        guard title != nil || body != nil || action != nil else { return nil }
        self.title = title
        self.body = body
        self.action = action
    }
}

/// A local notification does not wake the app. Foreground execution, an
/// opportunistic system refresh and the next activation all use the same ledger.
@MainActor
final class ReservationAutoCheck {
    static let shared = ReservationAutoCheck()
    static let changed = Notification.Name("ReservationExecutionChanged")
    private let identifier = (Bundle.main.bundleIdentifier ?? "BetterBlue") + ".reservation-receipt"
    private var timer: Task<Void, Never>?
    private var active = false
    private var running = Set<UUID>()
    // Avoid a zero-delay retry loop if persistence fails or a snapshot is stale.
    private var attemptedSlot: [UUID: Date] = [:]
    private var requested: Date?
    private var registered = false

    func register() {
        registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { task in
            let ticket = RefreshTicket(task)
            let work = Task { @MainActor in
                let coordinator = ReservationAutoCheck.shared
                coordinator.requested = nil
                await coordinator.runDue()
                ticket.finish(success: !Task.isCancelled)
            }
            task.expirationHandler = { work.cancel() }
        }
    }

    // BGTask is handed to the main actor once. Only this task completes it.
    private final class RefreshTicket: @unchecked Sendable {
        let task: BGTask
        init(_ task: BGTask) { self.task = task }
        func finish(success: Bool) { task.setTaskCompleted(success: success) }
    }

    func sceneChanged(_ phase: ScenePhase) {
        active = phase == .active
        if active { reschedule() }
        else if phase == .background { timer?.cancel(); timer = nil }
    }

    private func jobs() -> [(BBVehicle, KiaReservationReceipt, Date)] {
        guard let context = appModelContainer?.mainContext,
              let cars = try? context.fetch(FetchDescriptor<BBVehicle>()) else { return [] }
        return cars.compactMap { car in
            guard car.isLive, car.account != nil, car.isChinaKia, !car.isHidden,
                  let receipt = car.offlinePages.load(ReservationNotice.key, as: KiaReservationReceipt.self)?.value,
                  !running.contains(receipt.version), let next = receipt.nextCheck(now: .now),
                  attemptedSlot[receipt.version] != next else { return nil }
            return (car, receipt, next)
        }
    }

    func reschedule() {
        timer?.cancel()
        timer = nil
        guard UIApplication.shared.isProtectedDataAvailable else { return }
        let next = jobs().map { $0.2 }.min()
        if registered, requested != next {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
            requested = nil
            if let next {
                let request = BGAppRefreshTaskRequest(identifier: identifier)
                request.earliestBeginDate = next
                do {
                    try BGTaskScheduler.shared.submit(request)
                    requested = next
                } catch {
                    AppLogger.push.info("系统未安排预约回执后台刷新，返回应用后补查")
                }
            }
        }
        guard active, let next else { return }
        timer = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(max(0, next.timeIntervalSinceNow))) }
            catch { return }
            guard let self, self.active, !Task.isCancelled else { return }
            self.timer = nil
            await self.runDue()
        }
    }

    private func runDue() async {
        defer { reschedule() }
        guard let context = appModelContainer?.mainContext else { return }
        for (car, saved, time) in jobs() where time <= Date.now {
            guard !Task.isCancelled, let account = car.account, !running.contains(saved.version) else { continue }
            let cache = car.offlinePages
            guard var current = cache.load(ReservationNotice.key, as: KiaReservationReceipt.self)?.value,
                  current.version == saved.version, let due = current.nextCheck(now: .now), due <= Date.now else { continue }
            attemptedSlot[saved.version] = due
            running.insert(saved.version)
            defer { running.remove(saved.version) }
            let registration = car.regId
            let previous = current.checked
            let result = try? await KiaVehicleHTTP.$receiptRegistration.withValue(registration) {
                try await account.checkReservationReceipt(current, car: car, context: context)
            }
            guard !Task.isCancelled, car.isLive, car.account === account, car.regId == registration,
                  let latest = cache.load(ReservationNotice.key, as: KiaReservationReceipt.self)?.value,
                  latest.version == saved.version, latest.checked == previous,
                  latest.nextCheck(now: .now) != nil else { continue }
            current = latest
            current.lastAutomaticAttempt = Date.now
            current.automaticFailure = result == nil
            if let result { current.apply(result) }
            guard cache.save(current, as: ReservationNotice.key) else { continue }
            NotificationCenter.default.post(name: Self.changed, object: nil)
            if current.nextCheck(now: .now) == nil {
                let content = UNMutableNotificationContent()
                content.title = "预约启动回执"
                content.body = result.flatMap { _ in current.summary } ?? "未能查询执行记录，请打开应用核查"
                content.sound = .default
                let id = ReservationNotice.identifiers(current)[2]
                try? await UNUserNotificationCenter.current().add(
                    UNNotificationRequest(identifier: id, content: content, trigger: nil))
            }
        }
    }
}
