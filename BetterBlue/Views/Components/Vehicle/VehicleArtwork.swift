import BetterBlueKit
import SwiftUI

extension BBVehicle {
    var reportedSetPoint: String? {
        guard reportedAirOn == true,
              let value = isChinaKia ? cabinStatus?.activeSetPoint(for: fuelType) : climateStatus?.temperature else { return nil }
        return value.units.format(value.value, to: .celsius)
    }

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
                (UIImage(named: "dl3c_ABP").map { Image(uiImage: $0) } ?? Image(systemName: "car.side.fill")).resizable().scaledToFit()
            } else {
                Image(systemName: "car.side.fill").font(.system(size: 37)).foregroundStyle(DSColor.accent)
            }
        }
        .accessibilityHidden(true)
    }
}
