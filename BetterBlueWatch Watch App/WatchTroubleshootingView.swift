//
//  WatchTroubleshootingView.swift
//  BetterBlueWatch Watch App
//
//  The shared document describes the upstream app. Keep it available
//  separately from the guidance for this China Kia client.
//

import BetterBlueKit
import SwiftUI

struct WatchTroubleshootingView: View {
    /// On the Watch, surface the sync guidance first — it's the most
    /// common reason a user taps Troubleshooting here. Section titles
    /// must match the markdown `## Heading` exactly.
    private static let watchSectionOrder = [
        "Apple Watch Syncing",
        "Resolving Login Issues",
        "Widget Issues",
        "Supported Regions"
    ]

    private var sections: [TroubleshootingDocument.Section] {
        let all = TroubleshootingDocument.sections
        var byTitle = Dictionary(uniqueKeysWithValues: all.map { ($0.title, $0) })
        var ordered: [TroubleshootingDocument.Section] = []
        for title in Self.watchSectionOrder {
            if let section = byTitle.removeValue(forKey: title) {
                ordered.append(section)
            }
        }
        for section in all where byTitle[section.title] != nil {
            ordered.append(section)
        }
        return ordered
    }

    var body: some View {
        List {
            ForEach(Array(sections.enumerated()), id: \.element.id) { index, section in
                WatchTroubleshootingDisclosure(
                    section: section,
                    initiallyExpanded: index == 0
                )
            }
        }
        .navigationTitle("常见问题")
    }
}

/// Watch-sized collapsible section. `DisclosureGroup` isn't available on
/// watchOS, so this is a hand-rolled Button + chevron + conditional body.
/// First section starts expanded.
private struct WatchTroubleshootingDisclosure: View {
    let section: TroubleshootingDocument.Section
    let initiallyExpanded: Bool
    @State private var isExpanded: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var guidance: (title: String, body: String)? {
        switch section.title {
        case "Apple Watch Syncing":
            ("手表没有车辆", "请先在 iPhone 上登录驰弦并添加车辆。确认两台设备使用同一 iCloud 账号。首次同步可能需要几分钟。仍未出现时，请在手表上打开「同步诊断」。")
        case "Resolving Login Issues":
            ("账号与登录", "请在 iPhone 上检查起亚账号和车辆绑定。如果提示需要验证，请先在手机上完成验证。")
        case "Widget Issues":
            ("车况没有更新", "表盘和小组件读取保存的车况。轻点手表车辆页顶部可手动读取车况。上报时间没变，表示还没有新的车辆上报。可在「车辆设置」中选择表盘显示的车辆。")
        case "Supported Regions":
            ("适用车型", "本版面向中国区起亚凯酷燃油版。可用功能取决于车辆配置和已开通的服务。原版地区表不适用于本版。")
        default:
            nil
        }
    }

    init(section: TroubleshootingDocument.Section, initiallyExpanded: Bool) {
        self.section = section
        self.initiallyExpanded = initiallyExpanded
        _isExpanded = State(initialValue: initiallyExpanded)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.85)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack {
                    Text(guidance?.title ?? section.title)
                        .font(.caption)
                        .fontWeight(.semibold)
                        .multilineTextAlignment(.leading)
                    Spacer()
                    Image(systemName: "chevron.down")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 0 : -90))
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(isExpanded ? "已展开" : "已折叠")

            if isExpanded {
                if let guidance {
                    Text(guidance.body)
                        .font(.footnote)
                        .fixedSize(horizontal: false, vertical: true)
                    NavigationLink("查看原版说明（英文）") {
                        ScrollView {
                            WatchTroubleshootingBody(raw: section.body)
                                .font(.footnote)
                        }
                        .navigationTitle("原版说明")
                    }
                    .font(.caption2)
                } else {
                    WatchTroubleshootingBody(raw: section.body).font(.footnote)
                }
            }
        }
    }
}

private struct WatchTroubleshootingBody: View {
    let raw: String

    var body: some View {
        let blocks = raw.components(separatedBy: "\n\n")
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                let trimmed = block.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    if let attributed = try? AttributedString(
                        markdown: trimmed,
                        options: .init(
                            interpretedSyntax: .inlineOnlyPreservingWhitespace
                        )
                    ) {
                        Text(attributed)
                    } else {
                        Text(trimmed)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
