//
//  BetterBlueApp.swift
//  BetterBlue
//
//  Created by Mark Schmidt on 6/12/25.
//

import AppIntents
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
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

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
        // Configure BetterBlueKit to use OSLog via AppLogger
        BBLogger.sink = OSLogSink.shared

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
                MainView()
                    .onAppear { AppContainer.current = container }
                    .onAppear { runCommandWatcherSelfTest() }
                    .onOpenURL { url in
                        handleDeepLink(url)
                    }
                    .modelContainer(container)
            case .failed(let reason):
                ContainerFailureView(reason: reason)
            }
        }
    }

    /// 调试钩子：-TestCommandWatcher
    /// 用一个**已成立**的条件（车门已上锁）验证「轮询 → 状态确认 → 本地通知」链路，
    /// 不发送任何车辆命令。
    private func runCommandWatcherSelfTest() {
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

    private func handleDeepLink(_ url: URL) {
        BBLogger.info(.app, "[SVI] handleDeepLink \(url.absoluteString)")
        guard url.scheme == "betterblue" else { return }

        let pathComponents = url.pathComponents.dropFirst() // Drop the leading "/"

        if url.host == "vehicle",
           let vin = pathComponents.first {
            BBLogger.info(.app, "[SVI] handleDeepLink posting .selectVehicle vin=\(vin)")
            NotificationCenter.default.post(
                name: .selectVehicle,
                object: vin,
            )
        } else if url.host == "startClimate",
                  let vin = pathComponents.first {
            // Handle climate start from Control Center
            let queryItems = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
            let presetId = queryItems?.first(where: { $0.name == "presetId" })?.value.flatMap { UUID(uuidString: $0) }
            let presetName = queryItems?.first(where: { $0.name == "presetName" })?.value
            let presetIcon = queryItems?.first(where: { $0.name == "presetIcon" })?.value

            handleStartClimate(vin: vin, presetId: presetId, presetName: presetName, presetIcon: presetIcon)
        } else if url.host == "startCharge",
                  let vin = pathComponents.first {
            // Handle charge start from Control Center
            handleStartCharge(vin: vin)
        }
    }

    /// Resolves the deep-link `ModelContext`. Returns nil when the
    /// container couldn't be created at launch — in that case the
    /// app is showing `ContainerFailureView`, so there's nothing
    /// useful we can do with the deep link anyway.
    private var deepLinkContext: ModelContext? {
        if case .ready(let container) = containerResult {
            return container.mainContext
        }
        return nil
    }

    private func handleStartClimate(vin: String, presetId: UUID?, presetName: String?, presetIcon: String?) {
        Task { @MainActor in
            do {
                guard let context = deepLinkContext else { return }

                var descriptor = FetchDescriptor<BBVehicle>(predicate: #Predicate { $0.vin == vin })
                descriptor.fetchLimit = 1

                guard let vehicle = try? context.fetch(descriptor).first,
                      let account = vehicle.account else {
                    AppLogger.app.error("DeepLink: Vehicle not found for startClimate: \(vin)")
                    CommandNotification.failure("启动空调失败", "找不到车辆（VIN \(vin)）", vin: vin)
                    return
                }

                // Get climate options from preset if available
                var options: ClimateOptions?
                if let presetId {
                    let presetPredicate = #Predicate<ClimatePreset> { $0.id == presetId }
                    let presetDescriptor = FetchDescriptor(predicate: presetPredicate)
                    if let preset = try? context.fetch(presetDescriptor).first {
                        options = preset.climateOptions
                    }
                }

                let preset = presetName ?? "default"
                AppLogger.app.info("DeepLink: Starting climate for \(vehicle.displayName) with preset: \(preset)")
                try await account.startClimate(
                    vehicle,
                    options: options,
                    modelContext: context,
                    presetName: presetName,
                    presetIcon: presetIcon
                )
                AppLogger.app.info("DeepLink: climate command accepted for \(vehicle.displayName)")
                // 不在"命令已发送"时通知，改为等车辆真实状态确认后再通知（与官方一致）
                CommandCompletionWatcher.watch(
                    vehicle: vehicle,
                    modelContext: context,
                    expected: { $0.climateStatus.airControlOn },
                    successTitle: "车辆已启动",
                    successBody: "\(vehicle.displayName)：\(presetName ?? "默认预设")",
                    timeoutBody: "命令已发送，但车辆暂未回报启动状态"
                )
            } catch {
                AppLogger.app.error("DeepLink: Failed to start climate: \(error)")
                if let apiError = error as? APIError,
                   apiError.errorType == .statusVerificationTimeout {
                    // 命令已被接受，只是车机还没回报：不能当失败
                    CommandNotification.pending(
                        "空调命令已发送",
                        "车辆暂未回报状态，可打开 App 下拉刷新确认",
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

    private func handleStartCharge(vin: String) {
        Task { @MainActor in
            do {
                guard let context = deepLinkContext else { return }

                var descriptor = FetchDescriptor<BBVehicle>(predicate: #Predicate { $0.vin == vin })
                descriptor.fetchLimit = 1

                guard let vehicle = try? context.fetch(descriptor).first,
                      let account = vehicle.account else {
                    AppLogger.app.error("DeepLink: Vehicle not found for startCharge: \(vin)")
                    CommandNotification.failure("开始充电失败", "找不到车辆（VIN \(vin)）", vin: vin)
                    return
                }

                AppLogger.app.info("DeepLink: Starting charge for \(vehicle.displayName)")
                try await account.startCharge(vehicle, modelContext: context)
                AppLogger.app.info("DeepLink: charge command accepted for \(vehicle.displayName)")
                CommandCompletionWatcher.watch(
                    vehicle: vehicle,
                    modelContext: context,
                    expected: { $0.evStatus?.charging == true },
                    successTitle: "已开始充电",
                    successBody: vehicle.displayName,
                    timeoutBody: "命令已发送，但车辆暂未回报充电状态"
                )
            } catch {
                AppLogger.app.error("DeepLink: Failed to start charge: \(error)")
                if let apiError = error as? APIError,
                   apiError.errorType == .statusVerificationTimeout {
                    CommandNotification.pending(
                        "充电命令已发送",
                        "车辆暂未回报状态，可打开 App 下拉刷新确认",
                        vin: vin
                    )
                } else {
                    CommandNotification.failure(
                        "开始充电失败",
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
        UNUserNotificationCenter.current().delegate = self
        SystemDiagnostics.shared.start()
        SyncBackgroundGuard.shared.start()
        // Push-to-start tokens let the backend start a charging card while
        // the app isn't running (the nightly charge check).
        LiveActivityManager.shared.startObservingPushToStartTokens()

        // Request notification permissions and register for remote notifications
        Task {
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
        AppLogger.push.info("Received device token: \(tokenString.prefix(20), privacy: .public)...")
        LiveActivityManager.shared.setDeviceToken(tokenString)

        // 中国区推送：服务端推送通道分两套 appId，
        // iOS 必须用 appIdSDKAlt + pushType=APNS 才能登记成功。
        Task { @MainActor in
            guard let container = AppContainer.current else { return }
            let context = container.mainContext
            guard let accounts = try? context.fetch(FetchDescriptor<BBAccount>()) else { return }
            // 用 chinaAPI 是否存在判定中国区账号（region 字符串不参与网络路由）
            for account in accounts where account.chinaAPI != nil {
                await account.registerChinaAPNs(token: tokenString)
            }
        }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        AppLogger.push.error("Failed to register for remote notifications: \(error)")
    }

    // Handle background push notifications for Live Activity wakeup
    func application(
        _ application: UIApplication,
        didReceiveRemoteNotification userInfo: [AnyHashable: Any],
        fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
    ) {
        AppLogger.push.info("Received remote notification: \(userInfo, privacy: .public)")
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
        } else if userInfo["nightlyChargeCheck"] != nil {
            AppLogger.push.info("Processing nightly charge check push")
            Task {
                await LiveActivityManager.shared.handleNightlyCheckPush()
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
            // 中国区车辆事件推送（启动完成 / 充电 / 防盗等）。
            // 服务端发 APNs alert 时系统会自动展示；这里补一次显式通知，
            // 覆盖"App 在前台/被静默唤醒但无 alert"的情况。
            AppLogger.push.info("Kia push: title=\(kia.title ?? "-") body=\(kia.body ?? "-") action=\(kia.action ?? "-")")
            if kia.title != nil || kia.body != nil {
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
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound, .badge])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        // Handle notification tap - navigate to vehicle if VIN provided.
        // Project the Sendable bits out before crossing the actor
        // boundary — `UNNotificationResponse` itself isn't Sendable.
        if let vin = response.notification.request.content.userInfo["vin"] as? String {
            let notificationId = response.notification.request.identifier
            Task { @MainActor in
                BBLogger.info(.app, "[SVI] push-notification tap posting .selectVehicle vin=\(vin) (notificationId=\(notificationId))")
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
    private var identifier: UIBackgroundTaskIdentifier = .invalid

    /// False once ended, expired, or if iOS refused the task.
    var isActive: Bool { identifier != .invalid }

    init(name: String) {
        identifier = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            MainActor.assumeIsolated { self?.end() }
        }
    }

    func end() {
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
            Text("BetterBlue couldn't open its local data store. This usually clears up after signing back into iCloud or restarting the device.")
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
            .clipShape(RoundedRectangle(cornerRadius: 12))

            Button {
                exit(0)
            } label: {
                Text("退出")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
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
    private static var running: [String: Task<Void, Never>] = [:]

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
        let vin = vehicle.vin
        guard running[vin] == nil else {
            BBLogger.info(.app, "CommandCompletionWatcher: already watching \(vin.prefix(8))")
            return
        }
        running[vin] = Task { @MainActor in
            defer { running[vin] = nil }
            BBLogger.info(.app, "CommandCompletionWatcher: start \(vin.prefix(8))")

            try? await Task.sleep(for: .seconds(initialDelaySeconds))

            let deadline = Date().addingTimeInterval(TimeInterval(timeoutSeconds))
            while Date() < deadline {
                if Task.isCancelled { return }
                guard vehicle.isLive, let account = vehicle.account else { return }

                if let status = try? await account.fetchVehicleStatus(
                    for: vehicle, modelContext: modelContext, cached: false
                ) {
                    vehicle.updateStatus(with: status)
                    if expected(status) {
                        BBLogger.info(.app, "CommandCompletionWatcher: confirmed \(vin.prefix(8))")
                        CommandNotification.success(successTitle, successBody, vin: vin)
                        return
                    }
                }
                try? await Task.sleep(for: .seconds(pollIntervalSeconds))
            }
            BBLogger.info(.app, "CommandCompletionWatcher: timeout \(vin.prefix(8))")
            if let timeoutBody {
                CommandNotification.pending(successTitle, timeoutBody, vin: vin)
            }
        }
    }

    static func cancel(vin: String) {
        running[vin]?.cancel()
        running[vin] = nil
    }
}

// MARK: - 中国区推送载荷解析
//
// APK 侧结构（PushMessage.java）：
//   data.message.data        { appLink, msgId }
//   data.message.notification{ title, body, icon }
// APNs 版本可能直接放在 aps.alert 或顶层，三种形态都兼容。

struct KiaPushPayload {
    let title: String?
    let body: String?
    let action: String?

    init?(_ userInfo: [AnyHashable: Any]) {
        func str(_ v: Any?) -> String? {
            guard let s = v as? String, !s.isEmpty else { return nil }
            return s
        }

        var title = str(userInfo["title"])
        var body = str(userInfo["body"])
        var action = str(userInfo["action"])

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
