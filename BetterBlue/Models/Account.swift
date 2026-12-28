//
//  Account.swift
//  BetterBlue
//
//  Created by Mark Schmidt on 9/6/25.
//

import BetterBlueKit
import Foundation
import SwiftData
import UserNotifications
#if os(iOS)
import LocalAuthentication
#endif

/// The phone owns this preference. A background extension cannot present
/// the phone's authentication UI, so it needs an explicit opt-out to send.
@MainActor
enum RemoteControlAuth {
    #if os(iOS)
    static let key = "kiaBiometricEnabled"
    private static var evaluating = false

    private static var sharedDefaults: UserDefaults? {
        let group = AppIdentifiers.appGroup
        guard FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) != nil else { return nil }
        return UserDefaults(suiteName: group)
    }

    /// Tri-state preference: unset means enabled (the default), an
    /// explicitly stored false is the only opt-out. Users who turned
    /// verification off before this default existed keep it off.
    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? true
    }

    static func publishPreference(_ enabled: Bool) {
        sharedDefaults?.set(enabled, forKey: key)
    }

    /// Mirror the tri-state into the app group without materialising a
    /// default: an unset preference must stay unset in the shared
    /// defaults, because extensions read "not explicitly false" as
    /// enabled and refuse to send without the phone's auth UI.
    static func publishCurrentPreference() {
        if let stored = UserDefaults.standard.object(forKey: key) as? Bool {
            sharedDefaults?.set(stored, forKey: key)
        } else {
            sharedDefaults?.removeObject(forKey: key)
        }
    }

    static func authenticate(reason: String) async throws {
        try Task.checkCancellation()
        guard !evaluating else { throw Failure("已有身份验证正在进行，请稍后再试。") }
        evaluating = true
        let context = LAContext()
        defer {
            context.invalidate()
            evaluating = false
        }
        // Device-owner authentication, not biometrics-only: a failed
        // or locked-out Face/Touch ID falls back to the device
        // passcode instead of making remote control impossible.
        context.touchIDAuthenticationAllowableReuseDuration = 0
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            throw Failure("请先为手机设置锁屏密码，再使用控车验证。")
        }
        do {
            let verified = try await context.evaluatePolicy(.deviceOwnerAuthentication,
                                                            localizedReason: reason)
            try Task.checkCancellation()
            guard verified else { throw Failure("身份验证未通过。") }
        } catch let error as LAError {
            switch error.code {
            case .userCancel, .systemCancel, .appCancel: throw CancellationError()
            case .notInteractive: throw Failure("请打开应用完成身份验证。")
            case .biometryLockout: throw Failure("生物识别已锁定，请先使用密码解锁手机。")
            default: throw Failure("身份验证未通过，请重试。")
            }
        }
    }

    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }
    #endif

    static func authorize(_ action: String) async throws {
        try Task.checkCancellation()
        #if os(iOS)
        if Bundle.main.bundleURL.pathExtension == "appex" {
            guard sharedDefaults?.object(forKey: key) as? Bool == false else {
                throw Failure("请在手机应用中完成身份验证后操作，指令未发送。")
            }
            return
        }
        guard isEnabled else { return }
        try await authenticate(reason: "确认身份以" + action)
        #endif
    }
}

private extension VehicleCommand {
    var verificationAction: String {
        switch self {
        case .lock: "锁车"
        case .unlock: "解锁车门"
        case .startClimate(let options): options.climate ? "远程启动并开启空调" : "远程启动发动机"
        case .stopClimate: "停止远程启动"
        case .hornAndLights: "鸣笛闪灯"
        case .flashLights: "闪灯"
        case .openWindows: "打开车窗"
        case .closeWindows: "关闭车窗"
        case .unlockTrunk: "解锁后备箱"
        default: "发送远程控车指令"
        }
    }
}

extension Notification.Name {
    static let kiaCommandSent = Notification.Name("KiaCommandSent")
}

// The app provides the UIKit execution window. Extensions retain foreground-only behavior.
@MainActor
enum ReceiptExecution {
    typealias Operation = @MainActor () async -> Void
    static var run: (String, @escaping Operation) -> Task<Void, Never> = { _, operation in
        Task { await operation() }
    }
    static var notify: (String, String, String?) async -> Void = { _, _, _ in }
}

@Model
class BBAccount {
    @MainActor private static var commandChecks: [String: Task<Void, Never>] = [:]
    @MainActor private static var pendingClimate = Set<String>()
    @Transient private var chinaPushRegistered = false

    var chinaTransmissionMessage: String {
        KiaRemoteFeedback.sent(pushRegistered: chinaPushRegistered)
    }

    var id: UUID = UUID()
    var username: String = ""
    var password: String = ""
    var refreshToken: String = ""
    var pin: String = ""
    var brand: String = "" // Store as string, convert to/from Brand enum
    var region: String = "" // Store as string, convert to/from Region enum
    var dateCreated: Date = Date()
    var rememberMeToken: String?
    var serializedAuthToken: String?
    var deviceId: String?
    /// Timestamp of the most recent successful `fetchVehicles` call.
    /// Used by `fetchAndUpdateVehicleStatus` to decide whether the
    /// vehicle list (model name, fuelType, generation, vehicleKey,
    /// odometer) is stale enough to refetch alongside the next status
    /// request. Nil means it's never been fetched on this device.
    var lastVehiclesFetch: Date?

    @Relationship(deleteRule: .cascade) var vehicles: [BBVehicle]? = []

    var safeVehicles: [BBVehicle] {
        vehicles ?? []
    }

    @Transient
    private var storedAPI: (any APIClientProtocol)?

    /// A cached client can outlive an edit or sync of the account's identity.
    @MainActor
    private var api: (any APIClientProtocol)? {
        get {
            guard let storedAPI else { return nil }
            let client = (storedAPI as? CachedAPIClient)?.underlyingClient ?? storedAPI
            if isSimulatedAccount { return client is FakeAPIClient ? storedAPI : nil }
            guard !Self.offlineReview, (client is KiaChinaAPIClient) == canUseChinaServices else { return nil }
            return storedAPI
        }
        set { storedAPI = newValue }
    }

    @Transient
    private var cachedAuthToken: AuthToken?
    @Transient
    private var modelContextForMFA: ModelContext?
    /// The MFA challenge the last `login()` raised, until it's verified.
    /// While it's set, the stored token is the dead session that forced
    /// that login, so every request entry point goes through `initialize`
    /// (which rethrows the challenge) instead of sending the token. An
    /// automatic refresh swallows the challenge from its best-effort
    /// vehicle-list step; without the check, its status step then sent the
    /// dead token and the user saw the backend's rejection (Hyundai
    /// Canada's generic 7406) rather than "Tap to verify".
    @Transient
    private var pendingMFAError: APIError?
    @Transient
    private var statusSessionRecovery: Task<Void, Error>?

    /// Auth token with automatic persistence. Reads from cache first, then deserializes from storage.
    /// When set, automatically serializes to storage.
    private var authToken: AuthToken? {
        get {
            // Fake sessions live in memory, even if an old row shares an ID with a real account.
            guard !Self.offlineReview || isSimulatedAccount else { return nil }
            if let cached = cachedAuthToken {
                return cached
            }
            guard !isSimulatedAccount else { return nil }
            // 优先 Keychain
            if let serialized = KeychainTokenStore.load(account: id.uuidString),
               let data = serialized.data(using: .utf8),
               let token = try? JSONDecoder().decode(AuthToken.self, from: data) {
                cachedAuthToken = token
                return token
            }
            // 一次性迁移：旧版本明文存在 SwiftData 列中
            if let legacy = serializedAuthToken,
               let data = legacy.data(using: .utf8),
               let token = try? JSONDecoder().decode(AuthToken.self, from: data) {
                if KeychainTokenStore.saveVerified(legacy, account: id.uuidString) {
                    serializedAuthToken = nil      // 确认写入成功才清明文
                    try? modelContext?.save()
                }
                cachedAuthToken = token
                return token
            }
            return nil
        }
        set {
            cachedAuthToken = newValue
            guard !Self.offlineReview, !isSimulatedAccount else { return }
            if let token = newValue,
               let data = try? JSONEncoder().encode(token),
               let serialized = String(data: data, encoding: .utf8) {
                let saved = KeychainTokenStore.saveVerified(serialized, account: id.uuidString)
                if saved {
                    if serializedAuthToken != nil {
                        serializedAuthToken = nil      // Keychain 确认写成功后才清明文
                        try? modelContext?.save()
                    }
                } else {
                    // Keychain 不可用：退回明文列，保证登录态不丢（并在日志留证）
                    NSLog("%@", "[Keychain] authToken save failed → fallback to SwiftData")
                    serializedAuthToken = serialized
                }
            } else {
                KeychainTokenStore.delete(account: id.uuidString)
                serializedAuthToken = nil
            }
        }
    }

    init(username: String, password: String, refreshToken: String, pin: String, brand: Brand, region: Region) {
        id = UUID()
        self.username = username
        self.password = password
        self.refreshToken = refreshToken
        self.pin = pin
        self.brand = brand.rawValue
        self.region = region.rawValue
        dateCreated = Date()
    }

    // Computed properties to convert to existing types
    var brandEnum: Brand {
        Brand(rawValue: brand) ?? .hyundai
    }

    var regionEnum: Region {
        Region(rawValue: region) ?? .usa
    }

    // Shared by the app, Watch and extensions. The app's @main type isn't in those targets.
    static let offlineReview: Bool = {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-OfflineK5Review")
        #else
        false
        #endif
    }()

    var isSimulatedAccount: Bool {
        brandEnum == .fake || isTestAccount(username: username, password: password)
    }

    var canUseChinaServices: Bool {
        !Self.offlineReview && brandEnum == .kia && regionEnum == .china && !isSimulatedAccount
    }

    // Classify legacy rows before scheduling any work. Matching the old Web login
    // name restricts reads but doesn't authorize a client or access the Keychain.
    var requiresChinaManualRefresh: Bool {
        (brandEnum == .kia && regionEnum == .china) || hasChinaWebLoginIdentity
    }

    private var hasChinaWebLoginIdentity: Bool {
        let suffix = username.dropFirst("china-".count)
        return username.hasPrefix("china-") && suffix.count == 8
            && suffix.allSatisfy(\.isHexDigit) && password.isEmpty && pin.isEmpty
    }

    /// The login behind this account. Two accounts with the same key sign
    /// in as the same user and see the same cars, so a second one is a
    /// duplicate (see `cleanupDuplicateAccounts`).
    var loginKey: String {
        Self.loginKey(brand: brandEnum, region: regionEnum, username: username)
    }

    /// 请求中国区短信验证码（供 AddAccountView 的"发送验证码"按钮调用）
    @MainActor
    static func requestSMSCode(brand: Brand, region: Region, phone: String,
                               modelContext: ModelContext) async throws {
        guard !Self.offlineReview, brand == .kia, region == .china else {
            throw KiaNccwService.Failure.missingSession
        }
        let cfg = APIClientFactoryConfiguration(
            region: region, brand: brand, username: phone, password: "",
            refreshToken: nil, pin: "", accountId: UUID(), modelContext: modelContext,
            logSink: nil, rememberMeToken: nil, deviceId: nil, onRememberMeTokenRotated: nil)
        let client = createAPIClient(configuration: cfg)
        if let china = client as? KiaChinaAPIClient {
            try await china.requestSMSCode(phone: phone)
        }
    }

    /// 中国区 WebView 登录：注入 token（写 serializedAuthToken），之后 initialize 会复用不再登录
    func injectWebAuthToken(_ token: AuthToken) {
        guard canUseChinaServices else { return }
        self.authToken = token
        self.refreshToken = token.refreshToken
    }

    /// 供 WebView 登录构造 China client（用完即弃，仅取 URL/换 token）
    /// 注意：不能用 App 层 createAPIClient —— 它返回 CachedAPIClient 包装，
    /// as? KiaChinaAPIClient 会失败；必须直接用 Kit 工厂拿裸 client。
    @MainActor
    func makeChinaClient(modelContext: ModelContext) -> KiaChinaAPIClient? {
        guard canUseChinaServices else { return nil }
        let cfg = APIClientConfiguration(
            region: .china, brand: .kia, username: username, password: password,
            refreshToken: nil, pin: pin, accountId: id,
            logSink: nil, rememberMeToken: nil, redactPII: true,
            deviceId: nil, onRememberMeTokenRotated: nil)
        return try? createBetterBlueKitAPIClient(configuration: cfg) as? KiaChinaAPIClient
    }

