import BetterBlueKit
import SwiftUI

extension BBVehicle {
    var automaticPlate: String? {
        plateNo ?? nicknamePlate ?? (isChinaKia ? VehicleProfile.nicknamePlate(model) : nil)
    }

    var isK5: Bool {
        if let projectNm { return ["DL3C", "DL3A"].contains(projectNm) }
        return (modelName ?? model).hasPrefix("凯酷") || (modelName ?? model).uppercased() == "K5"
    }

}

struct VehicleThumbnail: View {
    let vehicle: BBVehicle
    var hero = false

    private var imageURL: URL? {
        guard let raw = vehicle.carImageURL, let url = URL(string: raw),
              url.scheme?.lowercased() == "https", url.host != nil else { return nil }
        return url
    }

    var body: some View {
        AsyncImage(url: vehicle.isChinaKia ? nil : imageURL) { phase in
            if let image = phase.image {
                image.resizable().scaledToFit()
            } else if hero || vehicle.isK5 {
                K5FactoryImage()
            } else {
                Image(systemName: "car.side.fill").font(.system(size: 37)).foregroundStyle(DSColor.accent)
            }
        }
        .accessibilityHidden(true)
    }
}

/// The horizon tracks the middle of the visible car, independently of the
/// scroll view. Keep the header and action row on quiet, opaque surfaces.
struct VehicleStudioBackdrop: View {
    let header: CGFloat
    let stage: CGFloat
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let night = scheme == .dark
        let horizon = header + stage * 0.43
        let floor = max(1, stage * 0.57)
        let reflection = Color(hex: night ? 0xA38C91 : 0xE8E8E8)
        VStack(spacing: 0) {
            LinearGradient(stops: [
                .init(color: DSColor.heroTop, location: 0),
                .init(color: Color(hex: night ? 0x1D2948 : 0xD7E7F9), location: 0.57),
                .init(color: Color(hex: night ? 0x555576 : 0xEAF0FC), location: 0.79),
                .init(color: Color(hex: night ? 0xAB8586 : 0xFFF5E6), location: 0.93),
                .init(color: Color(hex: night ? 0xDAB291 : 0xFFFAEF), location: 0.97),
                .init(color: reflection, location: 1)
            ], startPoint: .top, endPoint: .bottom)
            .frame(height: horizon)
            LinearGradient(stops: [
                .init(color: reflection, location: 0),
                .init(color: Color(hex: night ? 0x82798B : 0xCCD5E1), location: 0.06),
                .init(color: Color(hex: night ? 0x4A5069 : 0xD8E2EF), location: 0.32),
                .init(color: DSColor.canvas, location: 1)
            ], startPoint: .top, endPoint: .bottom)
            .frame(height: floor)
            DSColor.canvas
        }
        .overlay(alignment: .top) {
            if !reduceTransparency {
                EllipticalGradient(colors: [.white.opacity(night ? 0.24 : 0.46), .clear],
                                   center: UnitPoint(x: 0.22, y: 0.5), endRadiusFraction: 0.5)
                    .frame(height: stage * 0.7)
                    .offset(y: horizon - stage * 0.35)
            }
        }
        .accessibilityHidden(true)
    }
}

/// The factory PNG has wide transparent margins. Fit the visible body and
/// its contact shadow, without stretching the image or requesting a URL.
struct VehicleHeroArtwork: View {
    var body: some View {
        GeometryReader { proxy in
            let width = min(proxy.size.width * 1.59, proxy.size.height * 2.42)
            ZStack {
                EllipticalGradient(colors: [DSColor.heroShadow, .clear], endRadiusFraction: 0.5)
                    .frame(width: width * 0.57, height: width * 0.085)
                    .offset(y: width * 0.148)
                K5FactoryImage()
                    .frame(width: width)
                    .shadow(color: DSColor.heroShadow, radius: 6, y: 5)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .mask {
                // Feather only the cropped edges of the baked contact shadow.
                LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.08),
                                       .init(color: .black, location: 0.92), .init(color: .clear, location: 1)],
                               startPoint: .leading, endPoint: .trailing)
            }
        }
        .accessibilityHidden(true)
    }
}
