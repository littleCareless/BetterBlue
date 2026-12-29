//
//  DSCard.swift
//  BetterBlue
//
import SwiftUI
import Charts

struct DSComparisonChart: View {
    struct Sample: Identifiable {
        let id: Int
        let label: String
        let value: Double
    }

    let samples: [Sample]
    let unit: String
    @State private var selection: String?

    var body: some View {
        let valid = samples.filter { $0.value.isFinite && $0.value >= 0 }
        if valid.count > 1, let peak = valid.max(by: { $0.value < $1.value }), peak.value > 0 {
            let focus = valid.first { String($0.id) == selection } ?? peak
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text(focus.label).font(.subheadline)
                    if focus.id == peak.id {
                        Text("最高").font(.caption).foregroundStyle(DSColor.accent)
                    }
                    Spacer()
                    Text("\(focus.value.formatted(.number.precision(.fractionLength(0...2)))) \(unit)")
                        .font(.headline.monospacedDigit())
                }
                Chart(valid) { sample in
                    BarMark(x: .value("序号", String(sample.id)), y: .value(unit, sample.value), width: .ratio(0.62))
                        .cornerRadius(5)
                        .foregroundStyle(DSColor.accent.opacity(sample.id == focus.id ? 1 : 0.36).gradient)
                        .accessibilityLabel(Text(sample.label))
                        .accessibilityValue(Text("\(sample.value.formatted()) \(unit)"))
                }
                .chartXAxis(.hidden)
                .chartXSelection(value: $selection)
                .sensoryFeedback(.selection, trigger: selection) { _, next in next != nil }
                .frame(height: 132)
                HStack {
                    Text(valid[0].label)
                    Spacer()
                    Text("轻点柱形查看").foregroundStyle(.secondary)
                    Spacer()
                    Text(valid[valid.count - 1].label)
                }.font(.caption)
            }
            .padding(.vertical, 10)
        } else if samples.count < 2 || valid.count < 2 {
            Text("有效数据不足两条，暂无法对比")
                .font(.caption).foregroundStyle(.secondary).padding(.vertical, 8)
        } else {
            Text("各项均为 0 \(unit)")
                .font(.caption).foregroundStyle(.secondary).padding(.vertical, 8)
        }
    }
}

/// A content card. Use this for everything that groups content on a
/// page: metric tiles, status bars, list groups, empty states.
struct DSCard<Content: View>: View {
    enum Variant {
        /// The standard card on the page.
        case standard
        /// A card nested inside another card (a tile, a row group).
        case inset
        /// A raised, tappable element — a quick action or banner.
        case floating
    }

    var variant: Variant = .standard
    var padding: CGFloat?
    /// A coloured hairline around the card. Pass `.danger` to mark an
    /// abnormal state (an open door, a failed action).
    var outline: Color?
    @ViewBuilder var content: Content

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    private var defaultStroke: Color {
        switch variant {
        case .standard: contrast == .increased ? DSColor.border : .clear
        case .inset: contrast == .increased ? DSColor.glassHighContrastStroke : DSColor.glassHairline
        case .floating: .clear // DSGlassSurface supplies the accessibility outline.
        }
    }

    private var resolvedPadding: CGFloat {
        if let padding { return padding }
        switch variant {
        case .standard: return DSSpacing.lg
        case .inset: return DSSpacing.md
        case .floating: return DSSpacing.md
        }
    }

    private var radius: CGFloat {
        switch variant {
        case .standard: return DSRadius.card
        case .inset: return DSRadius.inset
        case .floating: return DSRadius.card
        }
    }

    var body: some View {
        let shape = DSRadius.rounded(radius)
        content
            .padding(resolvedPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .clipShape(shape)
            .background {
                switch variant {
                case .standard: shape.fill(DSColor.surface)
                case .inset:
                    shape.fill(reduceTransparency ? DSColor.glassInsetCardReducedTransparency : DSColor.glassInsetCard)
                case .floating:
                    DSGlassSurface(shape: .rounded(radius))
                }
            }
            .overlay {
                shape.strokeBorder(outline ?? defaultStroke, lineWidth: outline == nil ? 0.5 : 1.5)
                    .allowsHitTesting(false)
            }
    }
}

// MARK: - Card sections

/// A titled group of rows inside a card. Rows are separated by hairlines
/// that start where their content starts, not at the card's edge.
struct DSCardSection<Content: View>: View {
    var title: String?
    @ViewBuilder var content: Content

    var body: some View {
        DSCard {
            VStack(alignment: .leading, spacing: 0) {
                if let title {
                    Text(title)
                        .dsText(DSTypography.headline, color: DSColor.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                        .padding(.bottom, DSSpacing.sm)
                }
                VStack(spacing: 0) {
                    content
                }
            }
        }
    }
}

/// Native list rows keep swipe actions, navigation and selection feedback.
private struct DSListRows<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        Group { content }
            .font(.body)
            .listRowSeparatorTint(DSColor.separator)
            .listRowBackground(DSColor.surface)
    }
}

