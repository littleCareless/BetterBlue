import BetterBlueKit
import SwiftUI

enum CabinBodyStyle: String {
    case sedan, suv, mpv

    // Centers in the 350 dp coordinate system of layout_car_{style}.xml.
    var height: CGFloat { self == .mpv ? 684 : 686 }
    var wheel: CGPoint { self == .mpv ? .init(x: 117, y: 227) : .init(x: 115, y: 250) }
    var rearGlass: CGFloat {
        switch self { case .sedan: 578; case .suv: 611; case .mpv: 631.5 }
    }
    var mirrors: (CGPoint, CGPoint) {
        switch self {
        case .sedan: (.init(x: 38, y: 233.5), .init(x: 311.5, y: 230.5))
        case .suv: (.init(x: 36, y: 229.5), .init(x: 317, y: 232))
        case .mpv: (.init(x: 35.5, y: 207), .init(x: 317.5, y: 211))
        }
    }
    var seats: [(KiaCabinFeature, String, String, CGFloat, CGFloat)] {
        let frontY: CGFloat = self == .mpv ? 288 : 303
        let rearY: CGFloat = self == .mpv ? 404 : (self == .suv ? 421 : 438)
        return [
            (.driver, "驾驶座", "drvSeatHeatState", self == .sedan ? 117 : 116, frontY),
            (.passenger, "副驾驶座", "astSeatHeatState", self == .mpv ? 229.3 : (self == .suv ? 232 : 233), frontY),
            (.rearLeft, "后排左座", "rlSeatHeatState", self == .mpv ? 132 : (self == .suv ? 127 : 119.3), rearY),
            (.rearRight, "后排右座", "rrSeatHeatState", self == .mpv ? 218 : (self == .suv ? 226.7 : 228), rearY)
        ]
    }
}

extension BBVehicle {
    var cabinBodyStyle: CabinBodyStyle {
        if projectNm == "DL3C" || projectNm == "DL3A" { return .sedan }
        return CabinBodyStyle(rawValue: bodyType ?? "") ?? .sedan
    }
}

/// Keep the status markers and the climate illustration in one coordinate space.
struct VehicleCabinArtwork: View {
    let style: CabinBodyStyle

    var body: some View {
        if let image = UIImage(named: "car_\(style.rawValue)") {
            Image(uiImage: image).resizable()
        } else {
            CabinOutline(style: style)
        }
    }
}

/// A neutral plan view when the optional OEM artwork isn't bundled. No open,
/// closed, heating or cooling state is inferred from this drawing.
private struct CabinOutline: View {
    let style: CabinBodyStyle

    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 350, y: size.height / style.height)
            let outline = DSColor.textSecondary
            let h = style.height
            let back = style.rearGlass
            let shell = Path(roundedRect: .init(x: 48, y: 10, width: 254, height: h - 20), cornerRadius: 88)
            context.fill(shell, with: .color(DSColor.surfaceElevated))
            context.stroke(shell, with: .color(outline.opacity(0.64)), lineWidth: 3)
            let grille = Path(roundedRect: .init(x: 118, y: 23, width: 114, height: 6), cornerRadius: 3)
            context.fill(grille, with: .color(outline.opacity(0.42)))
            for center in [style.mirrors.0, style.mirrors.1] {
                let mirror = Path(roundedRect: .init(x: center.x - 16, y: center.y - 11, width: 32, height: 22),
                                  cornerRadius: 10)
                context.fill(mirror, with: .color(outline.opacity(0.65)))
            }
            let glass = Path(roundedRect: .init(x: 60, y: 127, width: 230, height: back - 87), cornerRadius: 62)
            context.fill(glass, with: .color(outline.opacity(0.24)))
            let cabin = Path(roundedRect: .init(x: 76, y: 210, width: 198, height: back - 265), cornerRadius: 42)
            context.fill(cabin, with: .color(DSColor.surface))
            for seat in style.seats {
                let cushion = Path(roundedRect: .init(x: seat.3 - 37, y: seat.4 - 32, width: 74, height: 74),
                                   cornerRadius: 20)
                context.fill(cushion, with: .color(DSColor.surfaceElevated))
                context.stroke(cushion, with: .color(outline.opacity(0.45)), lineWidth: 2)
                let headrest = Path(roundedRect: .init(x: seat.3 - 21, y: seat.4 + 29, width: 42, height: 17),
                                    cornerRadius: 7)
                context.fill(headrest, with: .color(outline.opacity(0.52)))
            }
            let wheel = Path(ellipseIn: .init(x: style.wheel.x - 18, y: style.wheel.y - 18, width: 36, height: 36))
            var spokes = Path()
            spokes.move(to: .init(x: style.wheel.x - 17, y: style.wheel.y - 4))
            spokes.addLine(to: style.wheel)
            spokes.addLine(to: .init(x: style.wheel.x + 17, y: style.wheel.y - 4))
            spokes.move(to: style.wheel)
            spokes.addLine(to: .init(x: style.wheel.x, y: style.wheel.y + 17))
            context.stroke(spokes, with: .color(outline), lineWidth: 3)
            context.stroke(wheel, with: .color(outline), lineWidth: 5)
        }
    }
}


