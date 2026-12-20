//
//  AddAccountView.swift
//  BetterBlue
//
//  Created by Mark Schmidt on 8/25/25.
//

import BetterBlueKit
import SwiftData
import SwiftUI
import WidgetKit

struct ErrorBox: View {
    let headline: String
    let detail: AttributedString?
    let backgroundColor: Color
    let icon: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundColor(backgroundColor)

            VStack(alignment: .leading, spacing: 6) {
                Text(headline)
                    .font(.caption)
                    .fontWeight(.medium)
                    .foregroundColor(.primary)

                if let detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background {
            RoundedRectangle(cornerRadius: 12)
                .fill(backgroundColor.opacity(0.1))
                .stroke(backgroundColor.opacity(0.3), lineWidth: 1)
        }
        .padding(.top, 8)
    }
}

struct AddAccountView: View {
    private let onLoginComplete: (@MainActor () -> Void)?
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query private var existingAccounts: [BBAccount]
    @State private var username = ""
    @State private var password = ""
    @State private var refreshToken = ""
    @State private var pin = ""
    @State private var selectedBrand: Brand
    @State private var selectedRegion: Region = .china
    @State private var isLoading = false
    /// Hyundai Europe only. When true the user signs in with a
    /// pre-generated refresh token instead of a password.
    @State private var useToken: Bool = false
    /// Drives the "Use Refresh Token" confirmation sheet. We require
    /// an explicit confirm step because switching INTO refresh-token
    /// mode is the rare path — most users don't know what one is and
    /// could tap it accidentally. Switching back to Password mode is
    /// instant (no sheet).
    @State private var showingRefreshTokenInfo: Bool = false
    /// Populated when login or first vehicle-load fails so the form can
    /// render a full `ErrorDetailsView` (headline + summary + technical
    /// details collapsed by default).
    @State private var saveError: ActionError?

    // MFA State
    @State private var mfaState = MFAFlowState()
    @State private var mfaAccount: BBAccount?

    @State private var fakeVehicles: [BBVehicle] = []

    /// Debug-only: force the fake-account creation to fail so the
    /// `ErrorDetailsView` card on this screen can be previewed without
    /// needing a real Hyundai/Kia outage. Shown as a toggle under the
    /// fake-vehicle configuration section when the fake brand is
    /// selected.
    @State private var simulateLoginFailure: Bool = false
    @State private var smsSent = false
    @State private var smsSending = false
    @State private var smsError: String?
    @State private var showChinaWebLogin = false
    @State private var chinaPendingAccount: BBAccount?
    @State private var chinaClient: KiaChinaAPIClient?
    @State private var chinaError: String?

    // Focus states for keyboard navigation
    @FocusState private var focusedField: AddAccountField?

    enum AddAccountField: CaseIterable {
        case username, password, pin, refreshToken
    }

    init(defaultBrand: Brand = .kia, onLoginComplete: (@MainActor () -> Void)? = nil) {
        _selectedBrand = State(initialValue: defaultBrand)
        self.onLoginComplete = onLoginComplete
    }

    private var availableBrands: [Brand] {
        Brand.availableBrands(for: username, password: password)
    }

    private var isTestAccount: Bool {
        BetterBlueKit.isTestAccount(username: username, password: password)
    }

    /// BetterBlueKit has no client for an unsupported brand/region pair,
    /// and the app factory would fall back to an empty fake client, so
    /// "sign-in" would succeed with no vehicles. Don't offer to add one.
    private var isSupportedSelection: Bool {
        selectedBrand == .fake || isTestAccount
            || supportedRegions(for: selectedBrand).contains(selectedRegion)
    }

    /// This login is already an account. A second copy only hurts: it keeps
    /// signing in on its own, and widgets and intents find cars by VIN, so
    /// they can land on whichever copy is broken. Change Password and Reset
    /// Session on the existing account cover every reason to re-add it.
    private var isDuplicate: Bool {
        let key = BBAccount.loginKey(brand: selectedBrand, region: selectedRegion, username: username)
        return existingAccounts.contains { $0.loginKey == key }
    }

