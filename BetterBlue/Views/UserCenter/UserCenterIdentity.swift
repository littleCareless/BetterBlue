//
//  UserCenterIdentity.swift
//  BetterBlue
//
//  个人信息页与车辆管理页共用的账号身份数据：
//  使用者名称来自个人信息（云端资料同步成功后缓存到本机），车辆管理里的「车主」默认取它。
//

import BetterBlueKit
import Foundation
import SwiftData

@MainActor
enum UserCenterIdentity {
    private static func displayNameKey(_ accountId: UUID) -> String {
        "bb.userProfile.\(accountId.uuidString).displayName"
    }

    /// 个人信息页展示的「使用者名称」，云端同步成功后缓存。
    static func cachedDisplayName(accountId: UUID) -> String? {
        let value = UserDefaults.standard.string(forKey: displayNameKey(accountId))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return value?.isEmpty == false ? value : nil
    }

    static func cache(_ profile: KiaUserProfile, accountId: UUID) {
        guard let name = profile.displayName else { return }
        UserDefaults.standard.set(name, forKey: displayNameKey(accountId))
    }

    static func clearCache(accountId: UUID) {
        UserDefaults.standard.removeObject(forKey: displayNameKey(accountId))
    }

    /// 与个人信息页「用户名」一致的脱敏显示。
    static func maskedUsername(_ raw: String) -> String {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let at = value.firstIndex(of: "@"), at != value.startIndex {
            return "\(value.prefix(1))•••\(value[at...])"
        }
        let digits = value.filter(\.isNumber)
        if digits.count >= 7, !value.contains(where: \.isLetter) {
            return "\(digits.prefix(3))••••\(digits.suffix(4))"
        }
        return value.isEmpty ? "车联网账号" : value
    }

    /// 车主默认取个人信息里的使用者名称；还没同步过则退回脱敏用户名。
    static func ownerName(for account: BBAccount?) -> String? {
        guard let account else { return nil }
        if let name = cachedDisplayName(accountId: account.id) { return name }
        let masked = maskedUsername(account.username)
        // 本机生成的占位登录名（china-xxxxxxxx）不是人名，不当车主展示。
        return account.username.hasPrefix("china-") ? nil : masked
    }

    /// 缓存里还没有使用者名称时，向云端取一次个人资料并缓存；失败（如 401）则保持静默。
    static func refreshDisplayName(for account: BBAccount, modelContext: ModelContext) async {
        guard account.regionEnum == .china, account.brandEnum == .kia,
              cachedDisplayName(accountId: account.id) == nil,
              let profile = try? await account.fetchChinaUserProfile(modelContext: modelContext) else { return }
        cache(profile, accountId: account.id)
    }
}
