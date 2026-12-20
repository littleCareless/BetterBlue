import Foundation
import BetterBlueKit

/// Registration metadata only. A URL cannot authenticate a user or select an account.
enum ChinaBrandProfile: String, CaseIterable {
    case kia, hyundai

    var brand: Brand {
        switch self {
        case .kia: .kia
        case .hyundai: .hyundai
        }
    }

    var displayName: String {
        switch self {
        case .kia: "Kia Connect"
        case .hyundai: "Bluelink"
        }
    }

    var schemes: [String] {
        let types = Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]]
        let name = "com.markschmidt.BetterBlue.cn.\(rawValue)"
        return types?.first { $0["CFBundleURLName"] as? String == name }?["CFBundleURLSchemes"] as? [String] ?? []
    }

    static func matching(_ url: URL) -> Self? {
        guard let scheme = url.scheme?.lowercased() else { return nil }
        return allCases.first { $0.schemes.contains(scheme) }
    }
}
