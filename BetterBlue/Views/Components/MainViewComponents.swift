//
//  MainViewComponents.swift
//  BetterBlue
//
//  Created by Mark Schmidt on 8/25/25.
//

import BetterBlueKit
import SwiftUI

struct EmptyVehiclesView: View {
    @Binding var isLoading: Bool
    @Binding var lastError: APIError?
    /// Reloads every account's vehicles — what "Try Again" runs.
    /// `MainView` owns the load, which also drives `isLoading` and
    /// `lastError`: both are reset as it starts, so the error and
    /// this button give way to the spinner until it finishes.
    let onRetry: () async -> Void

    var body: some View {
        VStack(spacing: 20) {
            if isLoading {
                ProgressView()
                    .scaleEffect(1.5)
                Text("正在加载车辆…")
                    .foregroundColor(.secondary)
            } else {
                Image(
                    systemName: lastError != nil ?
                        "exclamationmark.triangle" : "car.fill",
                )
                .font(.system(size: 60))
                .foregroundColor(
                    lastError != nil ? .red : .secondary,
                )

                Text(
                    lastError != nil ? "连接错误" : "本机暂无车辆资料",
                )
                .font(.title)
                .fontWeight(.bold)
            }

            if let error = lastError {
                ErrorDetailsView(
                    error: ActionError(action: "Load vehicles", error: error)
                )
                .padding(.horizontal)
            }
            if !isLoading {
                Button(lastError == nil ? "刷新车辆列表" : "重试") {
                    Task { await onRetry() }
                }
                .buttonStyle(.glassProminent)
            }
        }
        .padding()
    }
}