    /// 中国区：驾驶历史（周期汇总）
    @MainActor
    func fetchChinaDriveHistoryFor(vin: String, periodTarget: Int = 1) async -> [String: Any] {
        guard let api = chinaAPI, let token = self.authToken,
              let bb = safeVehicles.first(where: { $0.vin == vin }) else { return [:] }
        let v = (try? bb.liveVehicle()) ?? Vehicle(vin: bb.vin, regId: bb.regId, model: bb.model,
            accountId: id, fuelType: bb.fuelType, generation: bb.generation, odometer: bb.odometer)
        return (try? await api.fetchChinaDriveHistory(for: v, authToken: token, periodTarget: periodTarget)) ?? [:]
    }

    /// 中国区：Gen2 能力开关（只读）GET /g2/tmu/feature
    @MainActor
    func fetchChinaTmuFeature(vin: String) async -> [String: Any] {
        guard let api = chinaAPI, let token = self.authToken else { return [:] }
        return (try? await api.fetchTmuFeature(authToken: token)) ?? [:]
    }

    /// 中国区：车辆唤醒（最佳努力，不抛错）
    @MainActor
    func chinaPrewakeup(vin: String) async {
        guard let api = chinaAPI, let token = self.authToken,
              let bb = safeVehicles.first(where: { $0.vin == vin }) else { return }
        let v = (try? bb.liveVehicle()) ?? Vehicle(vin: bb.vin, regId: bb.regId, model: bb.model,
            accountId: id, fuelType: bb.fuelType, generation: bb.generation, odometer: bb.odometer)
        await api.prewakeup(for: v, authToken: token)
    }

    /// 中国区：月度驾驶报告
    @MainActor
    func fetchChinaMonthlyReport(vin: String, month: String) async -> [String: Any]? {
        guard let api = chinaAPI, let token = self.authToken,
              let bb = safeVehicles.first(where: { $0.vin == vin }) else { return nil }
        let v = (try? bb.liveVehicle()) ?? Vehicle(vin: bb.vin, regId: bb.regId, model: bb.model,
            accountId: id, fuelType: bb.fuelType, generation: bb.generation, odometer: bb.odometer)
        return await api.fetchMonthlyReport(for: v, authToken: token, month: month)
    }

    /// 中国区：行程汇总（兼容旧字典接口）
    @MainActor
    func fetchChinaTripsRawFor(vin: String, periodType: Int, month: String, day: String) async -> [String: Any] {
        guard let api = chinaAPI, let token = self.authToken,
              let bb = safeVehicles.first(where: { $0.vin == vin }) else { return [:] }
        let v = (try? bb.liveVehicle()) ?? Vehicle(vin: bb.vin, regId: bb.regId, model: bb.model,
            accountId: id, fuelType: bb.fuelType, generation: bb.generation, odometer: bb.odometer)
        return (try? await api.fetchChinaTripsRaw(for: v, authToken: token,
            periodType: periodType, month: month, day: day)) ?? [:]
    }

    /// 中国区：月度行程汇总（POST /api/v1/spa/vehicles/{id}/tripinfo，periodType=0）
    @MainActor
    func fetchChinaTripSummary(vin: String, month: String, modelContext: ModelContext) async throws -> ChinaTripSummary? {
        let (api, token, vehicle) = try await chinaVehicleSession(vin: vin, modelContext: modelContext)
        return try await api.fetchChinaTripSummary(
            for: vehicle, authToken: token, periodType: 0, month: month
        )
    }

    /// 中国区：日度行程汇总（POST /api/v1/spa/vehicles/{id}/tripinfo，periodType=1）
    @MainActor
    func fetchChinaTripSummary(vin: String, day: String, modelContext: ModelContext) async throws -> ChinaTripSummary? {
        let (api, token, vehicle) = try await chinaVehicleSession(vin: vin, modelContext: modelContext)
        return try await api.fetchChinaTripSummary(
            for: vehicle, authToken: token, periodType: 1, day: day
        )
    }

    /// 中国区：逐日行程明细（POST /api/v1/spa/vehicles/{id}/tripinfo/detail，四字段必填）
    @MainActor
    func fetchChinaTripDetail(
        vin: String,
        day: String,
        serviceTID: String = "1",
        startTime: String = "000000",
        endTime: String = "235959",
        modelContext: ModelContext
    ) async throws -> [ChinaTripDetail] {
        let (api, token, vehicle) = try await chinaVehicleSession(vin: vin, modelContext: modelContext)
        return try await api.fetchChinaTripDetail(
            for: vehicle,
            authToken: token,
            day: day,
            serviceTID: serviceTID,
            startTime: startTime,
            endTime: endTime
        )
    }

    @MainActor
    func profileSession(vin: String, modelContext: ModelContext) async throws -> (KiaChinaAPIClient, String) {
        let (api, _, _) = try await chinaVehicleSession(vin: vin, modelContext: modelContext)
        guard let token = await currentAccessTokenForWeb(), !token.isEmpty else {
            throw KiaNccwService.Failure.missingSession
        }
        return (api, token)
    }

    @MainActor
    func readCPWSettings(vehicleId: String) async throws -> KiaCPWSettings {
        guard canUseChinaServices,
              let api = chinaAPI ?? modelContext.flatMap({ makeChinaClient(modelContext: $0) }),
              let token = await currentAccessTokenForWeb(), !token.isEmpty else {
            throw KiaNccwService.Failure.missingSession
        }
        return try await api.fetchCPWSettings(vehicleId: vehicleId, accessToken: token)
    }

    @MainActor
    func updateCPWSettings(vehicleId: String, baseline: KiaCPWSettings,
                           changes: [String: String]) async throws -> KiaCPWSettings {
        guard canUseChinaServices else { throw KiaNccwService.Failure.missingSession }
        try await RemoteControlAuth.authorize("向车辆发送用户设定")
        guard let api = chinaAPI ?? modelContext.flatMap({ makeChinaClient(modelContext: $0) }),
              let token = await currentAccessTokenForWeb(), !token.isEmpty else {
            throw KiaNccwService.Failure.missingSession
        }
        try Task.checkCancellation()
        return try await api.updateCPWSettings(vehicleId: vehicleId, accessToken: token,
                                               baseline: baseline, changes: changes)
    }

    /// 读取用户设定（含版本与文件名，供写回使用）
    @MainActor
    func fetchChinaUserSetupEntry(vehicleId: String)
        async -> (values: [String: Any], version: String, fileName: String, pending: [String: Any])? {
        guard let api = chinaAPI, let t = authToken else { return nil }
        var token = t
        if !(await api.cpwPreflight(vehicleId: vehicleId, authToken: token)),
           let fresh = try? await api.refresh(authToken: token) {
            self.authToken = fresh
            token = fresh
        }
        return await api.cpwProfileEntry(vehicleId: vehicleId, authToken: token)
    }

    /// 写回用户设定（1.0 扁平格式）
    @MainActor
    func saveChinaUserSetup(vehicleId: String, values: [String: Any],
                            metaDataVersion: String, fileName: String) async -> (Bool, String) {
        guard canUseChinaServices else { return (false, "账号未就绪") }
        do { try await RemoteControlAuth.authorize("向车辆发送用户设定") }
        catch { return (false, "身份验证未完成，设定未发送。") }
        guard let api = chinaAPI, let t = authToken else { return (false, "账号未就绪") }
        var token = t
        if !(await api.cpwPreflight(vehicleId: vehicleId, authToken: token)),
           let fresh = try? await api.refresh(authToken: token) {
            self.authToken = fresh
            token = fresh
        }
        guard !Task.isCancelled else { return (false, "已取消") }
        let r = await api.saveCPWSetup(vehicleId: vehicleId, authToken: token,
                                       values: values, metaDataVersion: metaDataVersion,
                                       fileName: fileName)
        return (r.ok, r.message)
    }

    /// 读取车辆已保存的用户设定（键名为官方 setting.* 键）
    @MainActor
    func fetchChinaUserSetup(vehicleId: String) async -> [String: Any]? {
        guard let api = chinaAPI, let t = authToken else { return nil }
        var token = t
        if !(await api.cpwPreflight(vehicleId: vehicleId, authToken: token)),
           let fresh = try? await api.refresh(authToken: token) {
            self.authToken = fresh
            token = fresh
        }
        return await api.fetchCPWSetup(vehicleId: vehicleId, authToken: token)
    }

    /// CPW（用户设定）专用：预检通过才返回 token；失败强制刷新一次再检。
    /// 避免把失效 token 交给 H5 导致首屏 profile 5003/4011 → 白屏。
    @MainActor
    func webTokenForCPW(vehicleId: String) async -> String? {
        guard canUseChinaServices else { return nil }
        NSLog("%@", "[CPWToken] api=\(chinaAPI != nil) token=\(authToken != nil) pin=\(pin.isEmpty ? "empty" : "set")")
        guard let api = chinaAPI, let current = authToken else { return nil }
        let bare = { (t: AuthToken) in t.accessToken.replacingOccurrences(of: "Bearer ", with: "") }
        let ok1 = await api.cpwPreflight(vehicleId: vehicleId, authToken: current)
        NSLog("%@", "[CPWToken] preflight(current)=\(ok1) tokenLen=\(current.accessToken.count) rtLen=\(current.refreshToken.count)")
        if ok1 { return bare(current) }
        // 强制刷新一次
        do {
            let fresh = try await api.refresh(authToken: current)
            self.authToken = fresh
            self.refreshToken = fresh.refreshToken
            try? modelContext?.save()
            let ok2 = await api.cpwPreflight(vehicleId: vehicleId, authToken: fresh)
            NSLog("%@", "[CPWToken] afterRefresh ok=\(ok2) tokenLen=\(fresh.accessToken.count)")
            if ok2 { return bare(fresh) }
        } catch {
            NSLog("%@", "[CPWToken] refresh failed: \(error.localizedDescription)")
        }
        return nil
    }

    /// Reuse the signed-in Kia China session for NCCW without exposing it to a view or report.
    @MainActor
    func nccwScore(vin: String) async throws -> KiaNccwService.DrivingScore? {
        try await KiaNccwService(accountId: id).score(vin: vin, accessToken: nccwAccessToken())
    }

    @MainActor
    func nccwHistory(vin: String) async throws -> [KiaNccwService.Month] {
        try await KiaNccwService(accountId: id).history(vin: vin, accessToken: nccwAccessToken())
    }

    @MainActor
    func nccwDiagnosis(vin: String) async throws -> [KiaNccwService.SystemStatus] {
        try await KiaNccwService(accountId: id).diagnosis(vin: vin, accessToken: nccwAccessToken())
    }

    @MainActor
    private func nccwAccessToken() async throws -> String {
        guard canUseChinaServices,
              let token = await currentAccessTokenForWeb(), !token.isEmpty else {
            throw KiaNccwService.Failure.missingSession
        }
        return token
    }

    /// 供内嵌官方 H5 页使用的裸 accessToken（会先确保 token 有效）
    @MainActor
    func currentAccessTokenForWeb() async -> String? {
        guard canUseChinaServices else { return nil }
        if let t = authToken, t.isValid {
            return t.accessToken.replacingOccurrences(of: "Bearer ", with: "")
        }
        guard let context = modelContextForMFA ?? modelContext else { return nil }
        do {
            try await initialize(modelContext: context)
            guard canUseChinaServices, let fresh = authToken, fresh.isValid else { return nil }
            return fresh.accessToken.replacingOccurrences(of: "Bearer ", with: "")
        } catch {
            return nil
        }
    }

    @MainActor
    var vehicleBindingURL: URL? {
        guard canUseChinaServices, let token = authToken else { return nil }
        return KiaChinaAPIClient.vehicleBindingURL(accessToken: token.accessToken)
    }

