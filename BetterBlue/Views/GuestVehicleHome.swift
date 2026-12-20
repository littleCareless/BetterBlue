import BetterBlueKit
import SwiftUI

struct GuestVehicleHome: View {
    let openProfile: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.vehicleUnityPresenting) private var unityPresenting

    // Display only. This object is never inserted in SwiftData or used by a client.
    @State private var demoVehicle = BBVehicle(from: Vehicle(
        vin: "", regId: "", model: "Kia K5", accountId: UUID(), fuelType: .gas,
        generation: 3, odometer: Distance(length: 0, units: .kilometers)
    ))
    @State private var cameraFraming = VehicleCameraFraming.home

    var body: some View {
        GeometryReader { proxy in
            let heroHeight = min(320, max(180, proxy.size.height * 0.39))
            ScrollView {
                VStack(spacing: 12) {
                    hero(height: heroHeight)

                    VStack(spacing: 12) {
                        HomeDualCards(
                            location: nil, climateOn: nil, setPoint: nil,
                            fuelPercent: 68, fuelRangeText: "386 km", showsFuelCard: true,
                            onLocation: openProfile, onClimate: { _ in openProfile() }
                        )
                        HomeFeatureList { _ in openProfile() }
                    }
                    .opacity(0.66)
                    .background {
                        VehicleCardBackdrop().padding(.horizontal, -16)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 20)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
            .dsSafeScrollEdges()
            .background(alignment: .top) {
                HomeHeroStage(
                    vehicle: demoVehicle, primaryColor: DSColor.accent, displayName: demoVehicle.displayName,
                    isLocked: nil, updatedText: nil, rangeText: nil, rangeUnit: "km", rangeCaption: "",
                    energyPercent: nil, progressIsFuel: true, height: heroHeight, showsOverheadStatus: false,
                    cameraFraming: $cameraFraming, allowsManualCamera: false
                )
                .padding(.top, 70)
                .padding(.horizontal, 16)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
                .allowsHitTesting(false)
            }
        }
        .background { DSColor.canvas.ignoresSafeArea().modifier(VehicleFallbackBackdrop()) }
        .toolbar(.hidden, for: .navigationBar)
    }

    private func hero(height: CGFloat) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(demoVehicle.displayName).font(.title2.weight(.semibold))
                    Text("演示车辆").font(.caption.weight(.medium))
                        .foregroundStyle(DSColor.textSecondary)
                }
                Spacer()
                Text("386 km").font(.title2.monospacedDigit().weight(.semibold))
            }
            .foregroundStyle(DSColor.textPrimary)
            .frame(height: 58, alignment: .top)
            .padding(.top, 12)

            HomeHeroInteractionLayer(cameraFraming: $cameraFraming, height: height, enabled: true)

            gatedCommands
        }
        .environment(\.colorScheme, scheme)
    }

    private var gatedCommands: some View {
        VStack(spacing: 12) {
            Button(action: openProfile) {
                HStack(spacing: 0) {
                    ForEach(VehicleQuickCommand.catalog.prefix(QuickCommandSlots.rowSize)) { command in
                        Image(systemName: command.systemImage)
                            .font(.system(size: 27, weight: .medium))
                            .foregroundStyle(DSColor.textPrimary)
                            .frame(width: VehicleConsolePanel.Layout.homeButtonDiameter,
                                   height: VehicleConsolePanel.Layout.homeButtonDiameter)
                            .glassEffect(.regular.interactive(), in: Circle())
                            .frame(maxWidth: .infinity)
                    }
                }
                .opacity(0.85)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHidden(true)

            Button(action: openProfile) {
                Label("前往我的登录", systemImage: "lock.fill")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 6)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .accessibilityHint("登录后可查看车况并使用车控")
        }
        .padding(.vertical, 12)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: DSRadius.card, style: .continuous))
    }
}
