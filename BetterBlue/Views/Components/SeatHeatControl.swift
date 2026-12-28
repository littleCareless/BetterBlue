//
//  SeatHeatControl.swift
//  BetterBlue
//
//  Created by Mark Schmidt on 8/25/25.
//

import SwiftUI

struct SeatHeatControl: View {
    @Binding var level: Int
    @Binding var cooling: Bool
    let position: String

    private var activeColor: Color {
        cooling ? DSColor.accent : DSColor.warning
    }

    private var iconName: String {
        if level > 0 {
            if cooling {
                return "carseat.\(position).fan"
            } else {
                return "carseat.\(position).and.heat.waves"
            }
        }
        return "carseat.\(position)"
    }

    private var side: String { position == "left" ? "左侧" : "右侧" }
    private var setting: String { level == 0 ? "关闭" : "\(cooling ? "通风" : "加热") \(level) 档" }

    var body: some View {
        VStack(spacing: DSSpacing.xs) {
            Button {
                level = (level + 1) % 4
            } label: {
                VStack(spacing: DSSpacing.xxs) {
                    HStack(spacing: DSSpacing.xs) {
                        Image(systemName: iconName)
                            .dsText(.title2, color: level > 0 ? activeColor : DSColor.textSecondary)
                        Text(side)
                            .dsText(.subheadline.weight(.medium))
                    }
                    HStack(spacing: DSSpacing.xxs) {
                        ForEach(0..<3) { index in
                            Capsule()
                                .fill(level > index ? activeColor : DSColor.separator)
                                .frame(width: 5, height: 12)
                        }
                        Text(setting)
                            .dsText(DSTypography.caption, color: DSColor.textSecondary)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 56)
                .contentShape(Rectangle())
            }
            .buttonStyle(DSPressStyle())
            .accessibilityLabel("\(side)座椅")
            .accessibilityValue(setting)
            .accessibilityHint("轻点依次切换一至三档和关闭")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: level = min(3, level + 1)
                case .decrement: level = max(0, level - 1)
                @unknown default: break
                }
            }
            .sensoryFeedback(.selection, trigger: level)

            Picker("\(side)座椅模式", selection: $cooling) {
                Text("加热").tag(false)
                Text("通风").tag(true)
            }
            .pickerStyle(.segmented)
            .tint(activeColor)
        }
        .padding(.horizontal, DSSpacing.sm)
        .padding(.vertical, DSSpacing.sm)
        .background(level > 0 ? activeColor.opacity(0.08) : Color.clear)
    }
}

#Preview("Seat Heat Control Variants", traits: .sizeThatFitsLayout) {
    StatefulPreviewWrapper((leftLevel: 1, leftCool: false, rightLevel: 2, rightCool: true)) { state in
        HStack(spacing: 16) {
            SeatHeatControl(
                level: state.binding(\.leftLevel),
                cooling: state.binding(\.leftCool),
                position: "left"
            )

            SeatHeatControl(
                level: state.binding(\.rightLevel),
                cooling: state.binding(\.rightCool),
                position: "right"
            )
        }
        .padding()
    }
}

private struct StatefulPreviewWrapper<Value, Content: View>: View {
    @State private var value: Value
    private let content: (Binding<Value>) -> Content

    init(_ initialValue: Value, @ViewBuilder content: @escaping (Binding<Value>) -> Content) {
        _value = State(initialValue: initialValue)
        self.content = content
    }

    var body: some View { content($value) }
}

@MainActor
private extension Binding {
    func binding<T>(_ keyPath: WritableKeyPath<Value, T>) -> Binding<T> {
        Binding<T>(
            get: { [self, keyPath] in
                self.wrappedValue[keyPath: keyPath]
            },
            set: { [self, keyPath] newValue in
                self.wrappedValue[keyPath: keyPath] = newValue
            }
        )
    }
}