    /// 中国区：读取提醒设置
    @MainActor
    func fetchChinaPushSettings() async -> [String: Any]? {
        guard canUseChinaServices, let modelContext,
              (try? await initialize(modelContext: modelContext)) != nil else { return nil }
        guard let api = chinaAPI, let token = self.authToken else { return nil }
        return try? await api.fetchPushNotificationSettings(authToken: token)
    }

    /// 中国区：保存提醒设置
    @MainActor
    func saveChinaPushSettings(_ settings: [String: Any]) async throws {
        guard let api = chinaAPI, let token = self.authToken else {
            throw APIError(message: "账号未就绪")
        }
        try await api.savePushNotificationSettings(settings, authToken: token)
    }

    /// 中国区：把本机 APNs token 注册到推送通道（iOS 专用 appId + pushType=APNS）
    @MainActor
    func registerChinaAPNs(token: String) async throws {
        guard canUseChinaServices, let modelContext else { throw CancellationError() }
        try await initialize(modelContext: modelContext)
        guard let api = chinaAPI, let auth = authToken else { throw APIError(message: "账号未就绪") }
        chinaPushRegistered = false
        let did = try await api.registerAPNs(apnsToken: token, authToken: auth)
        guard !did.isEmpty else { throw APIError(message: "未确认推送登记结果") }
        chinaPushRegistered = true
    }

    @MainActor
    func fetchChinaEngineReservation(vin: String, modelContext: ModelContext) async throws -> KiaEngineReservation? {
        let (api, token, vehicle) = try await chinaVehicleSession(vin: vin, modelContext: modelContext)
        return try await api.fetchEngineReservation(for: vehicle, authToken: token)
    }

    @MainActor
    func cachedChinaProfile(for car: BBVehicle) -> VehicleProfile? {
        guard canUseChinaServices, car.isLive, car.account === self, car.accountId == id else { return nil }
        let key = KiaVehicleProfileCache.Scope(account: id, vin: car.vin, registration: car.regId)
        let cache = KiaVehicleProfileCache.shared
        if let current = cache.lastKnown(for: key, stored: car.chinaProfileSnapshot) { return current }
        guard let context = car.modelContext, car.isChinaKia, !car.regId.isEmpty,
              car.checkedLegacyProfile != car.regId else { return nil }
        car.checkedLegacyProfile = car.regId
        var request = FetchDescriptor<BBHTTPLog>(sortBy: [SortDescriptor(\BBHTTPLog.log.timestamp, order: .reverse)])
        request.fetchLimit = 100
        for entry in (try? context.fetch(request)) ?? [] {
            guard let snapshot = cache.historicalSnapshot(for: key, log: entry.log) else { continue }
            car.chinaProfileSnapshot = snapshot
            car.profileFetchedAt = entry.log.timestamp
            try? context.save()
            return cache.lastKnown(for: key, stored: snapshot)
        }
        return nil
    }

    @MainActor
    func fetchChinaVehicleProfile(vin: String, modelContext: ModelContext, force: Bool = false) async throws -> VehicleProfile {
        guard canUseChinaServices,
              let bb = safeVehicles.first(where: { $0.vin == vin }), bb.isLive, !bb.regId.isEmpty else {
            throw APIError(message: "账号或车辆未就绪")
        }
        let registration = bb.regId
        let scope = KiaVehicleProfileCache.Scope(account: id, vin: vin, registration: registration)
        let profile = try await KiaVehicleProfileCache.shared.profile(
            for: scope, stored: bb.chinaProfileSnapshot, force: force
        ) { [self] in
            let (api, token, vehicle) = try await chinaVehicleSession(vin: vin, modelContext: modelContext)
            guard vehicle.regId == registration else { throw CancellationError() }
            return try await api.fetchVehicleProfile(vehicle: vehicle, authToken: token)
        } save: { [self] profile, snapshot in
            guard bb.isLive, bb.account === self, bb.vin == vin, bb.regId == registration else {
                throw CancellationError()
            }
            bb.chinaProfileSnapshot = snapshot
            func text(_ key: String) -> String? {
                guard let value = profile.basic.string(key)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !value.isEmpty else { return nil }
                return value
            }
            bb.plateNo = text("plateNo")
            bb.projectNm = text("projectNm")?.uppercased()
            bb.bodyType = text("bodyType")?.lowercased()
            bb.modelName = text("modelName")
            bb.modelYear = profile.basic.int("modelYear") ?? bb.modelYear
            bb.carImageURL = text("carImageUrl")
            bb.cabinFeatureNames = profile.cabinFeatures.map(\.rawValue)
            bb.profileFetchedAt = Date()
            try modelContext.save()
        }
        try Task.checkCancellation()
        return profile
    }

    @MainActor
    func checkReservationReceipt(_ receipt: KiaReservationReceipt?, car: BBVehicle,
                                 context: ModelContext) async throws -> KiaReservationReceipt.Report {
        let registration = car.regId
        let (client, token, target) = try await chinaVehicleSession(vin: car.vin, modelContext: context)
        guard car.isLive, car.account === self, target.regId == registration else { throw CancellationError() }
        let result = try await client.reservationReport(receipt, vehicle: target, authToken: token)
        guard car.isLive, car.account === self, car.regId == registration else { throw CancellationError() }
        return result
    }

    @MainActor
    func setChinaEngineReservation(vin: String, draft: KiaEngineReservation.Draft, profile: VehicleProfile?,
                                   modelContext: ModelContext, onSubmission: (String?) -> Void = { _ in }) async throws -> KiaEngineReservation {
        guard canUseChinaServices else { throw KiaNccwService.Failure.missingSession }
        try await RemoteControlAuth.authorize("设置发动机预约")
        let (api, token, vehicle) = try await chinaVehicleSession(vin: vin, modelContext: modelContext)
        try Task.checkCancellation()
        return try await api.setEngineReservation(for: vehicle, authToken: token, draft: draft, profile: profile, onSubmission: onSubmission)
    }

    @MainActor
    func cancelChinaEngineReservation(vin: String, modelContext: ModelContext) async throws {
        guard canUseChinaServices else { throw KiaNccwService.Failure.missingSession }
        try await RemoteControlAuth.authorize("取消发动机预约")
        let (api, token, vehicle) = try await chinaVehicleSession(vin: vin, modelContext: modelContext)
        try Task.checkCancellation()
        try await api.cancelEngineReservation(for: vehicle, authToken: token)
    }

    @MainActor
    func refreshBLECapability(_ car: BBVehicle, context: ModelContext) async {
        guard car.bleFunc == nil else { return }
        try? await checkBLECapability(car, context: context)
    }

    @MainActor
    func checkBLECapability(_ car: BBVehicle, context: ModelContext) async throws {
        let (api, token, vehicle) = try await chinaVehicleSession(vin: car.vin, modelContext: context)
        let cars = try await api.fetchVehicles(authToken: token)
        try Task.checkCancellation()
        guard car.isLive, car.account === self, car.regId == vehicle.regId,
              let match = cars.first(where: { $0.vin == car.vin && $0.regId == car.regId }) else {
            throw APIError(message: "车辆信息不匹配")
        }
        car.bleFunc = match.bleFunc
    }

    @MainActor
    func bleKeys(_ car: BBVehicle, context: ModelContext) async throws -> KiaBLEKeys {
        let (api, token, vehicle) = try await chinaVehicleSession(vin: car.vin, modelContext: context)
        guard car.isLive, car.account === self, car.bleFunc == "1", vehicle.regId == car.regId else {
            throw APIError(message: "当前车辆不支持蓝牙钥匙")
        }
        return try api.bleKeys(for: vehicle, authToken: token)
    }

    @MainActor
    private func chinaVehicleSession(vin: String, modelContext: ModelContext)
        async throws -> (KiaChinaAPIClient, AuthToken, Vehicle) {
        guard canUseChinaServices else {
            throw APIError(message: "该功能适用于中国区起亚车辆")
        }
        try await initialize(modelContext: modelContext)
        guard let api = chinaAPI, let token = authToken,
              let bb = safeVehicles.first(where: { $0.vin == vin }),
              bb.isLive, bb.account === self, bb.accountId == id, !bb.regId.isEmpty else {
            throw APIError(message: "账号或车辆未就绪")
        }
        return (api, token, try bb.liveVehicle())
    }

    #if DEBUG
    @MainActor
    func checkReceiptAccess(vin: String, context: ModelContext) async -> String {
        do {
            let (client, token, target) = try await chinaVehicleSession(vin: vin, modelContext: context)
            // This selector is used locally, never sent to the server. No record content leaves the device.
            _ = try await client.pollActionStatus(msgId: UUID().uuidString, vehicle: target, authToken: token)
            return "VALID_LIST"
        } catch let error as APIError {
            return "REJECTED_" + String(describing: error.code)
        } catch { return "UNAVAILABLE" }
    }
    #endif

    @MainActor
    func applyChinaAction(_ action: KiaExtraAction, car: BBVehicle, context: ModelContext) async throws -> String {
        guard canUseChinaServices else { throw KiaNccwService.Failure.missingSession }
        let registration = car.regId
        try await RemoteControlAuth.authorize(action.title)
        let (api, token, target) = try await chinaVehicleSession(vin: car.vin, modelContext: context)
        var profile: VehicleProfile?
        if case .windows = action {
            profile = try await fetchChinaVehicleProfile(vin: car.vin, modelContext: context, force: true)
        }
        guard car.isLive, car.account === self, registration == target.regId, car.regId == registration else {
            throw CancellationError()
        }
        let submission = KiaChinaAPIClient.Submission()
        let message = try await KiaChinaAPIClient.$submission.withValue(submission) {
            try await api.submitExtra(action, vehicle: target, token: token, profile: profile)
        }
        if !submission.id.isEmpty {
            trackCommand(submission.id, title: action.title, car: car, target: target, client: api, token: token)
        }
        return message
    }

    @MainActor
    func queryChinaService(_ service: KiaServiceQuery, car: BBVehicle, month: String, page: Int, alternateMonth: Bool = false,
                           context: ModelContext) async throws -> [KiaServiceQuery.Section] {
        let (api, token, target) = try await chinaVehicleSession(vin: car.vin, modelContext: context)
        guard car.isLive, car.regId == target.regId else { throw CancellationError() }
        if service == .valet {
            let profile = try await fetchChinaVehicleProfile(vin: car.vin, modelContext: context)
            guard profile.valetModeOption == 1 else {
                throw APIError(message: profile.valetModeOption == 0 ? "本车不支持代客泊车模式" : "未确认本车的代客泊车能力")
            }
        }
        return try await api.query(service, vehicle: target, token: token, month: month, page: page, alternateMonth: alternateMonth)
    }

    @MainActor
    func fetchChinaMapLocation(for car: BBVehicle, context: ModelContext) async throws -> VehicleStatus.Location {
        try Task.checkCancellation()
        guard canUseChinaServices, let selection = BBVehicle.BindingIdentity(car, in: context),
              car.account === self, !selection.registration.isEmpty else { throw CancellationError() }
        let (api, token, target) = try await chinaVehicleSession(vin: selection.vin, modelContext: context)
        try Task.checkCancellation()
        guard selection.matches(car, in: context), car.account === self,
              selection.registration == target.regId else { throw CancellationError() }
        let point = try await api.fetchLocation(for: target, authToken: token)
        try Task.checkCancellation()
        guard selection.matches(car, in: context), car.account === self else { throw CancellationError() }
        return point
    }

    /// 中国区：取原始车辆状态（Auto Care 等页面用）
    @MainActor
    func fetchChinaRawStatus(vin: String, modelContext: ModelContext) async -> [String: Any]? {
        guard let api = chinaAPI, let token = self.authToken else { return nil }
        guard let bbVehicle = safeVehicles.first(where: { $0.vin == vin }) else { return nil }
        let vehicle = (try? bbVehicle.liveVehicle()) ?? Vehicle(
            vin: bbVehicle.vin, regId: bbVehicle.regId, model: bbVehicle.model,
            accountId: id, fuelType: bbVehicle.fuelType, generation: bbVehicle.generation,
            odometer: bbVehicle.odometer)
        return try? await api.fetchRawVehicleStatus(for: vehicle, authToken: token)
    }