    var body: some View {
        DSForm {
            // 中国区主路径：官方 Web 登录
            chinaWebLoginSection

            // 本地调试：选择「模拟（测试）」品牌时可配置假车。
            // ui-2.0 改造时 body 被裁剪成仅中国登录，导致假车入口消失。
            if selectedBrand == .fake {
                serviceConfigurationSection
                fakeVehicleConfigurationSection

                Section {
                    Button {
                        Task { await addFakeAccount() }
                    } label: {
                        HStack {
                            Spacer()
                            Text(isLoading ? "处理中…" : "添加模拟账号")
                                .fontWeight(.semibold)
                            Spacer()
                        }
                    }
                    .disabled(isLoading)
                } footer: {
                    Text("模拟账号仅用于本地调试，不连接任何真实车辆。")
                }
            }

            if let saveError {
                Section {
                    ErrorDetailsView(error: saveError)
                }
            }
        }
        .navigationTitle(selectedBrand == .fake ? "添加模拟账号" : "登录 Kia 中国")
        .onAppear {
            BBLogger.info(.app, "[AddAcctProbe] body onAppear brand=\(selectedBrand.rawValue) region=\(selectedRegion.rawValue) isFake=\(selectedBrand == .fake)")
        }
        .onChange(of: selectedBrand) { _, b in
            BBLogger.info(.app, "[AddAcctProbe] brand changed to \(b.rawValue)")
        }
        .disabled(isLoading)
        .overlay {
            if isLoading {
                LoadingOverlayView(brandName: selectedBrand.displayName)
                    .transition(.asymmetric(
                        insertion: .scale(scale: 0.8).combined(with: .opacity),
                        removal: .scale(scale: 1.1).combined(with: .opacity),
                    ))
                    .animation(.spring(response: 0.4, dampingFraction: 0.8), value: isLoading)
            }
        }
        .mfaFlow(state: mfaState)
        .sheet(isPresented: $showingRefreshTokenInfo) {
            RefreshTokenInfoSheet {
                useToken = true
                // Drop the user straight onto the new field so they
                // can paste in their token immediately. Schedule
                // after the dismiss animation so SwiftUI doesn't
                // race the focus update against the sheet teardown.
                DispatchQueue.main.async {
                    focusedField = .refreshToken
                }
            }
        }
        .onAppear {
            // 调试：仅在显式要求时进入中国登录，且不覆盖已选的模拟品牌
            if ProcessInfo.processInfo.arguments.contains("-AutoOpenChinaLogin") {
                selectedBrand = .kia
                selectedRegion = .china
            }
            if selectedBrand == .fake, username.isEmpty, password.isEmpty {
                username = "fake-\(UUID().uuidString.prefix(8).lowercased())@betterblue.com"
                password = "betterblue"
            }
            focusedField = selectedBrand == .fake ? nil : .username
        }
        .sheet(isPresented: $showChinaWebLogin) {
            if let client = chinaClient, let pending = chinaPendingAccount {
                KiaLoginWebView(
                    method: nil,
                    chinaClient: client,
                    onSuccess: { token in
                        showChinaWebLogin = false
                        // 中国区强制公制（公里/摄氏度），避免沿用美制默认
                        AppSettings.shared.preferredDistanceUnit = .kilometers
                        AppSettings.shared.preferredTemperatureUnit = .celsius
                        Task {
                            pending.injectWebAuthToken(token)
                            try? await pending.initialize(modelContext: modelContext)
                            await saveAndFinish(account: pending)
                        }
                    },
                    onCancel: {
                        showChinaWebLogin = false
                        chinaPendingAccount = nil
                    })
            }
        }
    }


    // MARK: - Extracted View Sections

