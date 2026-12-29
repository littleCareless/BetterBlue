import SwiftUI

/// Keep the concrete native shape all the way through to glassEffect.
enum DSGlassShape {
    case rounded(CGFloat)
    case capsule
    case circle
}

enum DSGlassMaterial {
    case regular
    case clear
}

extension View {
    func dsGlass(
        _ material: DSGlassMaterial = .regular,
        tint: Color? = nil,
        interactive: Bool = false,
        in shape: DSGlassShape,
        fallbackFill: Color = DSColor.surface
    ) -> some View {
        modifier(DSGlassModifier(material: material, tint: tint, interactive: interactive,
                                 shape: shape, fallbackFill: fallbackFill))
    }

    func dsGlassGroup(spacing: CGFloat = DSSpacing.glassGroup) -> some View {
        GlassEffectContainer(spacing: spacing) { self }
    }

    func dsGlassTextShadow() -> some View {
        modifier(DSGlassTextShadow())
    }

    // ViewExtensions.swift is shared with widgets that don't compile DesignSystem.
    func vehicleCardGlassEffect(radius: CGFloat = DSRadius.inset) -> some View {
        containerShape(DSRadius.rounded(radius))
            .dsGlass(interactive: true, in: .rounded(radius))
    }
}

struct DSGlassSurface: View {
    var material: DSGlassMaterial = .regular
    var tint: Color? = nil
    var interactive = false
    let shape: DSGlassShape
    var fallbackFill: Color = DSColor.surface

    var body: some View {
        Color.clear.dsGlass(material, tint: tint, interactive: interactive, in: shape, fallbackFill: fallbackFill)
    }
}

private struct DSGlassModifier: ViewModifier {
    let material: DSGlassMaterial
    let tint: Color?
    let interactive: Bool
    let shape: DSGlassShape
    let fallbackFill: Color

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        switch shape {
        case .rounded(let radius): surface(content, in: DSRadius.rounded(radius))
        case .capsule: surface(content, in: Capsule(style: .continuous))
        case .circle: surface(content, in: Circle())
        }
    }

    @ViewBuilder
    private func surface<S: InsettableShape>(_ content: Content, in outline: S) -> some View {
        let increased = contrast == .increased
        if reduceTransparency {
            content
                .background(fallbackFill, in: outline)
                .overlay {
                    outline.strokeBorder(increased ? DSColor.glassHighContrastStroke : DSColor.separator, lineWidth: 0.5)
                        .allowsHitTesting(false)
                }
        } else {
            let glass: Glass = material == .regular ? .regular : .clear
            content
                .glassEffect(glass.tint(tint).interactive(interactive), in: outline)
                .overlay {
                    if increased {
                        outline.strokeBorder(DSColor.glassHighContrastStroke, lineWidth: 0.5)
                            .allowsHitTesting(false)
                    }
                }
        }
    }
}

private struct DSGlassTextShadow: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        let color = colorScheme == .dark ? DSColor.glassTextShadowDark : DSColor.glassTextShadowLight
        content.shadow(color: reduceTransparency ? .clear : color, radius: 2, y: 0.5)
    }
}

struct DSHairlineDivider: View {
    var inset: CGFloat = DSSpacing.xs2_5
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        (contrast == .increased ? DSColor.glassHighContrastStroke : DSColor.glassHairline)
            .frame(height: 0.5)
            .padding(.horizontal, inset)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