    /// 取真正的中国区客户端：api 可能是 CachedAPIClient 包装，直接 as? 会失败
    @MainActor
    var chinaAPI: KiaChinaAPIClient? {
        guard canUseChinaServices, let api else { return nil }
        return ((api as? CachedAPIClient)?.underlyingClient ?? api) as? KiaChinaAPIClient
    }

    static func loginKey(brand: Brand, region: Region, username: String) -> String {
        let normalized = username.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return "\(brand.rawValue)|\(region.rawValue)|\(normalized)"
    }

}

// MARK: - API Client Management

extension BBAccount {
    @MainActor
    func initialize(modelContext: ModelContext) async throws {
        try await initialize(modelContext: modelContext, deviceType: nil)
    }

    @MainActor
    func initialize(modelContext: ModelContext, deviceType: DeviceType?) async throws {
        guard !Self.offlineReview || isSimulatedAccount else { throw CancellationError() }
        guard deviceType != .liveActivity || !requiresChinaManualRefresh else { throw CancellationError() }
        self.modelContextForMFA = modelContext
        try repairChinaWebLoginIdentity(modelContext: modelContext)

        // If MFA is pending, throw that error instead of trying to use a stale token
        if let mfaError = pendingMFAError {
            BBLogger.info(.auth, "BBAccount: MFA is pending, re-throwing MFA error")
            throw mfaError
        }

        // If a specific device type is requested, always reinitialize the API client
        if api == nil || deviceType != nil {
            HTTPLogSinkManager.shared.configureIfNeeded(with: modelContext.container)
            let logSink = if let deviceType {
                HTTPLogSinkManager.shared.createLogSink(for: deviceType)
            } else {
                HTTPLogSinkManager.shared.createLogSink()
            }

            // Hand the API client a way to write back any rotated
            // rmToken. We can't capture `self` directly — `BBAccount`
            // is a SwiftData @Model and the closure outlives this
            // method — so the callback re-fetches the account by id
            // and persists the new value through the same context.
            let accountId = id
            let onRotate: @MainActor @Sendable (String) -> Void = { newToken in
                let descriptor = FetchDescriptor<BBAccount>(
                    predicate: #Predicate { $0.id == accountId }
                )
                guard let account = try? modelContext.fetch(descriptor).first else {
                    BBLogger.warning(
                        .auth,
                        "BBAccount: rmToken rotated but matching account not found"
                    )
                    return
                }
                guard account.rememberMeToken != newToken else { return }
                account.rememberMeToken = newToken
                do {
                    try modelContext.save()
                    BBLogger.info(.auth, "BBAccount: persisted rotated rmToken")
                } catch {
                    BBLogger.error(.auth, "BBAccount: failed to save rotated rmToken: \(error)")
                }
            }

            let configuration = APIClientFactoryConfiguration(
                region: regionEnum,
                brand: brandEnum,
                username: username,
                password: password,
                refreshToken: refreshToken.isEmpty ? nil : refreshToken,
                pin: pin,
                accountId: id,
                modelContext: modelContext,
                logSink: logSink,
                rememberMeToken: rememberMeToken,
                deviceId: regionEnum == .china && brandEnum == .kia ? nil : deviceId,
                onRememberMeTokenRotated: onRotate
            )
            api = createAPIClient(configuration: configuration)
        }

        // Check if we have a valid persisted token
        if let existingToken = authToken, existingToken.isValid {
            BBLogger.info(.auth, "BBAccount: Using persisted auth token (expires: \(existingToken.expiresAt))")
            return
        }

        // Token is nil or expired, need to login
        BBLogger.info(.auth, "BBAccount: No valid token, performing login...")
        do {
            guard let api else {
                throw APIError(message: "API client not initialized")
            }
            // Generate a stable device ID (UUID) or do region/brand specific implementation
            // default UUID
            // -> api.configuration is updated with new id
            if deviceId == nil && !(regionEnum == .china && brandEnum == .kia) {
                deviceId = try await api.registerDevice()
                // Flush immediately rather than waiting on SwiftData's
                // autosave. The device id is what an MFA-gated backend
                // recognizes on the next login; losing it (app killed before
                // an autosave landed) means the next launch looks like a new
                // device and challenges for MFA again (BetterBlue#95).
                try? modelContext.save()
            }

            if let existing = authToken, chinaAPI != nil {
                try await recoverStatusSession(after: APIError(message: "Session expired", errorType: .invalidCredentials),
                                               rejectedToken: existing, modelContext: modelContext)
            } else {
                authToken = try await api.login()
            }

            // persist refresh token in Account (can be used for login when token expired)
            if !isSimulatedAccount, let token = authToken {
                refreshToken = token.refreshToken
            }

            // Clear any pending MFA error on successful login
            pendingMFAError = nil
            try? modelContext.save()
        } catch let error as APIError where error.errorType == .requiresMFA {
            // Store MFA error so other parallel operations know MFA is required
            pendingMFAError = error
            throw error
        }
    }

    /// The old Web login exchanged a real Kia token but persisted the form's
    /// selected brand. Recover only identities created by that Web login.
    @MainActor
    private func repairChinaWebLoginIdentity(modelContext: ModelContext) throws {
        guard !Self.offlineReview, !isSimulatedAccount, hasChinaWebLoginIdentity,
              brand != Brand.kia.rawValue || region != Region.china.rawValue else { return }

        brand = Brand.kia.rawValue
        region = Region.china.rawValue
        api = nil
        pendingMFAError = nil
        lastVehiclesFetch = nil

        // Keep the official session if it survived. An expired mock session
        // cannot be used to refresh credentials with Kia.
        if authToken?.accessToken.hasPrefix("fake_access_token_") == true {
            authToken = nil
            deviceId = nil
        }
        if refreshToken.hasPrefix("fake_refresh_token_") {
            refreshToken = ""
        }
        try modelContext.save()
    }

    /// Clears the cached session and forces a fresh login. Use when the
    /// server-side session has gone stale but the locally-stored token
    /// hasn't expired yet, so the app keeps failing with no way to recover
    /// short of deleting the account (BetterBlue#71).
    ///
    /// This is a FULL reset: the remember-me token and device id are
    /// dropped too. They're session artifacts the backends regenerate on a
    /// clean login — and a stale rotated rmToken (Kia US) or device
    /// registration is exactly what made "Reset Session" insufficient for
    /// an expired session (BetterBlue#84). Credentials and the refresh
    /// token (the EU accounts' long-lived credential) are preserved.
    @MainActor
    func resetSession(modelContext: ModelContext) async throws {
        guard !isDeleted, self.modelContext === modelContext,
              !Self.offlineReview || isSimulatedAccount else { throw CancellationError() }
        if canUseChinaServices { KiaChinaAPIClient.invalidateControlToken(accountId: id) }
        BBLogger.info(.auth, "BBAccount: resetting session")
        statusSessionRecovery?.cancel()
        authToken = nil
        api = nil
        pendingMFAError = nil
        rememberMeToken = nil
        deviceId = nil
        do {
            try modelContext.save()
        } catch {
            BBLogger.error(.auth, "BBAccount: failed to save after session reset: \(error)")
        }
        // Re-create the client and perform a fresh login.
        try await initialize(modelContext: modelContext)
    }

    @MainActor
    func sendMFA(otpKey: String, xid: String, method: MFAMethod = .sms) async throws {
        BBLogger.info(.mfa, "BBAccount: sendMFA requested for \(username)")

        // Don't re-initialize during MFA flow - that would trigger a new login and reset the otpKey
        // The API should already be initialized from the initial login attempt that triggered MFA
        let actualApi: any APIClientProtocol = if let cached = api as? CachedAPIClient {
            cached.underlyingClient
        } else if let api {
            api
        } else {
            BBLogger.error(.api, "BBAccount: API not initialized during MFA request")
            throw APIError(message: "API not initialized. Please try logging in again.", apiName: "BBAccount")
        }

        BBLogger.info(.mfa, "BBAccount: Using API type: \(type(of: actualApi))")
        guard actualApi.supportsMFA() else {
            BBLogger.error(.api, "BBAccount: MFA not supported for this API")
            throw APIError(message: "MFA not supported for this brand", apiName: "BBAccount")
        }
        try await actualApi.sendMFACode(xid: xid, otpKey: otpKey, method: method)
    }

    @MainActor
    func verifyMFA(otpKey: String, xid: String, otp: String) async throws {
        // Don't re-initialize during MFA flow - that would trigger a new login and reset the otpKey
        // The API should already be initialized from the initial login attempt that triggered MFA
        let actualApi: any APIClientProtocol = if let cached = api as? CachedAPIClient {
            cached.underlyingClient
        } else if let api {
            api
        } else {
            throw APIError(message: "API not initialized. Please try logging in again.", apiName: "BBAccount")
        }

        guard actualApi.supportsMFA() else {
            throw APIError(message: "MFA not supported for this brand", apiName: "BBAccount")
        }

        // Step 1: Verify OTP - returns rmToken and sid
        let (newRememberMeToken, verifyOTPSid) = try await actualApi.verifyMFACode(xid: xid, otpKey: otpKey, code: otp)

        // Store the remember me token for future logins
        self.rememberMeToken = newRememberMeToken

        // Step 2: Complete login by calling authUser again with rmtoken and sid
        // Use the same API client - don't re-initialize as that would trigger another login
        let finalAuthToken = try await actualApi.completeMFALogin(sid: verifyOTPSid, rmToken: newRememberMeToken)
        self.authToken = finalAuthToken
        // Clear pending MFA error now that MFA is complete
        self.pendingMFAError = nil

        // Persist the just-earned session immediately. Everything the next
        // launch needs to avoid re-challenging — the remember-me token, the
        // serialized auth token, and the device id the backend just accepted
        // — lives on this model, and waiting for an autosave risks losing it
        // if the app is killed after the user dismisses the MFA sheet
        // (BetterBlue#95).
        if let modelContext = modelContextForMFA {
            do {
                try modelContext.save()
            } catch {
                BBLogger.error(.auth, "BBAccount: failed to persist session after MFA: \(error)")
            }
        }

        BBLogger.info(.api, "BBAccount: MFA complete - final session: \(finalAuthToken.accessToken.prefix(20))...")
    }

    /// Determines if an error should trigger a full re-authentication.
    ///
    /// Only errors that genuinely indicate the session is no longer
    /// valid should clear the auth token and trigger a fresh `login()`
    /// (which on Kia means another `authUser` call, and after enough
    /// of those Kia's anti-fraud logic challenges the rmToken and
    /// forces MFA again). Transient failures — server errors,
    /// concurrent-request rejections, network blips — are surfaced to
    /// the caller without touching the session.
    private func shouldReauthenticate(for error: APIError) -> Bool {
        switch error.errorType {
        case .invalidCredentials,
             .invalidVehicleSession,
             .failedRetryLogin,
             .kiaInvalidRequest:
            return true
        case .requiresMFA,
             .invalidPin,
             .serverError,
             .concurrentRequest,
             .regionNotSupported,
             .featureNotSupported,
             .statusVerificationTimeout,
             .general:
            return false
        }
    }

    @MainActor
    private func handleAPIError(_ error: APIError, modelContext: ModelContext) async throws {
        // A request that went out before a parallel login hit an MFA
        // challenge. Surface the challenge instead of re-initializing:
        // dropping `api` would discard the client holding the challenge's
        // state, and verifying would then fail with "API not initialized".
        if let pendingMFAError {
            throw pendingMFAError
        }

        // 中国区：invalidVehicleSession(4002) 只是设备未注册，绝不能清 token
        // （否则刚用 WebView 登录拿到的 token 会被抹掉，重启后彻底登录不上）
        if brandEnum == .kia && regionEnum == .china && error.errorType == .kiaInvalidRequest {
            BBLogger.info(.api, "BBAccount: China 4002 — 保留 token，交由客户端重注册设备")
            return
        }

        BBLogger.info(.api, "BBAccount: API error (\(error.errorType)) detected, performing full re-initialization...")

        clearAPICache()
        self.api = nil
        self.authToken = nil

        // Deliberately KEEP `deviceId` and `rememberMeToken` here. They are not
        // session artifacts — they are the device-trust anchors that let an
        // MFA-gated backend recognize this install and skip the OTP challenge:
        // Hyundai Canada matches the `deviceid` header (its only mechanism —
        // the region has no refresh endpoint, so every re-login is a password
        // login and an unrecognized device answers with errorCode 7110), and
        // Kia USA sends `rememberMeToken` as the `rmtoken` login header.
        // Clearing them on a routine session expiry made every re-auth look
        // like a brand-new device, so Canadian users were re-verifying MFA on
        // each launch (BetterBlue#95). Only the explicit user-initiated
        // `resetSession()` drops them. If a trust anchor really is dead the
        // backend says so by challenging, which is the correct outcome.
        try await initialize(modelContext: modelContext)

        guard let api, let authToken else {
            throw APIError.failedRetryLogin()
        }
        let fetchedVehicles = try await api.fetchVehicles(authToken: authToken)
        updateVehicles(vehicles: fetchedVehicles)

        BBLogger.info(.api, "BBAccount: Re-initialization complete")
    }

