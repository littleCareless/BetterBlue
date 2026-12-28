//
//  WatchErrorSheet.swift
//  BetterBlueWatch Watch App
//
//  Compact error presentation for the Watch. Mirrors the iOS
//  `ErrorDetailsSheet` headline/summary treatment but stays within the
//  small footprint and avoids the iOS-specific debug-export plumbing
//  (HTTP log fetching, ShareLink, etc.) which doesn't translate well
//  to the watch.
//

import BetterBlueKit
import SwiftUI

/// Minimal error context the watch needs to render the sheet. Mirrors
/// the shape of the iOS `ActionError` so call sites read the same.
struct WatchActionError: Equatable, Identifiable {
    let id = UUID()
    let action: String
    /// The raw error caught from the call.
    let error: Error

    var headline: String { "\(action)未完成" }

    var summary: String {
        if let apiError = error as? APIError {
            let category: String? = switch apiError.errorType {
            case .general: nil
            case .invalidVehicleSession: "会话已过期"
            case .invalidCredentials: "登录信息无效"
            case .serverError: "服务异常"
            case .invalidPin: "请检查远程控制 PIN"
            case .concurrentRequest: "已有请求正在处理"
            case .failedRetryLogin: "重新登录失败"
            case .requiresMFA: "需要身份验证"
            case .kiaInvalidRequest: "请求被拒绝"
            case .regionNotSupported: "当前地区不支持"
            case .featureNotSupported: "车辆不支持此功能"
            case .statusVerificationTimeout: "等待车辆确认"
            }
            return [category, apiError.message].compactMap { $0 }.joined(separator: "\n")
        }
        return error.localizedDescription
    }

    static func == (lhs: WatchActionError, rhs: WatchActionError) -> Bool {
        lhs.id == rhs.id
            && lhs.action == rhs.action
            && (lhs.error as NSError) == (rhs.error as NSError)
    }
}

/// Sheet shown after a failed Watch action. Headline (red), one-line
/// summary, and any extra technical detail we have. Single Dismiss
/// button — full HTTP log inspection is left to the iPhone app.
struct WatchErrorSheet: View {
    let error: WatchActionError
    let onDismiss: () -> Void

    private var apiError: APIError? { error.error as? APIError }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Label(error.headline, systemImage: "exclamationmark.circle")
                    .font(.headline)
                    .foregroundStyle(.red)

                Text(error.summary)
                    .font(.footnote)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)

                if let apiError {
                    VStack(alignment: .leading, spacing: 4) {
                        if let code = apiError.code {
                            detailRow("错误码", value: String(code))
                        }
                        if let apiName = apiError.apiName, !apiName.isEmpty {
                            detailRow("接口", value: apiName)
                        }
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.top, 4)
                }

                Button("知道了", action: onDismiss)
                    .buttonStyle(.borderedProminent)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
        }
    }

    @ViewBuilder
    private func detailRow(_ key: String, value: String) -> some View {
        HStack(alignment: .top, spacing: 4) {
            Text(key)
                .fontWeight(.semibold)
            Text(value)
                .lineLimit(3)
            Spacer(minLength: 0)
        }
    }
}
