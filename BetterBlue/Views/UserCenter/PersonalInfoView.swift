//
//  PersonalInfoView.swift
//  BetterBlue
//
//  个人信息页（对应官方 MyInfoActivity）：
//  - 账号头像读取和更换（CPW Step4）
//  - 用户名 / 使用者名称 / 手机号（GET /api/v1/user/profile，401 时优雅回退本地账号信息）
//

import BetterBlueKit
import ImageIO
import PhotosUI
import SwiftData
import SwiftUI
import UIKit

@MainActor
final class ProfileAvatarCache {
    static let shared = ProfileAvatarCache()

    private var localOverrides: [UUID: UIImage] = [:]

    func localImage(for accountId: UUID) -> UIImage? {
        if let image = localOverrides[accountId] { return image }
        guard !BetterBlueApp.offlineReview else { return nil }
        let url = Self.localFileURL(for: accountId)
        let legacy = url.deletingPathExtension().appendingPathExtension("jpg")
        guard let data = (try? Data(contentsOf: url)) ?? (try? Data(contentsOf: legacy)),
              let image = Self.decode(data) else {
            return nil
        }
        localOverrides[accountId] = image
        return image
    }

    func saveLocalImage(_ data: Data, for accountId: UUID) throws {
        guard let image = Self.decode(data) else { throw KiaUserCenterError.invalidImageData }
        if BetterBlueApp.offlineReview {
            localOverrides[accountId] = image
            return
        }
        let url = Self.localFileURL(for: accountId)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        localOverrides[accountId] = image
    }

    func clear(for accountId: UUID) {
        localOverrides.removeValue(forKey: accountId)
    }

    static func decode(_ data: Data?) -> UIImage? {
        guard let data,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: 320
              ] as CFDictionary) else { return nil }
        return UIImage(cgImage: thumbnail)
    }

    private static func localFileURL(for accountId: UUID) -> URL {
        URL.documentsDirectory
            .appendingPathComponent("profile-avatars", isDirectory: true)
            .appendingPathComponent("\(accountId.uuidString).png")
    }
}

@MainActor
extension BBAccount {
    var simulationNumber: String { String(id.uuidString.prefix(8)) }

    var removalActionTitle: String { isSimulatedAccount ? "移除模拟账号" : "退出登录" }

    var simulationRemovalMessage: String {
        BBAccount.offlineReview
            ? "仅从本次隔离预览移除模拟账号 \(simulationNumber) 和关联的模拟车辆。"
            : "仅从本地车库移除模拟账号 \(simulationNumber) 和关联的模拟车辆，不影响真实账号或车辆。"
    }

    func clearProfileSession() {
        ProfileAvatarCache.shared.clear(for: id)
        guard !BetterBlueApp.offlineReview, !isSimulatedAccount else { return }
        for car in safeVehicles where car.accountId == id && car.account === self {
            CommandCompletionWatcher.cancel(vehicle: car)
        }
        if canUseChinaServices { UserCenterIdentity.clearCache(accountId: id) }
    }
}

struct AccountRemovalSection: View {
    let account: BBAccount
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var confirmingLogout = false
    @State private var isLoggingOut = false

