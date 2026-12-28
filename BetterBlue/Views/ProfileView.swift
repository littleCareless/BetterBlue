import BetterBlueKit
import SwiftUI
import SwiftData
import ImageIO

struct ProfileView: View {
    private enum AccountDestination: Hashable {
        case personalInfo, login
    }

    let accounts: [BBAccount]
    let vehicles: [BBVehicle]
    let currentVehicle: BBVehicle?
    let onLoginComplete: @MainActor () -> Void

    private var currentAccount: BBAccount? {
        if let accountID = currentVehicle?.accountId,
           let account = accounts.first(where: { $0.id == accountID }) {
            return account
        }
        return accounts.min { $0.dateCreated < $1.dateCreated }
    }

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.modelContext) private var modelContext
    @State private var profile: VehicleProfile?
    @State private var ownerName: String?
    @State private var avatar: UIImage?
    @State private var avatarMessage: String?
    @State private var loadedAvatarScope: String?
    @AppStorage(VehicleModelMode.preferenceKey) private var savedMode: VehicleModelMode?
    @AppStorage("profileAppearance") private var appearance = "system"

    private var avatarScope: String {
        "\(currentAccount?.id.uuidString ?? "guest")/\(kiaVehicle?.regId ?? "")"
    }

    private var kiaVehicle: BBVehicle? {
        guard let vehicle = currentVehicle ?? vehicles.first,
              vehicle.accountId == currentAccount?.id, vehicle.isChinaKia else { return nil }
        return vehicle
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: DSSpacing.lg) {
                    accountCard
                    if let vehicle = currentVehicle ?? vehicles.first {
                        garage(vehicle)
                    } else if currentAccount != nil {
                        VehicleMenuGroup {
                            NavigationLink {
                                SettingsView(scope: .vehicles)
                            } label: {
                                VehicleMenuRow("车辆列表", icon: "car.side", detail: "暂无可显示的车辆")
                            }
                        }
                    }
                    appLinks
                    supportLinks
                }
                .frame(maxWidth: 560)
                .padding(.horizontal, DSSpacing.pageMargin)
                .padding(.top, DSSpacing.xs)
                .padding(.bottom, DSSpacing.xl)
                .frame(maxWidth: .infinity)
            }
            .refreshable {
                guard currentAccount?.isSimulatedAccount != true else { return }
                await loadAvatar()
                if let account = currentAccount,
                   let identity = try? await account.fetchChinaUserProfile(modelContext: modelContext),
                   currentAccount?.id == account.id {
                    UserCenterIdentity.cache(identity, accountId: account.id)
                    ownerName = identity.displayName
                }
                guard let vehicle = kiaVehicle, let account = currentAccount else { return }
                await account.refreshBLECapability(vehicle, context: modelContext)
                if let result = try? await account.fetchChinaVehicleProfile(vin: vehicle.vin, modelContext: modelContext, force: true),
                   vehicle.id == kiaVehicle?.id { profile = result }
            }
            // Keep the large title legible without drawing a hard edge behind the floating tab bar.
            .safeAreaPadding(.vertical, DSSpacing.sm)
            .scrollEdgeEffectStyle(.hard, for: .top)
            .scrollEdgeEffectHidden(true, for: .bottom)
            .toolbarBackground(.hidden, for: .tabBar)
            .background(DSPageBackdrop())
            .navigationTitle("我的")
            .navigationBarTitleDisplayMode(.large)
            .navigationDestination(for: AccountDestination.self) { route in
                switch route {
                case .personalInfo:
                    if let account = currentAccount {
                        PersonalInfoView(account: account, avatar: $avatar,
                                         avatarMessage: $avatarMessage, refreshAvatar: loadAvatar)
                    } else {
                        SettingsView(scope: .accounts)
                    }
                case .login:
                    AddAccountView(defaultBrand: .kia, onLoginComplete: onLoginComplete)
                }
            }
        }
        .tint(DSColor.accent)
        .task(id: avatarScope) {
            ownerName = currentAccount.flatMap { UserCenterIdentity.cachedDisplayName(accountId: $0.id) }
            loadedAvatarScope = avatarScope
            avatarMessage = nil
            avatar = currentAccount.flatMap { ProfileAvatarCache.shared.localImage(for: $0.id) }
            profile = kiaVehicle.flatMap { currentAccount?.cachedChinaProfile(for: $0) }
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-AuditPassiveReads") {
                NSLog("[K5Cache] profile %d avatar %d", profile == nil ? 0 : 1, avatar == nil ? 0 : 1)
            }
            #endif
        }
    }

    private var accountCard: some View {
        NavigationLink(value: currentAccount == nil ? AccountDestination.login : .personalInfo) {
            HStack(spacing: DSSpacing.sm) {
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: DSSpacing.sm))
                    : AnyLayout(HStackLayout(spacing: DSSpacing.md))
                layout {
                    Group {
                        if let avatar {
                            Image(uiImage: avatar).resizable().scaledToFill()
                        } else {
                            Image(systemName: "person.fill")
                                .font(.title)
                                .foregroundStyle(DSColor.accent)
                        }
                    }
                    .frame(width: 64, height: 64)
                    .background(DSColor.accentSoft)
                    .clipShape(Circle())
                    .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: DSSpacing.xxs) {
                        Text(accountTitle)
                            .font(.title2.weight(.semibold))
                            .foregroundStyle(DSColor.textPrimary)
                        Text(accountDescription)
                            .font(.subheadline)
                            .foregroundStyle(DSColor.textSecondary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                chevron
            }
            .padding(.horizontal, DSSpacing.xxs)
            .padding(.vertical, DSSpacing.xs)
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
            .accessibilityHint(currentAccount == nil ? "登录 Kia 账号或体验模拟凯酷" : "打开个人信息")
        }
        .buttonStyle(DSPressStyle())
    }

    private var accountTitle: String {
        guard let account = currentAccount else { return "添加账号" }
        if account.isSimulatedAccount { return "模拟车主" }
        return ownerName ?? UserCenterIdentity.ownerName(for: account) ?? "车联网账号"
    }

    private var accountDescription: String {
        guard let account = currentAccount else { return "登录 Kia 账号或体验模拟凯酷" }
        if account.isSimulatedAccount { return "模拟账号 · \(account.simulationNumber)" }
        let region = "\(account.brandEnum.displayName) · \(account.regionEnum.displayName)"
        return accounts.count > 1 ? "\(region) · \(accounts.count) 个账号" : region
    }

    @ViewBuilder
    private func vehicleList(for vehicle: BBVehicle) -> some View {
        let cars = vehicles.filter { $0.accountId == vehicle.accountId }
        if kiaVehicle != nil, cars.count > 1 {
            DSPage {
                ForEach(cars) { car in
                    NavigationLink {
                        VehicleInfoView(bbVehicle: car)
                    } label: {
                        DSCard(padding: 0) {
                            ProfileVehicleLabel(vehicle: car, heading: car.id == vehicle.id ? "当前车辆" : "车辆信息")
                        }
                    }
                    .buttonStyle(DSPressStyle())
                }
            }
            .scrollEdgeEffectHidden(true, for: .bottom)
            .toolbarBackground(.hidden, for: .tabBar)
            .navigationTitle("本账号车辆")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink("管理") { SettingsView(scope: .vehicles) }
                        .accessibilityLabel("管理全部车辆")
                }
            }
        } else {
            SettingsView(scope: .vehicles)
        }
    }

    private func garage(_ vehicle: BBVehicle) -> some View {
        DSCard(padding: 0) {
            VStack(spacing: 0) {
                NavigationLink {
                    VehicleInfoView(bbVehicle: vehicle)
                } label: {
                    ProfileVehicleLabel(vehicle: vehicle, heading: "我的爱车", vehicleCount: vehicles.count)
                        .id(vehicle.id)
                        .accessibilityHint("查看车辆资料和配置")
                }
                Divider().padding(.horizontal, DSSpacing.md)
                VehicleShortcutGrid {
                    NavigationLink {
                        vehicleList(for: vehicle)
                    } label: {
                        VehicleShortcutLabel("车辆列表", icon: "car.2", detail: "管理车辆显示和顺序")
                    }
                    NavigationLink {
                        VehicleStatusDetailView(vehicle: vehicle)
                    } label: {
                        VehicleShortcutLabel("车况", icon: "gauge.with.dots.needle.67percent", detail: "查看车门、胎压和续航")
                    }
                    if kiaVehicle != nil {
                        NavigationLink {
                            NoticeCenterView(vehicle: vehicle)
                        } label: {
                            VehicleShortcutLabel("通知中心", icon: "bell", detail: "查看官方公告和紧急公告")
                        }
                    } else {
                        NavigationLink {
                            ChinaTripView(vehicle: vehicle)
                        } label: {
                            VehicleShortcutLabel("行程油耗", icon: "road.lanes", detail: "查看行程记录和油量")
                        }
                    }
                    NavigationLink {
                        MoreView(vehicle: vehicle)
                    } label: {
                        VehicleShortcutLabel("更多服务", icon: "square.grid.2x2", detail: "打开更多控制和车辆设置")
                    }
                }
                if kiaVehicle != nil, vehicle.bleFunc == "1" {
                    Divider().padding(.horizontal, DSSpacing.md)
                    KiaMiniProgramButton {
                        VehicleMenuRow("蓝牙钥匙管理", icon: "key.fill", detail: "微信小程序", external: true)
                    }
                }
            }
            .buttonStyle(DSPressStyle())
        }
    }

    private var defaultMode: VehicleModelMode {
        (currentVehicle ?? vehicles.first)?.isSimulatedK5 == true ? .image : .scene
    }

    private var appearanceSummary: String {
        let theme = switch appearance {
        case "light": "日间"
        case "dark": "夜间"
        default: "跟随系统"
        }
        return "\((savedMode ?? defaultMode).rawValue) 车模 · \(theme)"
    }

    private var appLinks: some View {
        VehicleMenuGroup(title: "账号与设置") {
            if let account = currentAccount {
                NavigationLink { AccountInfoView(account: account) } label: {
                    VehicleMenuRow(account.isSimulatedAccount ? "模拟账号管理" :
                                   (account.usesChinaControlPIN ? "账号与安全" : "登录凭据与会话"),
                                   icon: account.isSimulatedAccount ? "car.side" : "lock.shield")
                }
            }
            NavigationLink { GeneralSettingsView(defaultMode: defaultMode) } label: {
                VehicleMenuRow("通用设置", icon: "gearshape", detail: appearanceSummary)
            }
            NavigationLink { SettingsView(scope: .preferences) } label: {
                VehicleMenuRow("应用偏好设置", icon: "slider.horizontal.3", detail: "小组件、单位与调试")
            }
        }
    }

    private var supportLinks: some View {
        VehicleMenuGroup {
            NavigationLink {
                DSList {
                    DSNavigationLink("客服中心", systemImage: "headphones") { ProfilePlaceholder(title: "客服中心") }
                    DSNavigationLink("故障排查", systemImage: "questionmark.circle") { TroubleshootingView() }
                    if kiaVehicle != nil, let address = profile?.basic.string("webManualUrl") ?? profile?.device.string("webManualUrl"),
                       let url = URL(string: address), url.scheme == "https", url.host != nil {
                        Link("车辆电子手册", destination: url)
                    } else if kiaVehicle != nil {
                        DSNavigationLink("车辆电子手册", systemImage: "book") {
                            ProfilePlaceholder(title: "车辆电子手册", detail: "当前车辆未提供电子手册链接。")
                        }
                    }
                }
                .scrollEdgeEffectHidden(true, for: .bottom)
                .toolbarBackground(.hidden, for: .tabBar)
                .navigationTitle("帮助与支持")
                .navigationBarTitleDisplayMode(.inline)
            } label: { VehicleMenuRow("帮助与支持", icon: "questionmark.circle") }
            #if DEBUG
            NavigationLink { HTTPLogView() } label: { VehicleMenuRow("日志管理", icon: "doc.text") }
            #endif
        }
    }

    private func loadAvatar() async {
        let scope = avatarScope
        if loadedAvatarScope != scope {
            loadedAvatarScope = scope
            avatarMessage = nil
            avatar = currentAccount.flatMap { ProfileAvatarCache.shared.localImage(for: $0.id) }
        }
        guard let account = currentAccount, account.regionEnum == .china, account.brandEnum == .kia else { return }
        let previous = avatar
        let vehicleID = kiaVehicle?.regId
        var missing = false
        var vehicleUnavailable = false
        var picture: UIImage?
        do {
            let (api, token) = try await account.avatarSession(modelContext: modelContext)
            do {
                let data = try await api.fetchCPWPicture(vehicleId: nil, accessToken: token)
                missing = data == nil
                picture = ProfileAvatarCache.decode(data)
            } catch { try Task.checkCancellation() }
            if picture == nil, let vehicleID, !vehicleID.isEmpty {
                do {
                    let data = try await api.fetchCPWPicture(vehicleId: vehicleID, accessToken: token)
                    picture = ProfileAvatarCache.decode(data)
                } catch { vehicleUnavailable = true }
            }
        } catch {
            guard !Task.isCancelled else { return }
        }
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-AvatarCheck") {
            NSLog("K5Avatar missing=%d vehicleUnavailable=%d decoded=%d", missing ? 1 : 0, vehicleUnavailable ? 1 : 0, picture == nil ? 0 : 1)
        }
        #endif
        guard !Task.isCancelled, scope == avatarScope, avatar === previous else { return }
        if let picture {
            avatar = picture
            if let data = picture.pngData() {
                try? ProfileAvatarCache.shared.saveLocalImage(data, for: account.id)
            }
            avatarMessage = nil
        } else if previous != nil {
            avatarMessage = "当前显示本机保存的头像。"
        } else if missing {
            avatarMessage = vehicleUnavailable ? "账号尚未设置头像，车辆头像服务暂不可用。" : "账号尚未设置头像。"
        } else {
            avatarMessage = "暂时无法获取账号头像，下拉可重试。"
        }
    }

    private var chevron: some View {
        Image(systemName: "chevron.forward")
            .font(.caption.weight(.semibold))
            .foregroundStyle(DSColor.textTertiary)
            .accessibilityHidden(true)
    }
}