    @ViewBuilder
    private var serviceConfigurationSection: some View {
        Section {
            Picker("品牌", selection: $selectedBrand) {
                ForEach(availableBrands, id: \.self) { brand in
                    Text(brand.displayName).tag(brand)
                }
            }
            .pickerStyle(MenuPickerStyle())
            .onChange(of: isTestAccount) { _, newValue in
                if newValue, availableBrands.contains(.fake) {
                    selectedBrand = .fake
                } else if !availableBrands.contains(selectedBrand) {
                    selectedBrand = availableBrands.first ?? .hyundai
                }
            }
            .onChange(of: selectedBrand) { _, newValue in
                if newValue == .fake && username.isEmpty && password.isEmpty {
                    username = "fake-\(UUID().uuidString.prefix(8).lowercased())@betterblue.com"
                    password = "betterblue"
                }
            }

            // Only show region picker for non-fake accounts
            if selectedBrand != .fake {
                Picker("地区", selection: $selectedRegion) {
                    ForEach(Region.allCases, id: \.self) { region in
                        Text(region.displayName).tag(region)
                    }
                }
                .pickerStyle(MenuPickerStyle())
            }
        } header: {
            Text("服务配置")
                    } footer: {
                        if betaRegions(for: selectedBrand).contains(selectedRegion) {
                            let regionDetail = try? AttributedString(markdown: "If you experience issues, please report them on the [Github page](https://github.com/schmidtwmark/BetterBlueKit).")
                            ErrorBox(headline: "\(selectedBrand.displayName) \(selectedRegion.displayName) is in BETA", detail: regionDetail, backgroundColor: .blue, icon: "hammer.circle")
                        } else if !supportedRegions(for: selectedBrand).contains(selectedRegion) {
                            let regionDetail = try? AttributedString(
                                markdown: "If you'd like to help bring BetterBlue to your region, " +
                                          "please consider [contributing to the open source project]" +
                                          "(https://github.com/schmidtwmark/BetterBlueKit)."
                            )
                            ErrorBox(headline: "\(selectedBrand.displayName) \(selectedRegion.displayName) is unsupported.", detail: regionDetail, backgroundColor: .orange, icon: "exclamationmark.triangle")
                        }        }
    }

    private var isChinaSMS: Bool {
        selectedBrand == .kia && selectedRegion == .china
    }
    private func sendSMSCode() {
        guard !username.isEmpty else { smsError = "请先输入手机号"; return }
        smsSending = true; smsError = nil
        Task {
            do {
                try await BBAccount.requestSMSCode(brand: selectedBrand, region: selectedRegion,
                                                   phone: username, modelContext: modelContext)
                await MainActor.run { smsSent = true; smsSending = false }
            } catch {
                await MainActor.run { smsError = "\(error)"; smsSending = false }
            }
        }
    }

    /// 中国区：直接用官方 UARS 网页登录（验证码/密码/微信三选一），无需在此填账号密码
    @ViewBuilder
    private var chinaWebLoginSection: some View {
        Section {
            Button {
                Task { await startChinaWebLogin() }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "person.badge.key.fill")
                    VStack(alignment: .leading, spacing: 2) {
                        Text("用 Kia 官方账号登录").foregroundColor(.primary)
                        Text("验证码 / 密码 / 微信").font(.caption).foregroundColor(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").foregroundColor(.secondary)
                }
            }
            .disabled(isLoading)
        } footer: {
            Text("将打开 Kia 官方登录页面，登录由官方完成，本应用不保存你的密码。")
        }
        if let e = chinaError {
            Section {
                Text(e).font(.caption).foregroundColor(.red)
            }
        }
    }

    /// 中国区入口：建临时账号对象 + China client，直接弹 WebView 选登录方式
    @MainActor
    private func startChinaWebLogin() async {
        chinaError = nil
        isLoading = true
        let acct = BBAccount(
            username: "china-" + String(UUID().uuidString.prefix(8)),
            password: "",
            refreshToken: "",
            pin: "",
            brand: .kia,
            region: .china
        )
        guard let client = acct.makeChinaClient(modelContext: modelContext) else {
            chinaError = "无法创建中国区客户端"
            isLoading = false
            return
        }
        self.chinaClient = client
        self.chinaPendingAccount = acct
        self.isLoading = false
        self.showChinaWebLogin = true
    }

