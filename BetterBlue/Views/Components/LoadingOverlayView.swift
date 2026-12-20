//
//  LoadingOverlayView.swift
//  BetterBlue
//
//  Created by Mark Schmidt on 8/25/25.
//

import SwiftUI

struct LoadingOverlayView: View {
    let brandName: String

    var body: some View {
        ZStack {
            // Semi-transparent background
            Color.black.opacity(0.3)
                .ignoresSafeArea()

            // Loading card
            VStack(spacing: 16) {
                Text("正在添加 \(brandName) 账号…")
                    .font(.headline)
                    .fontWeight(.semibold)
                    .foregroundColor(.primary)

                ProgressView()
                    .tint(DSColor.accent)
                    .scaleEffect(1.2)
            }
            .padding(24)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
            .padding(.horizontal, 40)
        }
    }
}