struct ProfileVehicleLabel: View {
    let vehicle: BBVehicle
    let heading: String
    let vehicleCount: Int
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage private var plate: String
    @State private var settings = AppSettings.shared

    init(vehicle: BBVehicle, heading: String, vehicleCount: Int = 1) {
        self.vehicle = vehicle
        self.heading = heading
        self.vehicleCount = vehicleCount
        _plate = AppStorage(wrappedValue: "", VehicleProfileStorage.plateKey(vin: vehicle.vin))
    }

    private var mileage: String? {
        let unit: Distance.Units = vehicle.isSimulatedK5 ? .kilometers : settings.preferredDistanceUnit
        let distance = vehicle.odometer.units.convert(vehicle.odometer.length, to: unit)
        guard distance.isFinite, distance > 0 else { return nil }
        return "\(distance.formatted(.number.precision(.fractionLength(0)))) \(unit.abbreviation)"
    }

    private var details: String {
        let model = vehicle.modelName ?? vehicle.model
        let fields = [model == vehicle.displayName ? nil : model, vehicle.modelYear.map { "\($0)款" },
                      plate.isEmpty ? vehicle.automaticPlate : plate]
        return fields.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.sm) {
            HStack(spacing: DSSpacing.xs) {
                let header = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: DSSpacing.xxs))
                    : AnyLayout(HStackLayout(spacing: DSSpacing.xs))
                header {
                    Text(vehicle.isSimulatedK5 ? "模拟车辆" : heading)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(DSColor.accent)
                    if vehicleCount > 1 {
                        Text("共 \(vehicleCount) 辆")
                            .font(.subheadline)
                            .foregroundStyle(DSColor.textSecondary)
                    }
                }
                Spacer(minLength: 0)
                disclosure
            }

            let layout = typeSize >= .xxLarge
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: DSSpacing.xs))
                : AnyLayout(HStackLayout(spacing: DSSpacing.xs))
            layout {
                VStack(alignment: .leading, spacing: DSSpacing.xxs) {
                    Text(vehicle.displayName)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(DSColor.textPrimary)
                    if !details.isEmpty {
                        Text(details)
                            .font(.subheadline)
                            .foregroundStyle(DSColor.textSecondary)
                    }
                    if let mileage {
                        Text("总里程 \(mileage)")
                            .font(.subheadline.weight(.medium).monospacedDigit())
                            .foregroundStyle(DSColor.textPrimary)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)

                if vehicle.isK5 {
                    VehicleHeroArtwork()
                        .frame(width: 120, height: 76)
                } else {
                    VehicleThumbnail(vehicle: vehicle)
                        .frame(width: 60, height: 48)
                }
            }
        }
        .padding(DSSpacing.md)
        .background {
            LinearGradient(colors: [DSColor.accentSoft, .clear], startPoint: .topTrailing, endPoint: .bottomLeading)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var disclosure: some View {
        Image(systemName: "chevron.forward")
            .font(.caption.weight(.semibold))
            .foregroundStyle(DSColor.textTertiary)
            .accessibilityHidden(true)
    }
}

