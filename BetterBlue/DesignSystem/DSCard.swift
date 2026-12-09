//
//  DSCard.swift
//  BetterBlue
//
//  The card: a rounded surface with generous padding, one quiet shadow,
//  and a hairline that only shows on light backgrounds (on the dark
//  canvas the value step between canvas and card is the separation).
//  Cards stack with `DSSpacing.cardGap` between them, and their corners
//  are concentric with whatever contains them when `DSCardGroup` is used
//  as the page's background container.
//

import SwiftUI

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

    @Environment(\.colorScheme) private var colorScheme

    private var resolvedPadding: CGFloat {
        if let padding { return padding }
        switch variant {
        case .standard: return DSSpacing.lg
        case .inset: return DSSpacing.md
        case .floating: return DSSpacing.md
        }
    }

    private var fill: Color {
        switch variant {
        case .standard: return DSColor.surface
        case .inset: return DSColor.surfaceElevated
        case .floating: return DSColor.surfaceElevated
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
        content
            .padding(resolvedPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(fill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .stroke(
                        outline ?? (colorScheme == .light ? DSColor.separator : .clear),
                        lineWidth: outline == nil ? 1 : 1.5
                    )
            )
            // Clip before the shadow so the shadow isn't cut off at the
            // card's own edge.
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .dsShadow(variant == .inset ? DSShadow.inset : DSShadow.card)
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
                        .dsText(DSTypography.label, color: DSColor.textTertiary)
                        .padding(.bottom, DSSpacing.sm)
                }
                VStack(spacing: 0) {
                    content
                }
            }
        }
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
            HStack(spacing: DSSpacing.md) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(iconTint)
                        .frame(width: 26, height: 26)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .dsText(DSTypography.rowLabel)
                    if let subtitle {
                        Text(subtitle)
                            .dsText(DSTypography.caption, color: DSColor.textSecondary)
                    }
                }
                Spacer(minLength: DSSpacing.sm)
                trailing()
            }
            .padding(.vertical, DSSpacing.sm)
            if showsSeparator {
                Rectangle()
                    .fill(DSColor.separator)
                    .frame(height: 1 / displayScale)
                    .padding(.leading, icon == nil ? 0 : 26 + DSSpacing.md)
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
            .padding(.horizontal, DSSpacing.pageMargin)
            .padding(.bottom, DSSpacing.xxl)
        }
        .scrollIndicators(.hidden)
        .background(DSColor.canvas)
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
