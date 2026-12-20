import BetterBlueKit
import SwiftUI
import SwiftData
import ImageIO

struct ProfileView: View {
    private enum AccountDestination: Hashable {
        case personalInfo, manage, login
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

    @Environment(\.modelContext) private var modelContext
    @State private var profile: VehicleProfile?
    @State private var ownerName: String?
    @State private var avatar: UIImage?
    @State private var avatarMessage: String?
    @State private var loadedAvatarScope: String?

    private var avatarScope: String {
        "\(currentAccount?.id.uuidString ?? "guest")/\(kiaVehicle?.regId ?? "")"
    }
    @State private var managingVehicles = false
    @State private var settingsPresented = false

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
                    if let vehicle = kiaVehicle {
                        kiaMenu(vehicle)
                    } else {
                        garage
                        appLinks
                    }
                }
                .frame(maxWidth: 560)
                .padding(.horizontal, DSSpacing.pageMargin)
                .padding(.top, 16)
                .padding(.bottom, 28)
                .frame(maxWidth: .infinity)
            }
            .refreshable {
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
                case .manage:
                    SettingsView(scope: .accounts)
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
        .sheet(isPresented: $managingVehicles) {
            NavigationStack {
                SettingsView(scope: .vehicles)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("关闭") { managingVehicles = false }
                        }
                    }
            }
        }
        .sheet(isPresented: $settingsPresented) {
            if let account = currentAccount {
                GeneralSettingsView(account: account)
            }
        }
    }

    private var accountCard: some View {
        NavigationLink(value: currentAccount == nil ? AccountDestination.login : .personalInfo) {
            HStack(spacing: 14) {
                Group {
                    if let avatar {
                        Image(uiImage: avatar).resizable().scaledToFill()
                    } else {
                        Image(systemName: "person.crop.circle.fill")
                            .font(.system(size: 32))
                            .foregroundStyle(DSColor.accent)
                    }
                }
                .frame(width: 54, height: 54)
                .background(DSColor.accentSoft)
                .clipShape(Circle())
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 5) {
                    Text(ownerName ?? currentAccount.map { maskedUsername($0.username) } ?? "添加账号")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(DSColor.textPrimary)
                    Text(currentAccount.map { "\($0.brandEnum.displayName) · \($0.regionEnum.displayName)" }
                         ?? "登录车联网账号")
                        .font(.subheadline)
                        .foregroundStyle(DSColor.textSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if accounts.count > 1 {
                    Text("\(accounts.count) 个账号")
                        .font(.caption)
                        .foregroundStyle(DSColor.textSecondary)
                }
                chevron
            }
            .padding(16)
            .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 22))
            .accessibilityElement(children: .combine)
            .accessibilityHint(currentAccount == nil ? "打开登录" : "打开账号管理")
        }
        .buttonStyle(.plain)
    }

    private func kiaMenu(_ vehicle: BBVehicle) -> some View {
        VStack(spacing: 0) {
            NavigationLink {
                ScrollView {
                    VStack(spacing: 14) {
                        ForEach(vehicles.filter { $0.accountId == vehicle.accountId }) { car in
                            ProfileVehicleCard(vehicle: car, isCurrent: car.id == vehicle.id, vehicleCount: 1)
                        }
                    }.padding(DSSpacing.pageMargin)
                }
                .dsSafeScrollEdges()
                .background(DSPageBackdrop())
                .navigationTitle("我的爱车")
                .toolbar { Button("管理") { managingVehicles = true } }
            } label: { row("我的爱车", icon: "car.side") }

            if vehicle.bleFunc == "1" {
                separator
                KiaMiniProgramButton { row("蓝牙钥匙管理", icon: "key") }
            }
            separator
            Button { settingsPresented = true } label: { row("通用设置", icon: "gearshape") }
            separator
            NavigationLink {
                DSList {
                    DSNavigationLink("客服中心", systemImage: "headphones") { ProfilePlaceholder(title: "客服中心") }
                    DSNavigationLink("帮助", systemImage: "questionmark.circle") { TroubleshootingView() }
                    if let address = profile?.basic.string("webManualUrl") ?? profile?.device.string("webManualUrl"),
                       let url = URL(string: address), url.scheme == "https", url.host != nil {
                        Link("车辆电子手册", destination: url)
                    } else {
                        DSNavigationLink("车辆电子手册", systemImage: "book") {
                            ProfilePlaceholder(title: "车辆电子手册", detail: "当前车辆未提供电子手册链接。")
                        }
                    }
                }
                .navigationTitle("帮助")
            } label: { row("帮助", icon: "questionmark.circle") }
            #if DEBUG
            separator
            NavigationLink { HTTPLogView() } label: { row("日志管理", icon: "doc.text") }
            #endif
        }
        .buttonStyle(.plain)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
    }

    private var separator: some View { Divider().padding(.leading, DSSpacing.md + 28 + DSSpacing.sm) }

    @ViewBuilder
    private func pendingRow(_ title: String, icon: String) -> some View {
        separator
        NavigationLink { ProfilePlaceholder(title: title) } label: { row(title, icon: icon) }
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

    private var garage: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                sectionTitle("我的车辆")
                Spacer()
                Button("管理") { managingVehicles = true }
                .font(.subheadline.weight(.medium))
                .accessibilityLabel("管理车辆")
            }

            if let vehicle = currentVehicle ?? vehicles.first {
                ProfileVehicleCard(vehicle: vehicle, isCurrent: vehicle.id == currentVehicle?.id,
                                   vehicleCount: vehicles.count)
                    .id(vehicle.vin)
            } else {
                row("暂无车辆", icon: "car.side", showsChevron: false)
                    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
            }
        }
    }

    private var appLinks: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("应用")
            VStack(spacing: 0) {
                NavigationLink {
                    SettingsView(scope: .preferences)
                } label: {
                    row("应用设置", icon: "gearshape")
                }
                Divider().padding(.leading, DSSpacing.md + 28 + DSSpacing.sm)
                NavigationLink {
                    TroubleshootingView()
                } label: {
                    row("帮助与排查", icon: "questionmark.circle")
                }
            }
            .buttonStyle(.plain)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
        }
    }

    private func maskedUsername(_ username: String) -> String {
        let value = username.trimmingCharacters(in: .whitespacesAndNewlines)
        if let at = value.firstIndex(of: "@"), at != value.startIndex {
            return "\(value.prefix(1))•••\(value[at...])"
        }
        let digits = value.filter(\.isNumber)
        if digits.count >= 7, !value.contains(where: \.isLetter) {
            return "\(digits.prefix(3))••••\(digits.suffix(4))"
        }
        return value.isEmpty ? "车联网账号" : value
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.headline)
            .foregroundStyle(DSColor.textPrimary)
            .accessibilityAddTraits(.isHeader)
    }

    private func row(_ title: String, icon: String, showsChevron: Bool = true) -> some View {
        DSInfoRow(title, isLink: showsChevron, value: "", symbol: icon)
            .padding(.horizontal, 16)
    }

    private var chevron: some View {
        Image(systemName: "chevron.forward")
            .font(.caption.weight(.semibold))
            .foregroundStyle(DSColor.textTertiary)
            .accessibilityHidden(true)
    }
}