    @ViewBuilder
    private var accountInformationSection: some View {
        Section {
            HStack {
                Text("用户名")
                Spacer()
                TextField("", text: $username)
                    .autocapitalization(.none)
                    .disableAutocorrection(true)
                    .multilineTextAlignment(.trailing)
                    .focused($focusedField, equals: .username)
                    .submitLabel(.next)
                    .onSubmit {
                        focusedField = .password
                    }
            }


            if useToken {
                HStack {
                    Text("刷新令牌")
                    Spacer()
                    SecureField("", text: $refreshToken)
                        .multilineTextAlignment(.trailing)
                        .focused($focusedField, equals: .refreshToken)
                        .submitLabel(.done)
                        .onSubmit {
                            if requiresPin(brand: selectedBrand, region: selectedRegion) {
                                focusedField = .pin
                            } else {
                                Task {
                                    await addAccount()
                                }
                            }
                        }
                }
            } else {
                HStack {
                    Text(isChinaSMS ? "验证码/密码" : "Password")
                    Spacer()
                    SecureField("", text: $password)
                        .multilineTextAlignment(.trailing)
                        .focused($focusedField, equals: .password)
                        .submitLabel(requiresPin(brand: selectedBrand, region: selectedRegion) ? .next : .done)
                        .onSubmit {
                            if requiresPin(brand: selectedBrand, region: selectedRegion) {
                                focusedField = .pin
                            } else {
                                Task {
                                    await addAccount()
                                }
                            }
                        }
                }
                if isChinaSMS {
                    HStack {
                        Button(smsSent ? "短信已发送" : (smsSending ? "发送中…" : "发送验证码")) {
                            sendSMSCode()
                        }
                        .disabled(smsSending)
                        Spacer()
                        if let e = smsError { Text(e).font(.caption).foregroundColor(.red) }
                    }
                    Text("中国区：先点发送验证码，收到后把6位验证码填到上面")
                        .font(.caption).foregroundColor(.secondary)
                }
            }

            // Per-(brand, region) gating — BetterBlueKit owns the
            // matrix of which combinations actually require a PIN.
            // Today: Hyundai USA / Canada / EU, Kia EU, and Genesis USA / Canada.
            if requiresPin(brand: selectedBrand, region: selectedRegion) {
                HStack {
                    Text("PIN")
                    Spacer()
                    SecureField("", text: $pin)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .focused($focusedField, equals: .pin)
                        .submitLabel(.done)
                        .onSubmit {
                            Task {
                                await addAccount()
                            }
                        }
                }
            }

        } header: {
            HStack {
                Text("账号信息")
                Spacer()
                // Refresh-token toggle moved to the section header so
                // the field block stays a clean credentials form. Only
                // Hyundai Europe offers refresh-token auth, so hide
                // for everyone else.
                if selectedBrand == .hyundai && selectedRegion == .europe {
                    Button {
                        if useToken {
                            // Switching back to password is the common
                            // case — no confirmation needed.
                            useToken = false
                        } else {
                            // Switching INTO refresh-token mode opens
                            // an explainer sheet first.
                            showingRefreshTokenInfo = true
                        }
                    } label: {
                        Text(useToken ? "Use Password" : "Use Refresh Token")
                            .expandedTapTarget()
                    }
                    .font(.caption)
                    .textCase(nil)
                }
            }
        } footer: {
            if isDuplicate {
                ErrorBox(
                    headline: "This account is already added.",
                    detail: AttributedString(
                        "If it stopped working, open it in Settings and use Change Password or Reset Session."
                    ),
                    backgroundColor: .orange,
                    icon: "person.2"
                )
            } else if selectedBrand == .fake {
                Text("使用测试账号（假数据）")
                    .font(.caption)
                    .foregroundColor(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text("使用驰弦需开通对应品牌的车联网服务。")
                    Text("驰弦会在设备和 iCloud 中安全存储你的凭据。")

                    let link = "[GitHub](https://github.com/schmidtwmark/BetterBlue)"
                    if let openSourceString = try? AttributedString(
                        markdown: "BetterBlue is fully open source. To view the source code, visit \(link).") {
                        Text(openSourceString)
                    }
                }
                .font(.caption)
                .foregroundColor(.secondary)
            }
        }
    }