    var usesChinaControlPIN: Bool { regionEnum == .china && brandEnum == .kia }

    static func validChinaPIN(_ value: String) -> Bool {
        (4...6).contains(value.count) && value.allSatisfy { $0.isASCII && $0.isNumber }
    }

    @MainActor
    func saveChinaPIN(_ value: String, context: ModelContext) throws {
        guard !isDeleted, modelContext === context, canUseChinaServices else { throw CancellationError() }
        guard Self.validChinaPIN(value) else {
            throw KiaUserCenterError.endpointUnavailable("请输入 4 至 6 位数字 PIN")
        }
        guard value != pin else { return }
        let previous = pin
        pin = value
        do { try context.save() }
        catch { pin = previous; throw error }
        // The API client captures the PIN at initialization. Retain the login session.
        KiaChinaAPIClient.invalidateControlToken(accountId: id)
        api = nil
    }

    @MainActor
    func clearAPICache() {
        if let cachedClient = api as? CachedAPIClient {
            cachedClient.clearCache()
        }
    }

    @MainActor
    var cacheStatistics: CacheStatistics? {
        (api as? CachedAPIClient)?.cacheStatistics
    }
}

// MARK: - Vehicle Data Management

extension BBAccount {
    @MainActor
    func loadVehicles(modelContext: ModelContext) async throws {
        guard pendingMFAError == nil, let api, let authToken else {
            try await initialize(modelContext: modelContext)
            return try await loadVehicles(modelContext: modelContext)
        }

        // An onboarding check must bypass the detail cache. A failed check keeps
        // the web session available for retry and never reconciles an empty list.
        if let chinaAPI, safeVehicles.isEmpty {
            let vehicles = try await chinaAPI.fetchBoundVehicles(authToken: authToken)
            updateVehicles(vehicles: vehicles)
            if let first = vehicles.first {
                _ = try? await fetchChinaVehicleProfile(vin: first.vin, modelContext: modelContext)
            }
            return
        }

        do {
            let fetchedVehicles = try await api.fetchVehicles(authToken: authToken)
            updateVehicles(vehicles: fetchedVehicles)
        } catch let error as APIError where shouldReauthenticate(for: error) {
            try await handleAPIError(error, modelContext: modelContext)
            guard let api = self.api, let authToken = self.authToken else {
                throw APIError.failedRetryLogin()
            }
            let fetchedVehicles = try await api.fetchVehicles(authToken: authToken)
            updateVehicles(vehicles: fetchedVehicles)
        }
    }

    /// On the phone, China reads come from the foreground manual refresh.
    /// Watch and Shortcuts may explicitly request a single cached snapshot.
    @MainActor
    func fetchVehicleStatus(
        for bbVehicle: BBVehicle,
        modelContext: ModelContext,
        cached: Bool = true,
        bypassLocalCache: Bool = false,
        singleAttempt: Bool = false,
        reason: VehicleRefreshCoordinator.Reason? = nil
    ) async throws -> VehicleStatus {
        func checkReadAccess() throws {
            guard bbVehicle.isLive, bbVehicle.account === self, bbVehicle.accountId == id,
                  !Self.offlineReview || isSimulatedAccount else { throw CancellationError() }
            guard requiresChinaManualRefresh else { return }
            guard canUseChinaServices, bypassLocalCache, singleAttempt else { throw CancellationError() }
            if let reason {
                guard VehicleRefreshCoordinator.shared.allowsRefresh(for: self, reason: reason)
                else { throw CancellationError() }
            } else if !cached {
                // A Watch appearance refresh started before migration is not an explicit snapshot.
                throw CancellationError()
            }
        }
        try Task.checkCancellation()
        guard bbVehicle.isLive, bbVehicle.account === self, bbVehicle.accountId == id else { throw CancellationError() }
        try repairChinaWebLoginIdentity(modelContext: modelContext)
        try checkReadAccess()
        if pendingMFAError != nil || api == nil || authToken == nil {
            try await initialize(modelContext: modelContext)
        }

        // China status endpoints take regId. Some of those vehicles have no vehicleKey.
        if brandEnum == .kia && regionEnum != .europe && regionEnum != .china && bbVehicle.vehicleKey == nil {
            try await loadVehicles(modelContext: modelContext)
            guard bbVehicle.isLive else { throw CancellationError() }
            guard bbVehicle.vehicleKey != nil else {
                throw APIError(message: "Vehicle status key unavailable", errorType: .invalidVehicleSession)
            }
        }

        guard let initial = authToken else { throw APIError.failedRetryLogin() }
        let sessionWasValid = initial.isValid
        if !sessionWasValid {
            try await recoverStatusSession(after: APIError(message: "Session expired", errorType: .invalidCredentials),
                                           rejectedToken: initial, modelContext: modelContext)
        }
        guard let requestToken = authToken else { throw APIError.failedRetryLogin() }
        func request(_ token: AuthToken) async throws -> VehicleStatus {
            try Task.checkCancellation()
            try checkReadAccess()
            guard let api else { throw APIError.failedRetryLogin() }
            let client = bypassLocalCache ? ((api as? CachedAPIClient)?.underlyingClient ?? api) : api
            if singleAttempt, let china = client as? KiaChinaAPIClient {
                if !cached { return try await china.refreshChinaVehicle(bbVehicle.liveVehicle(), authToken: token) }
                return try await china.fetchVehicleStatus(for: bbVehicle.liveVehicle(), authToken: token,
                                                          cached: true, allowDeviceRetry: false)
            }
            return try await client.fetchVehicleStatus(for: bbVehicle.liveVehicle(), authToken: token, cached: cached)
        }
        let status: VehicleStatus
        do {
            status = try await request(requestToken)
        } catch let error as APIError where sessionWasValid && (
            (!singleAttempt && shouldReauthenticate(for: error)) ||
            (singleAttempt && bbVehicle.isChinaKia && error.errorType == .invalidCredentials && error.code == 401)
        ) {
            // Only replay a rejected read after authentication. Never retry battery protection or commands.
            try await recoverStatusSession(after: error, rejectedToken: requestToken, modelContext: modelContext)
            guard let fresh = authToken else { throw APIError.failedRetryLogin() }
            status = try await request(fresh)
        }
        try Task.checkCancellation()
        guard bbVehicle.isLive else { throw CancellationError() }
        if !bypassLocalCache && !Self.offlineReview {
            LiveActivityManager.shared.updateActivity(for: bbVehicle, status: status, modelContext: modelContext)
        }
        return status
    }

    @MainActor
    private func recoverStatusSession(after error: APIError, rejectedToken: AuthToken, modelContext: ModelContext) async throws {
        if let statusSessionRecovery { return try await statusSessionRecovery.value }
        if let current = authToken, current.accessToken != rejectedToken.accessToken, current.isValid { return }
        let recovery = Task {
            if error.errorType == .invalidCredentials, let china = chinaAPI {
                let fresh = try await china.refresh(authToken: rejectedToken)
                try Task.checkCancellation()
                authToken = fresh
                refreshToken = fresh.refreshToken
                clearAPICache()
                try modelContext.save()
            } else {
                try await handleAPIError(error, modelContext: modelContext)
            }
        }
        statusSessionRecovery = recovery
        defer { statusSessionRecovery = nil }
        try await recovery.value
    }

    /// Maximum age of the cached vehicle list before
    /// `fetchAndUpdateVehicleStatus` will re-fetch vehicles alongside
    /// the requested status. Two hours covers the day-to-day staleness
    /// (model name, fuelType, generation, vehicleKey, odometer) without
    /// adding meaningful traffic — vehicle metadata barely changes.
    static let vehicleListMaxAge: TimeInterval = 2 * 3600

    @MainActor
    func fetchAndUpdateVehicleStatus(
        for vehicle: BBVehicle,
        modelContext: ModelContext,
        cached: Bool = true,
        forceVehicleListRefresh: Bool = false
    ) async throws {
        guard vehicle.isLive, vehicle.account === self, vehicle.accountId == id else { throw CancellationError() }
        let reason: VehicleRefreshCoordinator.Reason = forceVehicleListRefresh || !cached ? .manualRefresh : .homePageVisible
        guard VehicleRefreshCoordinator.shared.allowsRefresh(for: self, reason: reason) else { return }
        try repairChinaWebLoginIdentity(modelContext: modelContext)
        // Decide whether to also refresh the vehicle list. Manual user
        // refreshes always do (`forceVehicleListRefresh: true`). Background
        // / widget reads only do when the list is older than the threshold.
        let isStale: Bool = {
            guard let last = lastVehiclesFetch else { return true }
            return Date().timeIntervalSince(last) > Self.vehicleListMaxAge
        }()

        if forceVehicleListRefresh || isStale {
            do {
                BBLogger.info(
                    .api,
                    "BBAccount: refreshing vehicle list before status (force=\(forceVehicleListRefresh), stale=\(isStale))"
                )
                try await loadVehicles(modelContext: modelContext)
            } catch {
                if forceVehicleListRefresh {
                    // The user explicitly asked for fresh data — don't
                    // silently skip past a list-fetch failure.
                    throw error
                } else {
                    // Best-effort on automatic paths: log and proceed
                    // with a stale list so the user still gets a status
                    // update from the periodic poll.
                    BBLogger.warning(
                        .api,
                        "BBAccount: vehicle list refresh failed during background poll, falling back to cached list: \(error)"
                    )
                }
            }
        }

        try await VehicleRefreshCoordinator.shared.refresh(
            vehicle, context: modelContext, reason: reason,
            cached: cached || regionEnum == .china
        )
    }