private struct ProfileVehicleCard: View {
    let vehicle: BBVehicle
    let isCurrent: Bool
    let vehicleCount: Int
    @AppStorage private var plate: String
    @State private var settings = AppSettings.shared

    init(vehicle: BBVehicle, isCurrent: Bool, vehicleCount: Int) {
        self.vehicle = vehicle
        self.isCurrent = isCurrent
        self.vehicleCount = vehicleCount
        _plate = AppStorage(wrappedValue: "", VehicleProfileStorage.plateKey(vin: vehicle.vin))
    }

    private var mileage: String? {
        let unit = settings.preferredDistanceUnit
        let distance = vehicle.odometer.units.convert(vehicle.odometer.length, to: unit)
        guard distance.isFinite, distance > 0 else { return nil }
        return "\(distance.formatted(.number.precision(.fractionLength(0)))) \(unit.abbreviation)"
    }

    var body: some View {
        NavigationLink {
            VehicleInfoView(bbVehicle: vehicle)
        } label: {
            VStack(alignment: .leading, spacing: 11) {
                HStack(alignment: .firstTextBaseline) {
                    if isCurrent {
                        Label("当前控车", systemImage: "circle.fill")
                            .foregroundStyle(DSColor.accent)
                    }
                    Spacer()
                    if vehicleCount > 1 {
                        Text("共 \(vehicleCount) 辆")
                            .foregroundStyle(DSColor.textSecondary)
                    }
                }
                .font(.caption.weight(.medium))

                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(vehicle.displayName)
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(DSColor.textPrimary)
                        let model = vehicle.modelName ?? vehicle.model
                        let details = [model == vehicle.displayName ? nil : model, vehicle.modelYear.map { "\($0)款" },
                                       plate.isEmpty ? vehicle.automaticPlate : plate, mileage].compactMap { $0 }.filter { !$0.isEmpty }
                        if !details.isEmpty {
                            Text(details.joined(separator: " · "))
                                .font(.subheadline)
                                .foregroundStyle(DSColor.textSecondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    VehicleThumbnail(vehicle: vehicle)
                        .frame(width: vehicle.isChinaKia ? 112 : 48, height: 48)
                    Image(systemName: "chevron.forward")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(DSColor.textTertiary)
                        .accessibilityHidden(true)
                }
            }
            .padding(16)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
            .accessibilityElement(children: .combine)
            .accessibilityHint("打开车辆资料")
        }
        .buttonStyle(.plain)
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