    var body: some View {
        Section {
            Button(role: .destructive) { confirmingLogout = true } label: {
                HStack {
                    Text(account.removalActionTitle)
                    if isLoggingOut { ProgressView() }
                }
                .frame(maxWidth: .infinity, minHeight: 44)
            }
            .disabled(isLoggingOut)
        }
        .confirmationDialog(account.isSimulatedAccount ? "移除模拟账号？" : "退出当前账号？",
                            isPresented: $confirmingLogout, titleVisibility: .visible) {
            Button(account.removalActionTitle, role: .destructive) {
                Task { await performLogout() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text(account.isSimulatedAccount
                 ? account.simulationRemovalMessage
                 : "将退出当前账号，并清除本机凭据、缓存头像及关联车辆。")
        }
    }

    private func performLogout() async {
        isLoggingOut = true
        account.clearProfileSession()
        await BBAccount.logoutAndRemoveAccount(account, modelContext: modelContext)
        isLoggingOut = false
        dismiss()
    }
}

struct PersonalInfoView: View {
    let account: BBAccount
    @Binding var avatar: UIImage?
    @Binding var avatarMessage: String?
    let refreshAvatar: () async -> Void

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var userProfile: KiaUserProfile?
    @State private var profileDate: Date?
    @State private var isLoadingProfile = false
    @State private var profileNotice: String?

    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var isUpdatingAvatar = false

    private var fallbackPhone: String? {
        let digits = account.username.filter(\.isNumber)
        return digits.count >= 7 && !account.username.contains(where: \.isLetter) ? account.username : nil
    }

    var body: some View {
        DSList {
            avatarSection
            if account.isSimulatedAccount {
                Section("个人资料") {
                    infoRow("模拟账号", value: account.simulationNumber)
                }
            } else {
                identitySection
                if account.canUseChinaServices { KiaPageReadings(account: account.id, page: .identity) }
            }
            accountLinksSection
            AccountRemovalSection(account: account)
                .id(account.id)
        }
        .scrollEdgeEffectHidden(true, for: .bottom)
        .toolbarBackground(.hidden, for: .tabBar)
        .navigationTitle("个人信息")
        .task(id: account.id) {
            userProfile = nil
            profileDate = nil
            guard account.canUseChinaServices else { return }
            let entry = KiaPageCache(account: account.id).load("identity", as: KiaUserProfile.self)
            userProfile = entry?.value
            profileDate = entry?.date
        }
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            guard account.canUseChinaServices else { return }
            if !isUpdatingAvatar { await refreshAvatar() }
            await loadUserProfile()
        }
        .toolbar {
            if account.canUseChinaServices {
                Button("刷新资料", systemImage: "arrow.clockwise") { Task { await loadUserProfile() } }
                    .disabled(isLoadingProfile)
            }
        }
        .onChange(of: avatarMessage) { _, value in
            if let value { AccessibilityNotification.Announcement(value).post() }
        }
        .onChange(of: selectedPhotoItem) { _, newItem in
            guard let newItem else { return }
            Task { await handlePhotoSelection(newItem) }
        }
    }

    private var avatarSection: some View {
        let title = avatar == nil ? (account.isSimulatedAccount ? "选择头像" : "上传头像") : "更换头像"
        return Section {
            let layout = typeSize >= .xxLarge
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: DSSpacing.sm))
                : AnyLayout(HStackLayout(spacing: DSSpacing.md))
            layout {
                Group {
                    if let avatar {
                        Image(uiImage: avatar)
                            .resizable()
                            .scaledToFill()
                    } else {
                        Image(systemName: "person.crop.circle.fill")
                            .font(.system(size: 40))
                            .foregroundStyle(DSColor.accent)
                    }
                }
                .frame(width: 68, height: 68)
                .background(DSColor.accentSoft)
                .clipShape(Circle())
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 6) {
                    Text(account.isSimulatedAccount
                         ? "模拟车主"
                         : (userProfile?.displayName ?? UserCenterIdentity.ownerName(for: account) ?? "车联网账号"))
                        .font(.headline)
                    PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                        Label(title, systemImage: "photo")
                            .font(.subheadline.weight(.medium))
                            .frame(minHeight: 44)
                    }
                    .disabled(isUpdatingAvatar)
                    if isUpdatingAvatar {
                        ProgressView("正在更新头像…")
                            .font(.footnote)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 6)
        } header: {
            Text("头像")
        } footer: {
            if let avatarMessage {
                Text(avatarMessage)
            } else if account.isSimulatedAccount {
                Text(BetterBlueApp.offlineReview ? "头像仅在本次隔离预览中显示。" : "模拟头像仅保存在本机。")
            }
        }
    }

    private var identitySection: some View {
        Section {
            if let login = userProfile?.userId, UUID(uuidString: login) == nil {
                infoRow("用户名", value: maskedText(login))
            } else if !account.username.hasPrefix("china-") {
                infoRow("用户名", value: maskedText(account.username))
            }
            infoRow("使用者名称", value: userProfile?.displayName ?? UserCenterIdentity.cachedDisplayName(accountId: account.id) ?? "暂未同步")
            infoRow("手机号", value: (userProfile?.phone ?? fallbackPhone).map(maskedText) ?? "暂未同步")
            if let email = userProfile?.email, !email.isEmpty {
                infoRow("邮箱", value: maskedText(email))
            }
            if let birthdate = userProfile?.birthdate, !birthdate.isEmpty {
                infoRow("出生日期", value: readableDate(birthdate))
            }
            if let country = userProfile?.country, let region = Locale(identifier: "zh_CN").localizedString(forRegionCode: country.uppercased()) {
                infoRow("国家或地区", value: region)
            }
            if let code = userProfile?.language, let language = Locale(identifier: "zh_CN").localizedString(forLanguageCode: code) {
                infoRow("账号语言", value: language)
            }
            if let date = userProfile?.signUpDate {
                infoRow("注册日期", value: readableDate(date))
            }
            if isLoadingProfile {
                HStack {
                    Text("正在同步云端资料")
                        .foregroundStyle(.secondary)
                    Spacer()
                    ProgressView()
                }
            }
        } header: {
            Text("个人资料")
        } footer: {
            if let profileDate {
                Text("资料更新于\(ChinaDisplayTime.record(profileDate))")
            }
            if let profileNotice {
                Text(profileNotice)
            }
        }
    }

    private var accountLinksSection: some View {
        Section("账号管理") {
            DSNavigationLink("管理或添加账号", systemImage: "person.badge.plus") {
                SettingsView(scope: .accounts)
            }
        }
    }

    private func infoRow(_ title: String, value: String) -> some View {
        DSInfoRow(title, value: value)
    }

    private func readableDate(_ raw: String) -> String {
        KiaPageDetails.date(raw)?.components(separatedBy: " ").first ?? raw
    }

    private func loadUserProfile() async {
        guard account.canUseChinaServices else { return }
        isLoadingProfile = true
        profileNotice = nil
        defer { isLoadingProfile = false }
        do {
            userProfile = try await account.fetchChinaUserProfile(modelContext: modelContext)
            profileDate = .now
            if let userProfile { UserCenterIdentity.cache(userProfile, accountId: account.id) }
        } catch let error as KiaUserCenterError {
            if case .authenticationRequired = error {
                profileNotice = "云端资料授权已失效，先显示本机保存的信息。"
            } else {
                profileNotice = error.localizedDescription
            }
        } catch {
            profileNotice = "未能获取云端资料，当前显示本机账号信息。"
        }
    }

    private func handlePhotoSelection(_ item: PhotosPickerItem) async {
        isUpdatingAvatar = true
        avatarMessage = nil
        defer {
            isUpdatingAvatar = false
            selectedPhotoItem = nil
        }

        guard let rawData = try? await item.loadTransferable(type: Data.self),
              let png = Self.avatarPNG(rawData), let image = ProfileAvatarCache.decode(png) else {
            avatarMessage = "无法读取所选图片。"
            return
        }
        do {
            try ProfileAvatarCache.shared.saveLocalImage(png, for: account.id)
        } catch {
            avatarMessage = "头像未能保存到本机，请重试。"
            return
        }
        avatar = image
        if BetterBlueApp.offlineReview {
            avatarMessage = "头像仅在本次隔离预览中显示。"
            return
        }
        guard account.canUseChinaServices else {
            avatarMessage = account.isSimulatedAccount ? "模拟头像已保存到本机。" : "已更新本地头像。"
            return
        }
        do {
            let (api, token) = try await account.avatarSession(modelContext: modelContext)
            try await api.uploadCPWPicture(imageData: png, accessToken: token)
            let saved = try await api.fetchCPWPicture(vehicleId: nil, accessToken: token)
            avatarMessage = saved == png ? "已同步到账号并回读确认。" : "已保存到本机，云端图片尚未确认。"
        } catch {
            avatarMessage = "已保存到本机，云端同步未确认（\(error.localizedDescription)）。"
        }
    }

    static func avatarPNG(_ data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: 620
              ] as CFDictionary) else { return nil }
        // 620² exceeds the decoded RGBA budget by 400 pixels.
        let limit = image.width * image.height > 384_000 ? 619 : 620
        let size = CGSize(width: min(image.width, limit), height: min(image.height, limit))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        let rect = CGRect(origin: .zero, size: size)
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            UIImage(cgImage: image).draw(in: rect)
        }.pngData()
    }

    private func maskedText(_ raw: String) -> String {
        UserCenterIdentity.maskedUsername(raw)
    }
}
