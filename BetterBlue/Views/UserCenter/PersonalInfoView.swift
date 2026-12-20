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
        let url = Self.localFileURL(for: accountId)
        guard let image = Self.decode(data) else { throw KiaUserCenterError.invalidImageData }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        localOverrides[accountId] = image
    }

    func clearAll() {
        localOverrides.removeAll()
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

struct PersonalInfoView: View {
    let account: BBAccount
    @Binding var avatar: UIImage?
    @Binding var avatarMessage: String?
    let refreshAvatar: () async -> Void

    @Environment(\.modelContext) private var modelContext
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
            identitySection
            KiaPageReadings(account: account.id, page: .identity)
            accountLinksSection
        }
        .navigationTitle("个人信息")
        .task(id: account.id) {
            let entry = KiaPageCache(account: account.id).load("identity", as: KiaUserProfile.self)
            userProfile = entry?.value
            profileDate = entry?.date
        }
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            if !isUpdatingAvatar { await refreshAvatar() }
            await loadUserProfile()
        }
        .toolbar {
            Button("刷新资料", systemImage: "arrow.clockwise") { Task { await loadUserProfile() } }
                .disabled(isLoadingProfile)
        }
        .onChange(of: selectedPhotoItem) { _, newItem in
            guard let newItem else { return }
            Task { await handlePhotoSelection(newItem) }
        }
    }

    private var avatarSection: some View {
        let title = avatar == nil ? "上传头像" : "更换头像"
        return Section {
            HStack(spacing: 16) {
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

                VStack(alignment: .leading, spacing: 6) {
                    Text(userProfile?.displayName ?? UserCenterIdentity.cachedDisplayName(accountId: account.id) ?? maskedText(account.username))
                        .font(.headline)
                    HStack(spacing: 12) {
                        PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                            Label(title, systemImage: "photo")
                                .font(.subheadline.weight(.medium))
                        }
                        .disabled(isUpdatingAvatar)
                    }
                }

                Spacer()

                if isUpdatingAvatar {
                    ProgressView()
                }
            }
            .padding(.vertical, 6)
        } header: {
            Text("头像")
        } footer: {
            if let avatarMessage {
                Text(avatarMessage)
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
            DSNavigationLink("账号与安全", systemImage: "lock.shield") {
                AccountInfoView(account: account)
            }
            DSNavigationLink("切换或添加账号", systemImage: "person.badge.plus") {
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
        guard account.regionEnum == .china, account.brandEnum == .kia else { return }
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
        guard account.regionEnum == .china, account.brandEnum == .kia else {
            avatarMessage = "已更新本地头像。"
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