    @ViewBuilder
    private var fakeVehicleConfigurationSection: some View {
        // Fake Vehicle Configuration Section
        if selectedBrand == .fake {
            FakeVehicleListView(vehicles: $fakeVehicles, accountId: nil)
        }
    }

    /// Shown only for the fake brand (or when the current credentials
    /// pattern-match the test account). Toggle simulates the login
    /// throwing, so the on-screen `ErrorDetailsView` card can be
    /// previewed without needing real API credentials.
    @ViewBuilder
    private var debugFailureSection: some View {
        if selectedBrand == .fake || isTestAccount {
            Section {
                Toggle("账号创建失败", isOn: $simulateLoginFailure)
            } header: {
                Text("调试")
            } footer: {
                Text("When on, tapping Add throws an `invalidCredentials` error before the fake client runs. Use this to preview the error card on this screen.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func addAccount() async {
        // The Return-key paths call this directly, bypassing the
        // disabled Add button.
        guard isSupportedSelection, !isDuplicate else { return }
        isLoading = true
        saveError = nil

        let bbAccount = BBAccount(
            username: username,
            password: password,
            refreshToken: refreshToken,
            pin: pin,
            brand: selectedBrand,
            region: selectedRegion
        )

        // Debug short-circuit: throw before we even hit the fake client so
        // the error-details card on this screen renders against a known
        // error shape. Only available for the fake brand (or test
        // credentials) — no way to reach this for real Hyundai/Kia sign-in.
        if simulateLoginFailure, selectedBrand == .fake || isTestAccount {
            await MainActor.run {
                saveError = ActionError(
                    action: "Sign in to \(selectedBrand.displayName)",
                    error: APIError.invalidCredentials(
                        "Simulated account-creation failure (debug toggle on).",
                        apiName: "FakeAPI"
                    ),
                    accountId: bbAccount.id
                )
                isLoading = false
            }
            return
        }

        // 中国区 Kia：走官方 UARS Web 登录（验证码/密码/微信），不调用 API 登录
        if selectedBrand == .kia && selectedRegion == .china {
            guard let client = bbAccount.makeChinaClient(modelContext: modelContext) else {
                await MainActor.run { saveError = ActionError(action: "Init China client",
                    error: APIError(message: "无法创建中国区客户端"), accountId: bbAccount.id); isLoading = false }
                return
            }
            await MainActor.run {
                self.chinaClient = client
                self.chinaPendingAccount = bbAccount
                self.showChinaWebLogin = true
                self.isLoading = false
            }
            return
        }

        do {
            try await bbAccount.initialize(modelContext: modelContext)
            // If successful immediately:
            await saveAndFinish(account: bbAccount)
        } catch {
            await MainActor.run {
                // MFA is handled out-of-band via the MFA sheet, not as an
                // error — keep that branch separate so we don't render
                // "Sign in failed" while the verification prompt is open.
                if let apiError = error as? APIError, apiError.errorType == .requiresMFA {
                    self.mfaAccount = bbAccount
                    mfaState.start(from: apiError, account: bbAccount) { [self] in
                        await saveAndFinish(account: bbAccount)
                    } onCancel: { [self] in
                        isLoading = false
                        mfaAccount = nil
                    }
                    return
                }

                saveError = ActionError(
                    action: "Sign in to \(selectedBrand.displayName)",
                    error: error,
                    accountId: bbAccount.id
                )
                isLoading = false
            }
        }
    }

    /// 本地调试：直接创建一个模拟账号，附加默认假车（不联网）。
    @MainActor
    private func addFakeAccount() async {
        isLoading = true
        saveError = nil

        if fakeVehicles.isEmpty {
            // 没有手动加车时补一台默认车（当前默认配置为油车）
            addDefaultFakeVehicle()
        }
        guard !fakeVehicles.isEmpty else {
            saveError = ActionError(action: "Add fake account",
                                    error: APIError(message: "未配置任何模拟车辆"),
                                    accountId: UUID())
            isLoading = false
            return
        }

        let acct = BBAccount(
            username: username.isEmpty
                ? "fake-\(UUID().uuidString.prefix(8).lowercased())@betterblue.com"
                : username,
            password: password.isEmpty ? "betterblue" : password,
            refreshToken: "",
            pin: "",
            brand: .fake,
            region: selectedRegion
        )
        await saveAndFinish(account: acct)
    }

    private func addDefaultFakeVehicle() {
        // 走 SwiftData 正常路径构造，避免手改底层编码
        let v = Vehicle(
            vin: "FAKE-Sonata-\(Int.random(in: 1000...9999))",
            regId: "FAKE\(Int.random(in: 100...999))",
            model: "Hyundai Sonata",
            accountId: UUID(),
            fuelType: .gas,
            generation: 2,
            odometer: Distance(length: 21500, units: .miles)
        )
        fakeVehicles.append(BBVehicle(from: v))
    }

    private func saveAndFinish(account: BBAccount) async {
        do {
            modelContext.insert(account)
            try modelContext.save()

            for fakeVehicle in fakeVehicles {
                fakeVehicle.accountId = account.id
                BBLogger.debug(.app, "AddAccountView: Inserting vehicle \(fakeVehicle.vin)")
                modelContext.insert(fakeVehicle)
                account.vehicles?.append(fakeVehicle)
            }
            try modelContext.save()

            // The profile flow hands the saved session to MainView, which owns
            // the binding check and can retry it without creating another account.
            if onLoginComplete == nil || account.regionEnum != .china || account.brandEnum != .kia
                || existingAccounts.contains(where: { $0.id != account.id && !$0.safeVehicles.isEmpty }) {
                try await account.loadVehicles(modelContext: modelContext)
            }

            await MainActor.run {
                isLoading = false
                dismiss()
                onLoginComplete?()
            }
        } catch {
            await MainActor.run {
                saveError = ActionError(
                    action: "Load vehicles",
                    error: error,
                    accountId: account.id
                )
                isLoading = false
            }
        }
    }
}

#Preview("Add Account") {
    NavigationView {
        AddAccountView()
    }
    .modelContainer(for: [BBAccount.self, BBVehicle.self, ClimatePreset.self, BBHTTPLog.self])
}

#Preview("Add Account with Warning") {
    struct PreviewWrapper: View {
        @State private var selectedRegion: Region = .canada
        @State private var selectedBrand: Brand = .kia

        var body: some View {
            NavigationView {
                AddAccountView()
            }
            .onAppear {
                // This would show the warning state in the preview
            }
        }
    }

    return PreviewWrapper()
        .modelContainer(for: [BBAccount.self, BBVehicle.self, ClimatePreset.self, BBHTTPLog.self])
}

#Preview("Add Europe Account") {
    struct PreviewWrapper: View {
        @State private var selectedRegion: Region = .europe
        @State private var selectedBrand: Brand = .kia
        
        var body: some View {
            NavigationView {
                AddAccountView()
            }
            .onAppear {
                
            }
        }
    }
    return PreviewWrapper()
        .modelContainer(for: [BBAccount.self, BBVehicle.self, ClimatePreset.self, BBHTTPLog.self])
}