    @MainActor
    func updateVehicles(vehicles: [Vehicle]) {
        guard let modelContext else {
            BBLogger.error(.api, "BBAccount: Model context not available for updating vehicles")
            return
        }

        // Create a map of existing BBVehicles by VIN for quick lookup
        var existingVehicleMap: [String: BBVehicle] = [:]
        var maxSortOrder = 0

        for bbVehicle in safeVehicles {
            existingVehicleMap[bbVehicle.vin] = bbVehicle
            maxSortOrder = max(maxSortOrder, bbVehicle.sortOrder)
        }

        // Track which vehicles we've processed and create new ones
        var processedVINs = Set<String>()
        var newVehiclesToAdd: [BBVehicle] = []

        // First pass: Update existing vehicles and track new ones
        for (index, vehicle) in vehicles.enumerated() {
            processedVINs.insert(vehicle.vin)

            if let existingBBVehicle = existingVehicleMap[vehicle.vin] {
                // Update existing vehicle's core data (but preserve UI state like custom names, etc.)
                existingBBVehicle.regId = vehicle.regId
                existingBBVehicle.model = vehicle.model
                existingBBVehicle.bleFunc = vehicle.bleFunc
                existingBBVehicle.nicknamePlate = vehicle.nicknamePlate
                existingBBVehicle.fuelTypeRaw = FuelType.gas.rawValue
                existingBBVehicle.fuelTypeOverrideRaw = nil
                existingBBVehicle.evStatus = nil
                existingBBVehicle.generation = vehicle.generation
                // Not every region's vehicle list reports an odometer
                // (Hyundai Canada's never does — it comes from the status
                // refresh instead). A zero here means "not reported", so
                // keep the stored reading rather than resetting it.
                if vehicle.odometer.length > 0 {
                    existingBBVehicle.odometer = vehicle.odometer
                }
                existingBBVehicle.modelYear = vehicle.modelYear ?? existingBBVehicle.modelYear
                existingBBVehicle.vehicleKey = vehicle.vehicleKey
                // EU picks CCS2 vs legacy command bodies from this flag.
                // It used to be set only when the row was created, so
                // cars added before the CCS2 parse fix (`!= 0`, was
                // `== 1`) kept a stale `false` and every command went to
                // the legacy v1 endpoints — climate included, with its
                // duration in the legacy `igniOnDuration` slot instead
                // of the CCS2 `ignitionDuration`.
                existingBBVehicle.maybeMarketOptions = vehicle.marketOptions
            } else {
                // Create new vehicle
                let bbVehicle = BBVehicle(from: vehicle)
                bbVehicle.sortOrder = maxSortOrder + index + 1
                modelContext.insert(bbVehicle)
                bbVehicle.account = self
                newVehiclesToAdd.append(bbVehicle)
            }
        }

        // Second pass: Remove vehicles that no longer exist
        for bbVehicle in safeVehicles.reversed() where !processedVINs.contains(bbVehicle.vin) {
            modelContext.delete(bbVehicle)
            if let vehicles = self.vehicles, let index = vehicles.firstIndex(of: bbVehicle) {
                self.vehicles?.remove(at: index)
            }
        }

        // Third pass: Add any new vehicles to the relationship
        for newVehicle in newVehiclesToAdd {
            if self.vehicles == nil {
                self.vehicles = []
            }
            self.vehicles?.append(newVehicle)
        }

        // Mark the list as fresh — drives the staleness check in
        // `fetchAndUpdateVehicleStatus(forceVehicleListRefresh:)`.
        lastVehiclesFetch = Date()

        do {
            try modelContext.save()
        } catch {
            BBLogger.error(.api, "BBAccount: Failed to update vehicles in SwiftData: \(error)")
        }
    }
}

// MARK: - Vehicle Commands

extension BBAccount {
    /// Whether a failed command may be re-sent after re-authenticating.
    ///
    /// Commands change vehicle state, so a blind retry can act on the car
    /// twice. Only retry when the error proves the backend rejected the
    /// request before it reached the vehicle — an authentication failure.
    /// `kiaInvalidRequest` is deliberately excluded: it is a generic
    /// "request rejected" that Kia's anti-fraud layer can return *after*
    /// accepting a command, so retrying it risks a second lock/unlock.
    private func shouldRetryCommand(after error: APIError) -> Bool {
        switch error.errorType {
        case .invalidCredentials, .invalidVehicleSession, .failedRetryLogin:
            return true
        default:
            return false
        }
    }

    @MainActor
    @discardableResult
    func sendCommand(
        for bbVehicle: BBVehicle,
        command: VehicleCommand,
        modelContext: ModelContext,
        climatePresetName: String? = nil,
        climatePresetIcon: String? = nil,
        preflight: (@MainActor () throws -> Void)? = nil,
        onReceipt: (@MainActor (String) -> Void)? = nil
    ) async throws -> VehicleCommandOutcome {
        guard let selection = BBVehicle.BindingIdentity(bbVehicle, in: modelContext),
              bbVehicle.account === self else { throw CancellationError() }
        let registration = selection.registration
        func stillSelected() -> Bool {
            selection.matches(bbVehicle, in: modelContext) && bbVehicle.account === self
        }
        let isClimate: Bool
        switch command {
        case .startClimate, .stopClimate: isClimate = bbVehicle.isChinaKia
        default: isClimate = false
        }
        if isClimate && !Self.pendingClimate.insert(registration).inserted {
            throw APIError(message: "已有启动或停止请求正在处理中。")
        }
        defer { if isClimate { Self.pendingClimate.remove(registration) } }
        if Self.offlineReview {
            guard brandEnum == .fake else { throw CancellationError() }
        } else {
            try await RemoteControlAuth.authorize(command.verificationAction)
        }
        guard stillSelected() else { throw CancellationError() }
        // Authenticate once per user action, including a session rebuild or retry.
        let allowAuthRetry = pendingMFAError == nil && api != nil && authToken != nil
        if !allowAuthRetry { try await initialize(modelContext: modelContext) }
        try Task.checkCancellation()
        try preflight?()
        guard stillSelected() else { throw CancellationError() }
        guard pendingMFAError == nil, let api, let authToken else { throw APIError.failedRetryLogin() }

        // For Kia vehicles, ensure vehicleKey is populated by refreshing if needed
        if brandEnum == .kia && regionEnum != .europe && regionEnum != .china && bbVehicle.vehicleKey == nil {
            BBLogger.debug(.api, "BBAccount: Kia vehicle missing vehicleKey, fetching fresh data...")
            let fetchedVehicles = try await api.fetchVehicles(authToken: authToken)

            guard stillSelected() else { throw CancellationError() }
            guard let matchingVehicle = fetchedVehicles.first(where: { $0.vin == bbVehicle.vin }) else {
                throw APIError.logError("Vehicle not found in fetched data", apiName: "BBAccount")
            }

            bbVehicle.vehicleKey = matchingVehicle.vehicleKey
            BBLogger.debug(.api, "BBAccount: Updated vehicleKey for VIN: \(bbVehicle.vin)")
        }

        // Start Live Activity monitoring for long-running commands
        let activityType: LiveActivityType = switch command {
        case .startClimate: .climate
        default: .none
        }

        if activityType != .none && !bbVehicle.isChinaKia && !Self.offlineReview {
            LiveActivityManager.shared.startCommandActivity(
                for: bbVehicle,
                type: activityType,
                modelContext: modelContext,
                climatePresetName: climatePresetName,
                climatePresetIcon: climatePresetIcon
            )
        }

        do {
            let outcome: VehicleCommandOutcome
            do {
                try Task.checkCancellation()
                try preflight?()
                guard stillSelected() else { throw CancellationError() }
                let target = try bbVehicle.liveVehicle()
                if case .startClimate = command, isClimate,
                   var saved = bbVehicle.offlinePages.load(ReservationNotice.key, as: KiaReservationReceipt.self)?.value,
                   !saved.cancelled, abs(saved.scheduled.timeIntervalSinceNow) <= 30 {
                    saved.manualStartNearby = true
                    _ = bbVehicle.offlinePages.save(saved, as: ReservationNotice.key)
                }
                let submission = KiaChinaAPIClient.Submission()
                outcome = try await KiaChinaAPIClient.$submission.withValue(submission) {
                    try await api.sendCommandWithOutcome(for: target, command: command, authToken: authToken)
                }
                guard stillSelected() else { return outcome }
                if bbVehicle.isChinaKia, let china = chinaAPI {
                    // A caller that journals the command (Watch) owns
                    // receipt tracking; don't poll the same receipt twice.
                    if let onReceipt {
                        if !submission.id.isEmpty { onReceipt(submission.id) }
                    } else {
                        trackCommand(submission.id, title: command.verificationAction, car: bbVehicle,
                                     target: target, client: china, token: authToken, engine: isClimate)
                    }
                    return outcome
                }
            } catch let error as APIError where !isClimate && allowAuthRetry && shouldRetryCommand(after: error) {
                guard stillSelected() else { throw CancellationError() }
                try await recoverStatusSession(after: error, rejectedToken: authToken, modelContext: modelContext)
                guard let api = self.api, let fresh = self.authToken else { throw APIError.failedRetryLogin() }
                try Task.checkCancellation()
                try preflight?()
                guard stillSelected() else { throw CancellationError() }
                let target = try bbVehicle.liveVehicle()
                let submission = KiaChinaAPIClient.Submission()
                outcome = try await KiaChinaAPIClient.$submission.withValue(submission) {
                    try await api.sendCommandWithOutcome(for: target, command: command, authToken: fresh)
                }
                guard stillSelected() else { return outcome }
                if bbVehicle.isChinaKia, let china = chinaAPI {
                    if let onReceipt {
                        if !submission.id.isEmpty { onReceipt(submission.id) }
                    } else {
                        trackCommand(submission.id, title: command.verificationAction, car: bbVehicle,
                                     target: target, client: china, token: fresh, engine: isClimate)
                    }
                    return outcome
                }
            }
            if bbVehicle.isChinaKia {
                NotificationCenter.default.post(name: .kiaCommandSent, object: "尚未取得执行回执")
            } else {
                VehicleRefreshCoordinator.shared.commandCompleted(bbVehicle, context: modelContext)
            }
            return outcome
        } catch let error as APIError where error.errorType == .statusVerificationTimeout {
            if stillSelected() { VehicleRefreshCoordinator.shared.commandCompleted(bbVehicle, context: modelContext) }
            throw error
        }
    }

    @MainActor
    private func trackCommand(_ receipt: String, title: String, car: BBVehicle, target: Vehicle,
                              client: KiaChinaAPIClient, token: AuthToken, engine: Bool = false) {
        let registration = target.regId
        guard car.isLive, car.account === self, car.regId == registration else { return }
        let key = id.uuidString + "|" + registration + "|" + (engine ? "engine" : receipt)
        Self.commandChecks.removeValue(forKey: key)?.cancel()
        NotificationCenter.default.post(name: .kiaCommandSent, object: receipt.isEmpty
            ? "\(title)已受理，缺少指令编号，请核对车辆状态" : "\(title)已受理，正在查询执行记录")
        guard !receipt.isEmpty else { return }
        Self.commandChecks[key] = ReceiptExecution.run(registration) { [weak self, weak car] in
            defer { if !Task.isCancelled { Self.commandChecks[key] = nil } }
            let result = try? await client.waitForCommandReport(msgId: receipt, vehicle: target, authToken: token) {
                guard let self, let car else { return false }
                return car.isLive && car.account === self && car.regId == registration && self.chinaAPI === client
            }
            guard !Task.isCancelled, let self, let car, car.isLive, car.account === self,
                  car.regId == registration, self.chinaAPI === client else { return }
            var detail = result?.record
            if case .fail = result?.status, title.hasPrefix("远程启动"), car.engineOn == true,
               let updated = car.lastUpdated, (0...120).contains(Date().timeIntervalSince(updated)) {
                detail = [detail, "最近车况显示发动机已启动，重复启动可能失败。"].compactMap { $0 }.joined(separator: "\n")
            }
            await ReceiptExecution.notify(title, result?.status.rawValue ?? "UNKNOWN", detail)
        }
    }

    @MainActor
    func lowBeamAndHorn(_ vehicle: BBVehicle, modelContext: ModelContext) async throws {
        guard canUseChinaServices else { throw KiaNccwService.Failure.missingSession }
        try await RemoteControlAuth.authorize("开启近光灯并鸣笛")
        guard vehicle.isLive, vehicle.account === self else { throw CancellationError() }
        let (api, token, target) = try await chinaVehicleSession(vin: vehicle.vin, modelContext: modelContext)
        guard target.regId == vehicle.regId else { throw APIError(message: "请重新选择车辆") }
        try Task.checkCancellation()
        let receipt = try await api.hornAndLight(vehicle: target, authToken: token, lowBeam: true)
        trackCommand(receipt, title: "近光灯及鸣笛", car: vehicle, target: target, client: api, token: token)
    }

    /// Single read of an existing China command receipt. Never
    /// re-sends the command; used to resolve a journaled Watch
    /// command after the Watch app was killed mid-flight.
    @MainActor
    func pollChinaCommandReceipt(
        _ receipt: String,
        vehicle: BBVehicle,
        modelContext: ModelContext
    ) async throws -> KiaChinaAPIClient.ActionStatus {
        let (api, token, target) = try await chinaVehicleSession(vin: vehicle.vin, modelContext: modelContext)
        guard target.regId == vehicle.regId else { throw APIError(message: "请重新选择车辆") }
        return try await api.pollActionStatus(msgId: receipt, vehicle: target, authToken: token)
    }

    @MainActor
    @discardableResult
    func lockVehicle(_ vehicle: BBVehicle, modelContext: ModelContext,
                     onReceipt: (@MainActor (String) -> Void)? = nil) async throws -> VehicleCommandOutcome {
        try await sendCommand(for: vehicle, command: .lock, modelContext: modelContext, onReceipt: onReceipt)
    }