struct DSList<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        List { DSListRows { content } }
            .dsGroupedPage()
    }
}

struct DSForm<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        Form { DSListRows { content } }
            .dsGroupedPage()
    }
}

struct DSNavigationLink<Destination: View>: View {
    let title: String
    let icon: String
    let destination: () -> Destination

    init(_ title: String, systemImage: String, @ViewBuilder destination: @escaping () -> Destination) {
        self.title = title
        self.icon = systemImage
        self.destination = destination
    }

    var body: some View {
        NavigationLink(destination: destination) {
            DSInfoRow(title, value: "", symbol: icon)
        }
    }
}

/// Shared by account, vehicle, weather and service detail pages.
struct DSInfoRow: View {
    let title: String
    let value: String
    let symbol: String
    let isLink: Bool
    let tint: Color?

    init(_ title: String, isLink: Bool = false, value: String, symbol: String? = nil,
         warning: Bool = false, active: Bool = false, tint: Color? = nil) {
        self.title = title
        self.value = value
        self.symbol = symbol ?? Self.icon(for: title)
        self.isLink = isLink
        self.tint = tint ?? (warning ? DSColor.warning : active ? DSColor.accent : nil)
    }

    static func icon(for title: String) -> String {
        symbols.first { rule in rule.0.contains { title.contains($0) } }?.1 ?? "info.circle"
    }

    private static let symbols: [([String], String)] = [
        (["手机号", "电话"], "phone"), (["邮箱", "邮件"], "envelope"),
        (["用户名", "使用者", "昵称", "姓名", "账号"], "person"),
        (["国家", "地区", "语言"], "globe"), (["密码", "PIN", "验证"], "lock.shield"),
        (["金额", "单价", "费用"], "creditcard"), (["加油", "加满", "补满", "油耗"], "fuelpump"),
        (["行驶距离", "动力"], "car.side"), (["急刹车", "急转弯", "急加速", "危险驾驶"], "exclamationmark.triangle"),
        (["百分位", "统计", "评分"], "chart.bar"), (["分享", "请求"], "person.2"),
        (["版本", "同步"], "arrow.triangle.2.circlepath"), (["天气", "气温", "湿度"], "cloud.sun"),
        (["钥匙"], "key"), (["车锁", "解锁", "锁车", "上锁"], "lock"),
        (["门", "备箱"], "car.side"), (["车牌", "车架号", "编号", "代号"], "number"),
        (["座椅", "主驾", "副驾"], "carseat.left"), (["方向盘"], "steeringwheel"),
        (["窗", "除霜", "除冰"], "windshield.front.and.wiper"),
        (["空调", "通风", "空气"], "fan"), (["温度", "加热"], "thermometer.medium"),
        (["机油", "制动油"], "drop"), (["油量", "燃油"], "fuelpump"),
        (["续航", "里程"], "speedometer"), (["发动机", "引擎"], "engine.combustion"),
        (["电池", "电量"], "battery.100"), (["胎压"], "exclamationmark.tirepressure"),
        (["坐标", "位置", "导航"], "location"), (["时间", "上报", "获取", "记录于"], "clock"),
        (["日期", "到期", "有效期", "开通"], "calendar"), (["灯"], "lightbulb"),
        (["联网", "通信", "网络"], "antenna.radiowaves.left.and.right"),
        (["终端", "设备"], "cpu"), (["提醒", "通知", "报警"], "bell"),
        (["安全", "防盗"], "shield"), (["车身", "车型", "车辆", "型号"], "car.side"),
        (["服务", "协议"], "doc.text"), (["设置", "配置", "功能"], "slider.horizontal.3")
    ]

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(tint ?? DSColor.textSecondary)
                .frame(width: 22)
                .accessibilityHidden(true)
            if value.isEmpty {
                field.frame(maxWidth: .infinity, alignment: .leading)
            } else {
                valueLayout
            }
            if isLink {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .font(.subheadline)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var valueLayout: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                field.fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 0)
                detail.fixedSize(horizontal: true, vertical: false)
            }
            VStack(alignment: .leading, spacing: 4) {
                field
                detail
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var field: some View { Text(title).foregroundStyle(DSColor.textPrimary) }
    private var detail: some View { Text(value).foregroundStyle(tint ?? DSColor.textSecondary) }
}

/// One surface per group, including the dynamic equipment rows.
struct DSInfoGroup<Content: View>: View {
    let title: String?
    let content: Content

    init(_ title: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        DSCardSection(title: title) {
            Group(subviews: content) { rows in
                ForEach(rows) { row in
                    if row.id != rows.first?.id { Divider() }
                    row
                }
            }
        }
        .buttonStyle(DSPressStyle())
    }
}