/// Share the same four actions per row in both vehicle entry points.
struct VehicleShortcutGrid<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @ViewBuilder var content: Content

    var body: some View {
        let count = typeSize.isAccessibilitySize ? 1 : (typeSize > .large ? 2 : 4)
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: count), spacing: 0) {
            content
        }
        .padding(DSSpacing.xxs)
    }
}

struct VehicleShortcutLabel: View {
    let title: String
    let icon: String
    let detail: String
    @Environment(\.dynamicTypeSize) private var typeSize

    init(_ title: String, icon: String, detail: String) {
        self.title = title
        self.icon = icon
        self.detail = detail
    }

    var body: some View {
        if typeSize.isAccessibilitySize {
            VehicleMenuRow(title, icon: icon, detail: detail)
        } else {
            VStack(spacing: DSSpacing.xs) {
                Image(systemName: icon)
                    .font(.title2.weight(.medium))
                    .foregroundStyle(DSColor.accent)
                    .frame(minHeight: 28)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(DSColor.textPrimary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, DSSpacing.sm)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
            .accessibilityHint(Text(detail))
        }
    }
}

struct VehicleMenuGroup<Content: View>: View {
    var title: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.sm) {
            if let title {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(DSColor.textPrimary)
                    .padding(.leading, DSSpacing.xxs)
                    .accessibilityAddTraits(.isHeader)
            }
            DSCard(padding: 0) {
                VStack(spacing: 0) {
                    Group(subviews: content) { rows in
                        ForEach(rows) { row in
                            if row.id != rows.first?.id {
                                Divider().padding(.leading, DSSpacing.md + 24 + DSSpacing.sm)
                            }
                            row
                        }
                    }
                }
                .buttonStyle(DSPressStyle())
            }
        }
    }
}

struct VehicleMenuRow: View {
    let title: String
    let icon: String
    let detail: String?
    let external: Bool

    init(_ title: String, icon: String, detail: String? = nil, external: Bool = false) {
        self.title = title
        self.icon = icon
        self.detail = detail
        self.external = external
    }

    var body: some View {
        HStack(spacing: DSSpacing.sm) {
            Image(systemName: icon)
                .font(.body.weight(.medium))
                .foregroundStyle(external ? DSColor.accent : DSColor.textPrimary)
                .frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: DSSpacing.xxs) {
                Text(title)
                    .font(.body)
                    .foregroundStyle(DSColor.textPrimary)
                if let detail {
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(DSColor.textSecondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: external ? "arrow.up.forward.app" : "chevron.forward")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(DSColor.textTertiary)
                .accessibilityHidden(true)
        }
        .padding(.vertical, DSSpacing.sm)
        .padding(.horizontal, DSSpacing.md)
        .frame(minHeight: 56)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

private struct ProfilePlaceholder: View {
    let title: String
    var detail = "此功能暂未开放。"

    var body: some View {
        ContentUnavailableView(title, systemImage: "info.circle", description: Text(detail))
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
    }
}