    @MainActor
    @discardableResult
    func unlockVehicle(_ vehicle: BBVehicle, modelContext: ModelContext,
                       onReceipt: (@MainActor (String) -> Void)? = nil) async throws -> VehicleCommandOutcome {
        try await sendCommand(for: vehicle, command: .unlock, modelContext: modelContext, onReceipt: onReceipt)
    }

    // MARK: - 中国区独有控车

    @MainActor
    @discardableResult
    func hornAndFlash(_ vehicle: BBVehicle, modelContext: ModelContext) async throws -> VehicleCommandOutcome {
        try await sendCommand(for: vehicle, command: .hornAndLights, modelContext: modelContext)
    }

    @MainActor
    @discardableResult
    func flashLights(_ vehicle: BBVehicle, modelContext: ModelContext) async throws -> VehicleCommandOutcome {
        try await sendCommand(for: vehicle, command: .flashLights, modelContext: modelContext)
    }

    @MainActor
    @discardableResult
    func openWindows(_ vehicle: BBVehicle, modelContext: ModelContext) async throws -> VehicleCommandOutcome {
        try await sendCommand(for: vehicle, command: .openWindows, modelContext: modelContext)
    }

    @MainActor
    @discardableResult
    func closeWindows(_ vehicle: BBVehicle, modelContext: ModelContext) async throws -> VehicleCommandOutcome {
        try await sendCommand(for: vehicle, command: .closeWindows, modelContext: modelContext)
    }

    @MainActor
    @discardableResult
    func unlockTrunk(_ vehicle: BBVehicle, modelContext: ModelContext) async throws -> VehicleCommandOutcome {
        try await sendCommand(for: vehicle, command: .unlockTrunk, modelContext: modelContext)
    }

    @MainActor
    @discardableResult
    func startClimate(
        _ vehicle: BBVehicle,
        options: ClimateOptions? = nil,
        modelContext: ModelContext,
        presetName: String? = nil,
        presetIcon: String? = nil,
        preflight: (@MainActor () throws -> Void)? = nil,
        onReceipt: (@MainActor (String) -> Void)? = nil
    ) async throws -> VehicleCommandOutcome {
        var resolvedPresetName = presetName
        var resolvedPresetIcon = presetIcon
        guard vehicle.isLive, vehicle.account === self, vehicle.accountId == id else { throw CancellationError() }
        let climateOptions: ClimateOptions

        if let options {
            climateOptions = options
        } else {
            // Use vehicle's climate presets: selected preset first, then first available preset, then default
            if let selectedPreset = vehicle.safeClimatePresets.first(where: { $0.isSelected }) {
                climateOptions = selectedPreset.climateOptions
                resolvedPresetName = resolvedPresetName ?? selectedPreset.name
                resolvedPresetIcon = resolvedPresetIcon ?? selectedPreset.iconName
            } else if let firstPreset = vehicle.safeClimatePresets.first {
                climateOptions = firstPreset.climateOptions
                resolvedPresetName = resolvedPresetName ?? firstPreset.name
                resolvedPresetIcon = resolvedPresetIcon ?? firstPreset.iconName
            } else {
                climateOptions = ClimateOptions(preferredUnits: AppSettings.shared.preferredTemperatureUnit)
            }
        }

        return try await sendCommand(
            for: vehicle,
            command: .startClimate(brandEnum == .fake ? SimulatedClimate.options(climateOptions) : climateOptions),
            modelContext: modelContext,
            climatePresetName: resolvedPresetName,
            climatePresetIcon: resolvedPresetIcon,
            preflight: preflight,
            onReceipt: onReceipt
        )
    }

    @MainActor
    @discardableResult
    func stopClimate(_ vehicle: BBVehicle, modelContext: ModelContext,
                     onReceipt: (@MainActor (String) -> Void)? = nil) async throws -> VehicleCommandOutcome {
        try await sendCommand(for: vehicle, command: .stopClimate, modelContext: modelContext, onReceipt: onReceipt)
    }
}

// MARK: - Surround View

extension BBAccount {
    /// Asks the vehicle to take a fresh surround-view capture. Returns
    /// once the request is accepted — the vehicle then wakes its
    /// cameras, shoots, and uploads, which takes a few minutes.
    @MainActor
    func requestSurroundViewCapture(for bbVehicle: BBVehicle, modelContext: ModelContext) async throws {
        guard bbVehicle.isLive, bbVehicle.account === self else { throw CancellationError() }
        if Self.offlineReview {
            guard brandEnum == .fake else { throw CancellationError() }
        } else {
            try await RemoteControlAuth.authorize("请求车辆拍摄环视影像")
        }
        if pendingMFAError != nil || api == nil || authToken == nil {
            try await initialize(modelContext: modelContext)
        }
        guard pendingMFAError == nil, let api, let authToken else { throw APIError.failedRetryLogin() }
        guard bbVehicle.isLive, bbVehicle.account === self else { throw CancellationError() }
        let vehicle = try bbVehicle.liveVehicle()

        do {
            try Task.checkCancellation()
            try await api.requestSurroundViewCapture(for: vehicle, authToken: authToken)
        } catch let error as APIError where shouldReauthenticate(for: error) {
            try await handleAPIError(error, modelContext: modelContext)
            guard let api = self.api, let authToken = self.authToken else {
                throw APIError.failedRetryLogin()
            }
            try Task.checkCancellation()
            try await api.requestSurroundViewCapture(for: vehicle, authToken: authToken)
        }
    }

    /// The captures the server is holding for a vehicle, newest first.
    /// Never triggers a new capture.
    @MainActor
    func fetchSurroundViewCaptures(
        for bbVehicle: BBVehicle,
        modelContext: ModelContext
    ) async throws -> [SurroundViewCapture] {
        guard pendingMFAError == nil, let api, let authToken else {
            try await initialize(modelContext: modelContext)
            return try await fetchSurroundViewCaptures(for: bbVehicle, modelContext: modelContext)
        }

        let vehicle = try bbVehicle.liveVehicle()

        do {
            return try await api.fetchSurroundViewCaptures(for: vehicle, authToken: authToken)
        } catch let error as APIError where shouldReauthenticate(for: error) {
            try await handleAPIError(error, modelContext: modelContext)
            guard let api = self.api, let authToken = self.authToken else {
                throw APIError.failedRetryLogin()
            }
            return try await api.fetchSurroundViewCaptures(for: vehicle, authToken: authToken)
        }
    }

    /// Fills in one capture's imagery, for regions that list captures
    /// without it. A no-op where the images arrived with the listing, so
    /// callers can call it for whatever the user selected.
    @MainActor
    func fetchSurroundViewImagery(
        for capture: SurroundViewCapture,
        bbVehicle: BBVehicle,
        modelContext: ModelContext
    ) async throws -> SurroundViewCapture {
        guard pendingMFAError == nil, let api, let authToken else {
            try await initialize(modelContext: modelContext)
            return try await fetchSurroundViewImagery(
                for: capture,
                bbVehicle: bbVehicle,
                modelContext: modelContext
            )
        }

        let vehicle = try bbVehicle.liveVehicle()

        do {
            return try await api.fetchSurroundViewImagery(
                for: capture,
                vehicle: vehicle,
                authToken: authToken
            )
        } catch let error as APIError where shouldReauthenticate(for: error) {
            try await handleAPIError(error, modelContext: modelContext)
            guard let api = self.api, let authToken = self.authToken else {
                throw APIError.failedRetryLogin()
            }
            return try await api.fetchSurroundViewImagery(
                for: capture,
                vehicle: vehicle,
                authToken: authToken
            )
        }
    }

    /// Whether this account's API exposes surround view. Like
    /// `supportedEVTripTypes`, this delegates to the client so new brand
    /// support lights up without app changes, and reads false until the
    /// client is initialized.
    @MainActor
    var supportsSurroundView: Bool {
        api?.supportsSurroundView() ?? false
    }

    /// Whether this account's API can ask the vehicle for a NEW capture.
    /// Always a subset of `supportsSurroundView` — Kia US can show the
    /// gallery the vehicle has already uploaded but has no known capture
    /// trigger, so the "New Capture" affordance hides itself there.
    @MainActor
    var supportsSurroundViewCapture: Bool {
        api?.supportsSurroundViewCapture() ?? false
    }
}

// MARK: - Static Helper Methods

extension BBAccount {
    /// The China store and device ID are process-wide. Never clear them or log out
    /// the device on behalf of a different row, including an unmigrated Web login.
    @MainActor
    private func isOnlyChinaAccount(in context: ModelContext) -> Bool {
        guard !isDeleted, modelContext === context, canUseChinaServices,
              let accounts = try? context.fetch(FetchDescriptor<BBAccount>()),
              accounts.contains(where: { $0 === self }) else { return false }
        return !accounts.contains {
            $0 !== self && !$0.isDeleted && !$0.isSimulatedAccount && $0.requiresChinaManualRefresh
        }
    }

    @MainActor
    static func removeAccount(_ account: BBAccount, modelContext: ModelContext, authorizationInvalidated: Bool = false) {
        guard !account.isDeleted, account.modelContext === modelContext else { return }
        if account.canUseChinaServices, !authorizationInvalidated {
            KiaChinaAPIClient.invalidateControlToken(accountId: account.id)
        }
        if !Self.offlineReview, !account.isSimulatedAccount {
            KeychainTokenStore.delete(account: account.id.uuidString)
        }
        if account.canUseChinaServices {
            for car in account.safeVehicles where car.isLive && car.account === account && car.accountId == account.id {
                if let receipt = car.offlinePages.load(ReservationNotice.key, as: KiaReservationReceipt.self)?.value {
                    ReservationNotice.remove(receipt)
                }
            }
            KiaPageCache(account: account.id).removeAccount()
            if account.isOnlyChinaAccount(in: modelContext) {
                ChinaCredentialStore.shared.clearAll()
            }
        }
        modelContext.delete(account)

        do {
            try modelContext.save()
            BBLogger.info(.api, "BBAccount: Removed account from SwiftData")
        } catch {
            BBLogger.error(.api, "BBAccount: Failed to remove account from SwiftData: \(error)")
        }
    }

    /// 完整退出登录：1. 尽力调用服务端登出 2. 清理本地凭据与缓存 3. 移除账号与车辆。
    @MainActor
    static func logoutAndRemoveAccount(_ account: BBAccount, modelContext: ModelContext) async {
        guard !account.isDeleted, account.modelContext === modelContext else { return }
        let owner = account.id
        let invalidated = account.canUseChinaServices
        if invalidated { KiaChinaAPIClient.invalidateControlToken(accountId: owner) }
        if account.isOnlyChinaAccount(in: modelContext) {
            let api = account.chinaAPI ?? account.makeChinaClient(modelContext: modelContext)
            if let api, let token = account.authToken {
                try? await api.deviceLogout(authToken: token)
                // A login or account switch during the best-effort logout
                // must not erase the session that replaced this one.
                guard !account.isDeleted, account.modelContext === modelContext,
                      account.id == owner, account.canUseChinaServices,
                      account.authToken?.accessToken == token.accessToken else { return }
            }
        }
        removeAccount(account, modelContext: modelContext, authorizationInvalidated: invalidated)
    }

    /// 中国区用户中心：读取用户资料（`GET /api/v1/user/profile`）。
    @MainActor
    func fetchChinaUserProfile(modelContext: ModelContext) async throws -> KiaUserProfile {
        guard canUseChinaServices,
              let api = chinaAPI ?? makeChinaClient(modelContext: modelContext),
              let token = authToken else {
            throw KiaUserCenterError.authenticationRequired("缺少有效登录会话")
        }
        let result = try await api.fetchUserProfile(authToken: token)
        guard !isDeleted, self.modelContext != nil else { throw CancellationError() }
        // Do not retain the server's avatar URL (it can contain a signed query).
        let local = KiaUserProfile(userId: result.userId, name: result.name, nickName: result.nickName,
                                   phone: result.phone, email: result.email, birthdate: result.birthdate,
                                   country: result.country, language: result.language, signUpDate: result.signUpDate)
        KiaPageCache(account: id).save(local, as: "identity")
        return result
    }