struct VehicleCabinView: View {
    let vehicle: BBVehicle
    @State private var selection: String?

    private var style: CabinBodyStyle { vehicle.cabinBodyStyle }

    private var climate: VehicleStatus.CabinStatus? { vehicle.cabinStatus }

    private func state(_ on: Bool?) -> String {
        guard let on else { return "暂无状态" }
        return on ? "开启" : "关闭"
    }

    var body: some View {
        VehicleCabinArtwork(style: style)
            .aspectRatio(350 / style.height, contentMode: .fit)
            .accessibilityHidden(true)
            .overlay {
                GeometryReader { proxy in
                    let scale = proxy.size.width / 350
                    zones(scale)
                }
            }
            .frame(maxWidth: 300)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .alert(selection ?? "", isPresented: Binding(
                get: { selection != nil }, set: { if !$0 { selection = nil } }
            )) { Button("知道了", role: .cancel) {} } message: {
                Text((vehicle.isChinaKia ? vehicle.syncDate : vehicle.lastUpdated).map { "车辆上报时间 " + ChinaDisplayTime.record($0, seconds: true) } ?? "暂无上报时间")
            }
    }

    @ViewBuilder private func zones(_ scale: CGFloat) -> some View {
        let features = vehicle.cabinFeatureNames ?? []
        // The XML's top mask is decorative. Place the hood on the painted panel
        // and use the windshield airflow area for defrost.
        marker("引擎盖", "car.side.front.open", state(vehicle.hoodOpen), .init(x: 175, y: 59), scale, wide: true)
        marker("除霜", "windshield.front.and.heat.waves", state(climate?.defrostOn),
               .init(x: 175, y: 173), scale, wide: true)
        if features.contains(KiaCabinFeature.mirrors.rawValue) {
            marker("左后视镜加热", "heat.waves", state(climate?.mirrorHeating), style.mirrors.0, scale)
            marker("右后视镜加热", "heat.waves", state(climate?.mirrorHeating), style.mirrors.1, scale)
        }
        if features.contains(KiaCabinFeature.steering.rawValue) {
            marker("方向盘加热", "steeringwheel", state(climate?.steeringWheelHeatingOn), style.wheel, scale)
        }
        if features.contains(KiaCabinFeature.rearWindow.rawValue) {
            marker("后窗加热", "heat.waves", state(climate?.rearWindowHeating),
                   .init(x: 175, y: style.rearGlass), scale)
        }
        ForEach(style.seats, id: \.2) { seat in
            if features.contains(seat.0.rawValue) {
                let value = climate?.seatHeatStates?[seat.2] ?? -1
                let cooling = (3...5).contains(value)
                let heating = (6...8).contains(value)
                let title = cooling ? "通风 \(value - 2) 档" : heating ? "加热 \(value - 5) 档" : value == 0 ? "关闭" : "暂无状态"
                marker(seat.1, cooling ? "fan.fill" : heating ? "heat.waves" : "carseat.left",
                       title, .init(x: seat.3, y: seat.4), scale)
            }
        }
    }

    private func marker(_ name: String, _ icon: String, _ value: String, _ point: CGPoint,
                        _ scale: CGFloat, wide: Bool = false) -> some View {
        Button { selection = "\(name) · \(value)" } label: {
            HStack(spacing: 5) {
                Image(systemName: icon)
                if wide { Text(name) }
            }
            .font(.system(size: wide ? 14 : 17, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, wide ? 13 : 0)
            .frame(minWidth: 36, minHeight: 36)
            .background(value == "开启" ? DSColor.accent : Color.black.opacity(0.77), in: Capsule())
            .overlay(Capsule().stroke(.white.opacity(0.45), lineWidth: 1))
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(DSPressStyle())
        .accessibilityLabel(name)
        .accessibilityValue(value)
        .position(x: point.x * scale, y: point.y * scale)
    }
}
