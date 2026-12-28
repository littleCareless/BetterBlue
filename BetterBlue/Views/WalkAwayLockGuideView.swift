//
//  WalkAwayLockGuideView.swift
//  BetterBlue
//
//  只展示设置步骤。个人自动化由用户在 iOS「快捷指令」中创建和管理。
//

import SwiftUI

/// 没有可用的 iCloud 分享链接时，只展示手动创建步骤。
private let walkAwayShortcutURL: URL? = nil

struct WalkAwayLockGuideView: View {
    var body: some View {
        DSList {
            introduction

            if let url = walkAwayShortcutURL {
                Section("添加快捷指令") {
                    Link(destination: url) {
                        Label("在「快捷指令」中添加", systemImage: "square.and.arrow.down")
                            .font(.body.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    numberedStep(1, "选择车辆", "点新快捷指令上的「…」，在「刷新车辆状态」中选择你的车。")
                    numberedStep(2, "核对上锁条件", "确保所有操作都指向同一辆车，并在「车门上锁」前保留可取消的确认提醒。")
                }
            } else {
                creationSteps
            }

            Section {
                numberedStep(1, "新建个人自动化", "在「快捷指令」底部打开「自动化」，点右上角的加号。")
                numberedStep(2, "选择 CarPlay", "勾选「断开连接」，选择「立即运行」，然后点「下一步」。")
                numberedStep(3, "关联快捷指令", "选取刚才添加的快捷指令，核对触发条件后保存。")
            } header: {
                Text("设置 CarPlay 自动化")
            } footer: {
                Text("如需停用，在「自动化」中选中这条规则，关闭运行。")
            }

            Section("确认上锁结果") {
                Label("上锁需要本机认证。等待可能被系统中断，收到指令已发送的提示后，仍请确认车门已锁好。", systemImage: "lock.shield")
                    .dsText(.subheadline, color: DSColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, DSSpacing.xxs)
            }
        }
        .navigationTitle("离车自动上锁")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var introduction: some View {
        Section {
            VStack(alignment: .leading, spacing: DSSpacing.xs) {
                Label("CarPlay 断开后检查车锁", systemImage: "car.side")
                    .dsText(DSTypography.headline)
                    .accessibilityAddTraits(.isHeader)
                Text("用 iPhone 的「快捷指令」设置个人自动化，无需定位。此页面只提供说明。")
                    .dsText(.body, color: DSColor.textSecondary)
            }
            .padding(.vertical, DSSpacing.xs)

            Label("临时断开 CarPlay 也会触发自动化。上锁前，请确认车辆已停稳、车内无人，钥匙已随身携带。", systemImage: "exclamationmark.triangle")
                .dsText(.subheadline, color: DSColor.warning)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, DSSpacing.xxs)
        }
    }

    private var creationSteps: some View {
        Section {
            numberedStep(1, "新建快捷指令", "打开「快捷指令」，点加号，将新指令命名为「离车自动上锁」。")
            numberedStep(2, "等待 120 秒", "搜索「等待」并设为 120 秒。你可以按需调整这段时间。")
            numberedStep(3, "刷新车辆状态", "在操作库搜索「驰弦」，添加此操作并指定车辆。运行时会联网查询车况。")
            numberedStep(4, "车门是否已上锁", "从「驰弦」添加此操作。点车辆栏，选取上一步返回的车辆。")
            numberedStep(5, "设置判断和确认", "添加「如果」，条件选上一步的结果为「否」。在这个分支添加「显示提醒」，保留取消按钮。")
            numberedStep(6, "车门上锁", "在提醒后添加「驰弦」的上锁操作，选择第 3 步返回的车辆。「否则」分支留空。")
        } header: {
            Text("创建快捷指令")
        } footer: {
            Text("车锁判断读取已保存的车况，可能有延迟。状态未知时也会返回「否」。无法确认实际车况时，请在提醒中点「取消」。")
        }
    }

    private func numberedStep(_ number: Int, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: DSSpacing.sm) {
            Image(systemName: "\(number).circle.fill")
                .font(.title3)
                .foregroundStyle(DSColor.accent)
                .accessibilityLabel("第 \(number) 步")
            VStack(alignment: .leading, spacing: DSSpacing.xxs) {
                Text(title).dsText(.body.weight(.medium))
                Text(detail).dsText(.subheadline, color: DSColor.textSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, DSSpacing.xs)
        .accessibilityElement(children: .combine)
    }
}

#Preview {
    NavigationStack { WalkAwayLockGuideView() }
}