/// A row inside a card: leading glyph, a title over an optional
/// subtitle, and caller-provided trailing content. Tappable when the
/// whole row is wrapped in a `Button` by the caller.
struct DSRow<Trailing: View>: View {
    @Environment(\.displayScale) private var displayScale
    var icon: String?
    var iconTint: Color = DSColor.textSecondary
    let title: String
    var subtitle: String?
    /// Draw a hairline under the row (the caller draws it only for all
    /// but the last row of a group).
    var showsSeparator = true
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Group {
                    Image(systemName: icon ?? DSInfoRow.icon(for: title))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(iconTint)
                        .frame(width: 22)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline)
                    if let subtitle {
                        Text(subtitle)
                            .dsText(DSTypography.caption, color: DSColor.textSecondary)
                    }
                }
                Spacer(minLength: DSSpacing.sm)
                trailing()
            }
            .padding(.vertical, DSSpacing.xs)
            .frame(minHeight: 44)
            if showsSeparator {
                Rectangle()
                    .fill(DSColor.separator)
                    .frame(height: 1 / displayScale)
                    .padding(.leading, 32)
            }
        }
        .contentShape(Rectangle())
    }
}

extension DSRow where Trailing == EmptyView {
    init(
        icon: String? = nil,
        iconTint: Color = DSColor.textSecondary,
        title: String,
        subtitle: String? = nil,
        showsSeparator: Bool = true
    ) {
        self.init(
            icon: icon,
            iconTint: iconTint,
            title: title,
            subtitle: subtitle,
            showsSeparator: showsSeparator
        ) { EmptyView() }
    }
}

// MARK: - Page scaffolding

/// A full-screen page: canvas background, page margin, stacked cards.
struct DSPage<Content: View>: View {
    var title: String?
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DSSpacing.cardGap) {
                if let title {
                    Text(title)
                        .dsText(DSTypography.title)
                        .padding(.top, DSSpacing.xs)
                }
                content
            }
            .frame(maxWidth: 640, alignment: .leading)
            .padding(.horizontal, DSSpacing.pageMargin)
            .frame(maxWidth: .infinity)
            .padding(.bottom, DSSpacing.lg)
        }
        .scrollIndicators(.hidden)
        .dsSafeScrollEdges()
        .background(DSPageBackdrop())
    }
}

// MARK: - States

/// Nothing to show yet — with an explanation and, usually, a way out.
struct DSEmptyStateView: View {
    var icon: String = "tray"
    let title: String
    var message: String?
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        DSCard {
            VStack(spacing: DSSpacing.sm) {
                Image(systemName: icon)
                    .font(.system(size: 28, weight: .light))
                    .foregroundStyle(DSColor.textTertiary)
                    .padding(.bottom, DSSpacing.xxs)
                Text(title)
                    .dsText(DSTypography.headline, color: DSColor.textSecondary)
                if let message {
                    Text(message)
                        .dsText(DSTypography.caption, color: DSColor.textTertiary)
                        .multilineTextAlignment(.center)
                }
                if let actionTitle, let action {
                    DSSecondaryButton(actionTitle, systemImage: "arrow.clockwise", action: action)
                        .padding(.top, DSSpacing.xs)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, DSSpacing.lg)
        }
    }
}

struct DSPageBackdrop: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        DSColor.canvas
            .overlay(alignment: .top) {
                if !reduceTransparency {
                    LinearGradient(colors: [DSColor.heroTop, DSColor.canvas],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(height: 280)
                }
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
    }
}

extension View {
    // Add breathing room to the insets supplied by navigation, sheets and
    // bottom actions. Keep the background full bleed and the keyboard adaptive.
    func dsSafeScrollEdges() -> some View {
        safeAreaPadding(.vertical, DSSpacing.sm)
            .scrollEdgeEffectStyle(.hard, for: .vertical)
    }

    func dsGroupedPage() -> some View {
        scrollContentBackground(.hidden)
            .dsSafeScrollEdges()
            .background(DSPageBackdrop())
            .environment(\.defaultMinListRowHeight, 50)
            .font(.subheadline)
            .listSectionSpacing(DSSpacing.md)
    }
}

/// A quiet loading placeholder. Never blocks the whole screen: the
/// surrounding page keeps its shape while this fills the area that is
/// still arriving.
struct DSLoadingView: View {
    var label: String?

    var body: some View {
        DSCard {
            HStack(spacing: DSSpacing.sm) {
                ProgressView()
                    .tint(DSColor.textSecondary)
                Text(label ?? "正在加载…")
                    .dsText(DSTypography.caption, color: DSColor.textSecondary)
                Spacer(minLength: 0)
            }
        }
    }
}

/// A failed load, with a retry.
struct DSErrorView: View {
    let title: String
    var message: String?
    var retry: (() -> Void)?

    var body: some View {
        DSCard(outline: DSColor.danger) {
            VStack(alignment: .leading, spacing: DSSpacing.sm) {
                HStack(spacing: DSSpacing.xs) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(DSColor.danger)
                    Text(title)
                        .dsText(DSTypography.headline)
                }
                if let message {
                    Text(message)
                        .dsText(DSTypography.caption, color: DSColor.textSecondary)
                }
                if let retry {
                    DSSecondaryButton("重试", systemImage: "arrow.clockwise", action: retry)
                        .padding(.top, DSSpacing.xxs)
                }
            }
        }
    }
}
