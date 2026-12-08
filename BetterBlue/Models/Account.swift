//
//  Account.swift
//  BetterBlue
//
//  Created by Mark Schmidt on 9/6/25.
//

import BetterBlueKit
import Foundation
import SwiftData

@Model
class BBAccount {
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
    private var api: (any APIClientProtocol)?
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

    /// Auth token with automatic persistence. Reads from cache first, then deserializes from storage.
    /// When set, automatically serializes to storage.
    private var authToken: AuthToken? {
        get {
            if let cached = cachedAuthToken {
                return cached
            }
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
        self.authToken = token
        self.refreshToken = token.refreshToken
    }

    /// 供 WebView 登录构造 China client（用完即弃，仅取 URL/换 token）
    /// 注意：不能用 App 层 createAPIClient —— 它返回 CachedAPIClient 包装，
    /// as? KiaChinaAPIClient 会失败；必须直接用 Kit 工厂拿裸 client。
    @MainActor
    func makeChinaClient(modelContext: ModelContext) -> KiaChinaAPIClient? {
        let cfg = APIClientConfiguration(
            region: .china, brand: .kia, username: username, password: password,
            refreshToken: nil, pin: pin, accountId: id,
            logSink: nil, rememberMeToken: nil, redactPII: true,
            deviceId: deviceId, onRememberMeTokenRotated: nil)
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

    /// 中国区：行程汇总
    @MainActor
    func fetchChinaTripsRawFor(vin: String, periodType: Int, month: String, day: String) async -> [String: Any] {
        guard let api = chinaAPI, let token = self.authToken,
              let bb = safeVehicles.first(where: { $0.vin == vin }) else { return [:] }
        let v = (try? bb.liveVehicle()) ?? Vehicle(vin: bb.vin, regId: bb.regId, model: bb.model,
            accountId: id, fuelType: bb.fuelType, generation: bb.generation, odometer: bb.odometer)
        return (try? await api.fetchChinaTripsRaw(for: v, authToken: token,
            periodType: periodType, month: month, day: day)) ?? [:]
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
        guard let api = chinaAPI, let t = authToken else { return (false, "账号未就绪") }
        var token = t
        if !(await api.cpwPreflight(vehicleId: vehicleId, authToken: token)),
           let fresh = try? await api.refresh(authToken: token) {
            self.authToken = fresh
            token = fresh
        }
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

    /// 供内嵌官方 H5 页使用的裸 accessToken（会先确保 token 有效）
    @MainActor
    func currentAccessTokenForWeb() async -> String? {
        if let t = authToken, t.isValid {
            return t.accessToken.replacingOccurrences(of: "Bearer ", with: "")
        }
        // token 过期：先刷新，否则 H5 内嵌的旧 token 会被网关判为 expired
        if let rt = authToken?.refreshToken, !rt.isEmpty,
           let chinaAPI,
           let fresh = try? await chinaAPI.refresh(authToken: AuthToken(
               accessToken: "", refreshToken: rt, expiresAt: .distantPast)) {
            self.authToken = fresh
            self.refreshToken = fresh.refreshToken
            try? await MainActor.run { try self.modelContextForMFA?.save() }
            return fresh.accessToken.replacingOccurrences(of: "Bearer ", with: "")
        }
        return authToken?.accessToken.replacingOccurrences(of: "Bearer ", with: "")
    }

    /// 中国区：读取提醒设置
    @MainActor
    func fetchChinaPushSettings() async -> [String: Any]? {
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
    func registerChinaAPNs(token: String) async {
        guard let api = chinaAPI, let auth = self.authToken else { return }
        do {
            let did = try await api.registerAPNs(apnsToken: token, authToken: auth)
            BBLogger.info(.push, "China APNs registered deviceId=\(did.prefix(8))")
        } catch {
            BBLogger.error(.push, "China APNs register failed: \(error)")
        }
    }

    /// 中国区：读取预约启动
    @MainActor
    func fetchChinaEngineReservation(vin: String) async -> [String: Any]? {
        guard let api = chinaAPI, let token = self.authToken,
              let bb = safeVehicles.first(where: { $0.vin == vin }) else { return nil }
        let v = (try? bb.liveVehicle()) ?? Vehicle(vin: bb.vin, regId: bb.regId, model: bb.model,
            accountId: id, fuelType: bb.fuelType, generation: bb.generation, odometer: bb.odometer)
        return try? await api.fetchEngineReservation(for: v, authToken: token)
    }

    /// 中国区：设置预约启动
    @MainActor
    func setChinaEngineReservation(vin: String, date: Date, temperature: Double,
                                   durationMinutes: Int, defrost: Bool) async throws {
        guard let api = chinaAPI, let token = self.authToken,
              let bb = safeVehicles.first(where: { $0.vin == vin }) else {
            throw APIError(message: "账号未就绪")
        }
        let v = (try? bb.liveVehicle()) ?? Vehicle(vin: bb.vin, regId: bb.regId, model: bb.model,
            accountId: id, fuelType: bb.fuelType, generation: bb.generation, odometer: bb.odometer)
        try await api.setEngineReservation(for: v, authToken: token, date: date,
            temperatureCelsius: temperature, durationMinutes: durationMinutes, defrost: defrost)
    }

    /// 中国区：取消预约启动
    @MainActor
    func cancelChinaEngineReservation(vin: String) async throws {
        guard let api = chinaAPI, let token = self.authToken,
              let bb = safeVehicles.first(where: { $0.vin == vin }) else {
            throw APIError(message: "账号未就绪")
        }
        let v = (try? bb.liveVehicle()) ?? Vehicle(vin: bb.vin, regId: bb.regId, model: bb.model,
            accountId: id, fuelType: bb.fuelType, generation: bb.generation, odometer: bb.odometer)
        try await api.cancelEngineReservation(for: v, authToken: token)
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
        if let c = api as? KiaChinaAPIClient { return c }
        if let cached = api as? CachedAPIClient {
            return cached.underlyingClient as? KiaChinaAPIClient
        }
        return nil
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
        self.modelContextForMFA = modelContext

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
                deviceId: deviceId,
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
            if deviceId == nil {
                deviceId = try await api.registerDevice()
                // Flush immediately rather than waiting on SwiftData's
                // autosave. The device id is what an MFA-gated backend
                // recognizes on the next login; losing it (app killed before
                // an autosave landed) means the next launch looks like a new
                // device and challenges for MFA again (BetterBlue#95).
                try? modelContext.save()
            }

            authToken = try await api.login()

            // persist refresh token in Account (can be used for login when token expired)
            if let token = authToken {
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
        BBLogger.info(.auth, "BBAccount: resetting session for \(username)")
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

    /// Fetches a vehicle's status.
    /// - Parameter cached: pass `false` when the user explicitly asked for
    ///   fresh data (manual sync, post-command verification). Defaults to
    ///   `true` for background/widget reads so we don't repeatedly wake the
    ///   vehicle modem.
    @MainActor
    func fetchVehicleStatus(
        for bbVehicle: BBVehicle,
        modelContext: ModelContext,
        cached: Bool = true
    ) async throws -> VehicleStatus {
        // Callers get here after awaits of their own, and the recursive
        // calls below after `initialize`/`loadVehicles` — either of which
        // can delete this vehicle (see `BBVehicle.isLive`).
        guard bbVehicle.isLive else { throw CancellationError() }
        guard pendingMFAError == nil, let api, let authToken else {
            try await initialize(modelContext: modelContext)
            return try await fetchVehicleStatus(for: bbVehicle, modelContext: modelContext, cached: cached)
        }

        // For Kia vehicles, ensure vehicleKey is populated by refreshing if needed
        if brandEnum == .kia && regionEnum != .europe && bbVehicle.vehicleKey == nil {
            BBLogger.debug(.api, "BBAccount: Kia vehicle missing vehicleKey, fetching fresh data...")
            try await loadVehicles(modelContext: modelContext)
            return try await fetchVehicleStatus(for: bbVehicle, modelContext: modelContext, cached: cached)
        }

        let vehicle = try bbVehicle.liveVehicle()
        let status: VehicleStatus
        do {
            status = try await api.fetchVehicleStatus(for: vehicle, authToken: authToken, cached: cached)
        } catch let error as APIError where shouldReauthenticate(for: error) {
            try await handleAPIError(error, modelContext: modelContext)
            guard let api = self.api, let authToken = self.authToken else {
                throw APIError.failedRetryLogin()
            }

            status = try await api.fetchVehicleStatus(for: vehicle, authToken: authToken, cached: cached)
        }
        guard bbVehicle.isLive else { throw CancellationError() }
        LiveActivityManager.shared.updateActivity(for: bbVehicle, status: status, modelContext: modelContext)
        return status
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

        let status = try await fetchVehicleStatus(for: vehicle, modelContext: modelContext, cached: cached)
        guard vehicle.isLive else { throw CancellationError() }
        vehicle.updateStatus(with: status)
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
                existingBBVehicle.fuelType = vehicle.fuelType
                existingBBVehicle.generation = vehicle.generation
                // Not every region's vehicle list reports an odometer
                // (Hyundai Canada's never does — it comes from the status
                // refresh instead). A zero here means "not reported", so
                // keep the stored reading rather than resetting it.
                if vehicle.odometer.length > 0 {
                    existingBBVehicle.odometer = vehicle.odometer
                }
                existingBBVehicle.modelYear = vehicle.modelYear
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
    func sendCommand(
        for bbVehicle: BBVehicle,
        command: VehicleCommand,
        modelContext: ModelContext,
        climatePresetName: String? = nil,
        climatePresetIcon: String? = nil,
        allowAuthRetry: Bool = true
    ) async throws {
        // Re-entered after `initialize` below, which can delete the vehicle.
        guard bbVehicle.isLive else { throw CancellationError() }
        guard pendingMFAError == nil, let api, let authToken else {
            try await initialize(modelContext: modelContext)
            // Re-entering with a freshly-initialized session: a subsequent auth
            // failure is genuine, so don't let this path stack another retry on
            // top of the one below (a bad session could otherwise turn a single
            // tap into several commands at the car).
            return try await sendCommand(
                for: bbVehicle,
                command: command,
                modelContext: modelContext,
                climatePresetName: climatePresetName,
                climatePresetIcon: climatePresetIcon,
                allowAuthRetry: false
            )
        }

        // For Kia vehicles, ensure vehicleKey is populated by refreshing if needed
        if brandEnum == .kia && regionEnum != .europe && bbVehicle.vehicleKey == nil {
            BBLogger.debug(.api, "BBAccount: Kia vehicle missing vehicleKey, fetching fresh data...")
            let fetchedVehicles = try await api.fetchVehicles(authToken: authToken)

            guard bbVehicle.isLive else { throw CancellationError() }
            guard let matchingVehicle = fetchedVehicles.first(where: { $0.vin == bbVehicle.vin }) else {
                throw APIError.logError("Vehicle not found in fetched data", apiName: "BBAccount")
            }

            bbVehicle.vehicleKey = matchingVehicle.vehicleKey
            BBLogger.debug(.api, "BBAccount: Updated vehicleKey for VIN: \(bbVehicle.vin)")
        }

        // Start Live Activity monitoring for long-running commands
        let activityType: LiveActivityType = switch command {
        case .startClimate: .climate
        case .startCharge: .charging
        default: .none
        }

        if activityType != .none {
            LiveActivityManager.shared.startCommandActivity(
                for: bbVehicle,
                type: activityType,
                modelContext: modelContext,
                climatePresetName: climatePresetName,
                climatePresetIcon: climatePresetIcon
            )
        }

        let vehicle = try bbVehicle.liveVehicle()
        do {
            try await api.sendCommand(for: vehicle, command: command, authToken: authToken)
        } catch let error as APIError where allowAuthRetry && shouldRetryCommand(after: error) {
            BBLogger.info(.api, "BBAccount: command rejected (\(error.errorType)), re-authenticating and retrying once")
            try await handleAPIError(error, modelContext: modelContext)
            guard let api = self.api, let authToken = self.authToken else {
                throw APIError.failedRetryLogin()
            }
            try await api.sendCommand(for: vehicle, command: command, authToken: authToken)
        }
    }

    @MainActor
    func lockVehicle(_ vehicle: BBVehicle, modelContext: ModelContext) async throws {
        try await sendCommand(for: vehicle, command: .lock, modelContext: modelContext)
    }

    @MainActor
    func unlockVehicle(_ vehicle: BBVehicle, modelContext: ModelContext) async throws {
        try await sendCommand(for: vehicle, command: .unlock, modelContext: modelContext)
    }

    @MainActor
    func startClimate(
        _ vehicle: BBVehicle,
        options: ClimateOptions? = nil,
        modelContext: ModelContext,
        presetName: String? = nil,
        presetIcon: String? = nil
    ) async throws {
        var resolvedPresetName = presetName
        var resolvedPresetIcon = presetIcon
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

        try await sendCommand(
            for: vehicle,
            command: .startClimate(climateOptions),
            modelContext: modelContext,
            climatePresetName: resolvedPresetName,
            climatePresetIcon: resolvedPresetIcon
        )
    }

    @MainActor
    func stopClimate(_ vehicle: BBVehicle, modelContext: ModelContext) async throws {
        try await sendCommand(for: vehicle, command: .stopClimate, modelContext: modelContext)
    }

    @MainActor
    func startCharge(_ vehicle: BBVehicle, modelContext: ModelContext) async throws {
        try await sendCommand(for: vehicle, command: .startCharge, modelContext: modelContext)
    }

    @MainActor
    func stopCharge(_ vehicle: BBVehicle, modelContext: ModelContext) async throws {
        try await sendCommand(for: vehicle, command: .stopCharge, modelContext: modelContext)
    }

    @MainActor
    func setTargetSOC(_ vehicle: BBVehicle, acLevel: Int, dcLevel: Int, modelContext: ModelContext) async throws {
        try await sendCommand(
            for: vehicle,
            command: .setTargetSOC(acLevel: acLevel, dcLevel: dcLevel),
            modelContext: modelContext
        )
    }

    /// Sets when the vehicle's off-peak charging starts and stops. The
    /// rest of its schedule stays as the vehicle has it.
    @MainActor
    func setOffPeakHours(
        _ vehicle: BBVehicle,
        window: ChargingSchedule.OffPeakWindow,
        modelContext: ModelContext
    ) async throws {
        try await sendCommand(
            for: vehicle,
            command: .setChargingSchedule(window),
            modelContext: modelContext
        )
    }
}

// MARK: - EV Trip Details

extension BBAccount {
    /// Fetches EV trip summaries for a vehicle. Returns nil if the API doesn't support this feature.
    @MainActor
    func fetchEVTripSummary(for bbVehicle: BBVehicle, modelContext: ModelContext) async throws -> [EVTripSummary]? {
        guard pendingMFAError == nil, let api, let authToken else {
            try await initialize(modelContext: modelContext)
            return try await fetchEVTripSummary(for: bbVehicle, modelContext: modelContext)
        }

        let vehicle = try bbVehicle.liveVehicle()

        do {
            return try await api.fetchEVTripSummary(for: vehicle, authToken: authToken)
        } catch let error as APIError where shouldReauthenticate(for: error) {
            try await handleAPIError(error, modelContext: modelContext)
            guard let api = self.api, let authToken = self.authToken else {
                throw APIError.failedRetryLogin()
            }
            return try await api.fetchEVTripSummary(for: vehicle, authToken: authToken)
        }
    }

    /// Fetches per-trip details for a specific day. Returns nil if the API
    /// doesn't support this feature (only Hyundai Europe today).
    @MainActor
    func fetchEVTripInfo(for bbVehicle: BBVehicle, date: Date, modelContext: ModelContext) async throws -> [EVTripInfo]? {
        guard pendingMFAError == nil, let api, let authToken else {
            try await initialize(modelContext: modelContext)
            return try await fetchEVTripInfo(for: bbVehicle, date: date, modelContext: modelContext)
        }

        let vehicle = try bbVehicle.liveVehicle()

        do {
            return try await api.fetchEVTripInfo(for: vehicle, authToken: authToken, date: date)
        } catch let error as APIError where shouldReauthenticate(for: error) {
            try await handleAPIError(error, modelContext: modelContext)
            guard let api = self.api, let authToken = self.authToken else {
                throw APIError.failedRetryLogin()
            }
            return try await api.fetchEVTripInfo(for: vehicle, authToken: authToken, date: date)
        }
    }

    /// The trip-history capabilities of the account's API. Delegates to the
    /// client (like `supportsMFA`) so new brand support in BetterBlueKit
    /// lights up without app changes. Empty until the client is initialized;
    /// the UI re-evaluates once startup init completes.
    @MainActor
    var supportedEVTripTypes: [EVTripType] {
        api?.supportedEVTripTypes() ?? []
    }
}

// MARK: - Surround View

extension BBAccount {
    /// Asks the vehicle to take a fresh surround-view capture. Returns
    /// once the request is accepted — the vehicle then wakes its
    /// cameras, shoots, and uploads, which takes a few minutes.
    @MainActor
    func requestSurroundViewCapture(for bbVehicle: BBVehicle, modelContext: ModelContext) async throws {
        guard pendingMFAError == nil, let api, let authToken else {
            try await initialize(modelContext: modelContext)
            return try await requestSurroundViewCapture(for: bbVehicle, modelContext: modelContext)
        }

        let vehicle = try bbVehicle.liveVehicle()

        do {
            try await api.requestSurroundViewCapture(for: vehicle, authToken: authToken)
        } catch let error as APIError where shouldReauthenticate(for: error) {
            try await handleAPIError(error, modelContext: modelContext)
            guard let api = self.api, let authToken = self.authToken else {
                throw APIError.failedRetryLogin()
            }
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

    /// Whether this account's client can write charging schedules.
    @MainActor
    var supportsChargingSchedule: Bool {
        api?.supportsChargingSchedule() ?? false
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
    @MainActor
    static func removeAccount(_ account: BBAccount, modelContext: ModelContext) {
        // 退出登录：先清安全存储，避免删除本地账号后 token 仍留在 Keychain
        KeychainTokenStore.delete(account: account.id.uuidString)
        if account.regionEnum == .china {
            ChinaCredentialStore.shared.delete(.uarsToken)
            ChinaCredentialStore.shared.delete(.tokenCode)
        }
        modelContext.delete(account)

        do {
            try modelContext.save()
            BBLogger.info(.api, "BBAccount: Removed account from SwiftData")
        } catch {
            BBLogger.error(.api, "BBAccount: Failed to remove account from SwiftData: \(error)")
        }
    }

    @MainActor
    static func updateAccount(_ account: BBAccount, password: String, pin: String,
                              refreshToken: String, modelContext: ModelContext) {
        account.password = password
        account.pin = pin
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