    @MainActor
    func avatarSession(modelContext: ModelContext) async throws -> (KiaChinaAPIClient, String) {
        guard canUseChinaServices,
              let api = chinaAPI ?? makeChinaClient(modelContext: modelContext),
              let token = await currentAccessTokenForWeb(), !token.isEmpty else {
            throw KiaUserCenterError.authenticationRequired("缺少有效登录会话")
        }
        return (api, token)
    }

    /// Only an explicit tap checks the account’s saved PIN.
    @MainActor
    func verifySavedChinaPIN(modelContext: ModelContext) async throws {
        try Task.checkCancellation()
        guard !isDeleted, self.modelContext === modelContext, canUseChinaServices,
              Self.validChinaPIN(pin), let token = authToken, !token.accessToken.isEmpty,
              let api = chinaAPI ?? makeChinaClient(modelContext: modelContext) else {
            throw KiaUserCenterError.authenticationRequired("缺少有效登录会话")
        }
        let owner = id
        let savedPIN = pin
        let proof = try await api.verifyUserPin(pin: savedPIN, authToken: token)
        try Task.checkCancellation()
        guard !isDeleted, self.modelContext === modelContext, canUseChinaServices, id == owner,
              pin == savedPIN, authToken?.accessToken == token.accessToken else { throw CancellationError() }
        guard let proof, !proof.isEmpty else {
            throw KiaUserCenterError.endpointUnavailable("服务端未确认 PIN")
        }
    }

    /// 中国区用户中心：查询微信绑定状态（严格只读，不执行解绑）。
    @MainActor
    func fetchChinaWechatBindStatus(modelContext: ModelContext) async throws -> KiaWechatBindStatus {
        guard canUseChinaServices,
              let api = chinaAPI ?? makeChinaClient(modelContext: modelContext) else {
            throw KiaUserCenterError.endpointUnavailable("仅支持中国区起亚账号")
        }
        return try await api.fetchWechatBindStatus()
    }

    @MainActor
    static func updateAccount(_ account: BBAccount, password: String, pin: String,
                              refreshToken: String, modelContext: ModelContext) {
        account.password = password
        // Login credential updates never overwrite a China remote-control PIN.
        if !account.usesChinaControlPIN { account.pin = pin }
        account.refreshToken = refreshToken

        do {
            try modelContext.save()
            BBLogger.info(.api, "BBAccount: Updated account in SwiftData")
        } catch {
            BBLogger.error(.api, "BBAccount: Failed to update account in SwiftData: \(error)")
        }
    }

    @MainActor
    static func updateVehicleSortOrders(_ vehicles: [BBVehicle], modelContext: ModelContext) {
        for (index, vehicle) in vehicles.enumerated() {
            vehicle.sortOrder = index
        }

        do {
            try modelContext.save()
            BBLogger.info(.api, "BBAccount: Updated vehicle sort orders")
        } catch {
            BBLogger.error(.api, "BBAccount: Failed to update vehicle sort orders: \(error)")
        }
    }
}

// MARK: - Codable Conformance for Export

extension BBAccount: Encodable {
    enum CodingKeys: String, CodingKey {
        case id, username, password, refreshToken, pin, brand, region, dateCreated
        case rememberMeToken, serializedAuthToken, vehicles
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)

        try container.encode(id, forKey: .id)
        try container.encode(username, forKey: .username)
        try container.encode(password, forKey: .password)
        try container.encode(refreshToken, forKey: .refreshToken)
        try container.encode(pin, forKey: .pin)
        try container.encode(brand, forKey: .brand)
        try container.encode(region, forKey: .region)
        try container.encode(dateCreated, forKey: .dateCreated)
        try container.encodeIfPresent(rememberMeToken, forKey: .rememberMeToken)
        try container.encodeIfPresent(serializedAuthToken, forKey: .serializedAuthToken)
        try container.encode(safeVehicles, forKey: .vehicles)
    }
}

// MARK: - Keychain 存储（AuthToken 安全落盘）

enum KeychainTokenStore {
    private static let service = "com.markschmidt.BetterBlue.authToken"

    static func save(_ token: String?, account: String) {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        guard let token, !token.isEmpty else {
            SecItemDelete(base as CFDictionary)
            return
        }
        guard let data = token.data(using: .utf8) else { return }
        let attrs: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        if SecItemUpdate(base as CFDictionary, attrs as CFDictionary) == errSecSuccess { return }
        var add = base
        add.merge(attrs) { _, new in new }
        SecItemAdd(add as CFDictionary, nil)
    }

    @discardableResult
    static func saveVerified(_ token: String?, account: String) -> Bool {
        save(token, account: account)
        guard let token, !token.isEmpty else { return true }
        return load(account: account) == token
    }

    static func load(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let s = String(data: data, encoding: .utf8), !s.isEmpty else { return nil }
        return s
    }

    static func delete(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
}

// MARK: - 通知中心（与调试页共用，按用户操作读取）

extension BBAccount {
    @MainActor
    func diagNoticeList(vin: String) async -> [String: Any] {
        guard let api = chinaAPI, let token = authToken else { return [:] }
        return (try? await api.fetchNoticeList(authToken: token)) ?? [:]
    }

    @MainActor
    func diagUrgentNotice(vin: String) async -> [String: Any] {
        guard let api = chinaAPI, let token = authToken else { return [:] }
        return (try? await api.fetchUrgentNotice(ccs2: false, authToken: token)) ?? [:]
    }
}

// MARK: - 只读诊断（仅 DEBUG）

#if DEBUG
extension BBAccount {
    @MainActor
    private func diagVehicle(_ vin: String) -> Vehicle? {
        guard let bb = safeVehicles.first(where: { $0.vin == vin }) else { return nil }
        return (try? bb.liveVehicle()) ?? Vehicle(
            vin: bb.vin, regId: bb.regId, model: bb.model, accountId: id,
            fuelType: bb.fuelType, generation: bb.generation, odometer: bb.odometer)
    }

    @MainActor
    func diagRawStatus(vin: String) async -> [String: Any] {
        guard let api = chinaAPI, let token = authToken, let v = diagVehicle(vin) else { return [:] }
        return (try? await api.fetchRawVehicleStatus(for: v, authToken: token)) ?? [:]
    }

    @MainActor
    func diagTmuFeature(vin: String) async -> [String: Any] {
        guard let api = chinaAPI, let token = authToken else { return [:] }
        return (try? await api.fetchTmuFeature(authToken: token)) ?? [:]
    }

    @MainActor
    func bindingCheckResult(context: ModelContext) async -> String {
        guard authToken != nil else { return "NO_SESSION" }
        do { try await initialize(modelContext: context) }
        catch { return "SESSION_REFRESH_FAILED" }
        guard let chinaAPI, let authToken else { return "NO_CLIENT" }
        do { return try await chinaAPI.hasBoundCars(authToken: authToken) ? "BOUND" : "EMPTY" }
        catch let error as APIError {
            if error.message.contains("HTTP 400") { return "HTTP_400" }
            if error.message.contains("用户标识") { return "MISSING_UID" }
            return "CARS_FAILED_\(error.errorType)"
        } catch { return "TRANSPORT_FAILED" }
    }

    @MainActor
    func runK5HandoffReads(vin: String, nccwOnly: Bool = false) async -> [[String: Any]] {
        let client = chinaAPI ?? modelContext.flatMap { makeChinaClient(modelContext: $0) }
        let token = authToken
        let vehicle = diagVehicle(vin)
        guard let client, let token, let vehicle else {
            return [["business": "prerequisites", "status": "NOT_RUN",
                     "hasClient": client != nil, "hasUserSession": token != nil,
                     "hasVehicle": vehicle != nil]]
        }
        return await client.runK5HandoffReads(vehicle: vehicle, authToken: token, nccwOnly: nccwOnly)
    }

    @MainActor
    func diagVehicleProfile(vin: String) async -> [String: Any] {
        guard let api = chinaAPI, let token = authToken, let vehicle = diagVehicle(vin) else { return [:] }
        return (try? await api.fetchVehicleProfile(vehicle: vehicle, authToken: token).redactedDictionary()) ?? [:]
    }

    @MainActor
    func diagSvcAuthInfo(vin: String) async -> [String: Any] {
        guard let api = chinaAPI else { return [:] }
        return (try? await api.fetchSvcAuthInfo(vin: vin, ccs2: false)) ?? [:]
    }

    @MainActor
    func diagCPWSetup(vin: String) async -> [String: Any] {
        guard let api = chinaAPI, let token = authToken,
              let bb = safeVehicles.first(where: { $0.vin == vin }) else { return [:] }
        return (await api.fetchCPWSetup(vehicleId: bb.regId, authToken: token)) ?? [:]
    }

    @MainActor
    func diagDriveHistory(vin: String) async -> [String: Any] {
        await fetchChinaDriveHistoryFor(vin: vin, periodTarget: 1)
    }

    @MainActor
    func diagPushSettings(vin: String) async -> [String: Any] {
        (await fetchChinaPushSettings()) ?? [:]
    }

    @MainActor
    func diagSharedMembers(vin: String) async -> [String: Any] {
        guard let api = chinaAPI, let token = authToken,
              let bb = safeVehicles.first(where: { $0.vin == vin }) else { return [:] }
        return (try? await api.fetchSharedMembers(userId: id.uuidString, carId: bb.regId,
                                                  authToken: token)) ?? [:]
    }

    @MainActor
    func diagWeather(vin: String) async -> [String: Any] {
        guard let api = chinaAPI, let token = authToken else { return [:] }
        let vehicleLoc = safeVehicles.first(where: { $0.vin == vin })?.location
        let lat = vehicleLoc?.latitude ?? 39.9042
        let lon = vehicleLoc?.longitude ?? 116.4074
        return (try? await api.fetchWeather(callType: "1", cityId: 2, lat: lat, lon: lon, authToken: token)) ?? [:]
    }
}
#endif

extension BBAccount {
    /// 获取中国区天气（WGS-84 坐标直接可用，无需 BD-09 转换）。
    @MainActor
    func fetchChinaWeather(lat: Double, lon: Double) async -> KiaWeatherSnapshot? {
        guard let api = chinaAPI, let token = authToken else { return nil }
        return try? await api.fetchWeatherSnapshot(lat: lat, lon: lon, authToken: token)
    }
}


// MARK: - 本机预约提醒

@MainActor
enum ReservationNotice {
    static let key = "engine-receipt-v1"
    static func identifiers(_ receipt: KiaReservationReceipt) -> [String] {
        ["before", "due", "result"].map { "reservation-" + receipt.version.uuidString + "-" + $0 }
    }

    static func remove(_ receipt: KiaReservationReceipt) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: identifiers(receipt))
        center.removeDeliveredNotifications(withIdentifiers: identifiers(receipt))
    }

    static func schedule(_ receipt: KiaReservationReceipt, test: Bool = false) async -> String {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard [.authorized, .provisional].contains(settings.authorizationStatus) else {
            return "未开启通知权限，无法安排本机提醒"
        }
        let ids = identifiers(receipt)
        var count = 0
        for (index, fire) in [receipt.scheduled.addingTimeInterval(-300), receipt.scheduled].enumerated() {
            guard fire > Date.now else { continue }
            let content = UNMutableNotificationContent()
            content.title = test ? "预约提醒自检" : (index == 0 ? "距预约启动还有 5 分钟" : "已到预约启动时间")
            content.body = test ? "仅测试本机通知，未设置预约或启动车辆" :
                (index == 0 ? "请确认车辆位于通风安全的环境。" : "已到计划时间。执行结果以车辆回执为准，点此查看。")
            content.sound = .default
            var parts = KiaEngineReservation.calendar.dateComponents([.year,.month,.day,.hour,.minute,.second], from: fire)
            parts.timeZone = KiaEngineReservation.timeZone
            let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
            do {
                try await center.add(UNNotificationRequest(identifier: ids[index], content: content, trigger: trigger))
                count += 1
            } catch {
                remove(receipt)
                return "提醒安排失败，请检查通知设置"
            }
        }
        return count == 2 ? "已安排提前 5 分钟和到点提醒" : count == 1 ? "已安排到点提醒" : "预约时间已过"
    }
}
