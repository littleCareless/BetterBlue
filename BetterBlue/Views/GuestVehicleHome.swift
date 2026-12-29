import BetterBlueKit
import SwiftUI

struct GuestVehicleHome: View {
    let openProfile: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var headerHeight: CGFloat = 96

    // Display only. This object is never inserted in SwiftData or used by a client.
    @State private var demoVehicle = BBVehicle(from: Vehicle(
        vin: "", regId: "", model: "凯酷 K5", accountId: UUID(), fuelType: .gas,
        generation: 3, odometer: Distance(length: 0, units: .kilometers)
    ))
    @State private var cameraFraming = VehicleCameraFraming.home

    var body: some View {
        GeometryReader { proxy in
            let heroHeight = min(275, max(174, proxy.size.height * 0.32))
            ScrollView {
                VStack(spacing: 12) {
                    hero(height: heroHeight)

                    VStack(spacing: 12) {
                        HomeDualCards(
                            location: nil, climateOn: nil, setPoint: nil,
                            fuelPercent: 68, fuelRangeText: "386 km", showsFuelCard: true, onFuel: openProfile,
                            onLocation: openProfile, onClimate: { _ in openProfile() }
                        )
                        HomeFeatureList(vehicle: demoVehicle) { _ in openProfile() }
                    }
                    .background {
                        VehicleCardBackdrop().padding(.horizontal, -DSSpacing.pageMargin)
                    }
                }
                .padding(.horizontal, DSSpacing.pageMargin)
                .padding(.bottom, 20)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
            .dsSafeScrollEdges()
            .scrollEdgeEffectHidden(true, for: .bottom)
            .toolbarBackground(.hidden, for: .tabBar)
            .background(alignment: .top) {
                HomeHeroStage(
                    vehicle: demoVehicle, height: heroHeight, showsOverheadStatus: false,
                    cameraFraming: $cameraFraming
                )
                .padding(.top, headerHeight)
                .padding(.horizontal, DSSpacing.pageMargin)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
                .allowsHitTesting(false)
            }
            .background {
                VehicleStudioBackdrop(header: headerHeight, stage: heroHeight)
                    .modifier(VehicleFallbackBackdrop())
            }
        }
        .background { DSPageBackdrop().modifier(VehicleFallbackBackdrop()) }
        .toolbar(.hidden, for: .navigationBar)
    }

    private func hero(height: CGFloat) -> some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: DSSpacing.xxs))
                    : AnyLayout(HStackLayout(spacing: DSSpacing.xs))
                layout {
                    Text(demoVehicle.displayName)
                        .font(.headline)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text("演示车辆")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(DSColor.accent)
                        .padding(.horizontal, DSSpacing.sm)
                        .padding(.vertical, DSSpacing.xxs)
                        .background(DSColor.accentSoft, in: Capsule())
                }
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("386").font(.largeTitle.monospacedDigit())
                    Text("km").font(.subheadline)
                }
                ProgressBarTrack(value: 68, tint: DSColor.success)
                    .frame(width: 80, height: 3)
            }
            .foregroundStyle(DSColor.textPrimary)
            .padding(.vertical, DSSpacing.xs)
            .frame(minHeight: 96)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("演示车辆，\(demoVehicle.displayName)，剩余油量 68%，续航 386 公里")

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
                            .font(.system(size: 23))
                            .foregroundStyle(DSColor.textPrimary)
                            .dsGlassTextShadow()
                            .frame(width: VehicleConsolePanel.Layout.homeButtonDiameter,
                                   height: VehicleConsolePanel.Layout.homeButtonDiameter)
                            .background(DSColor.surfaceElevated.opacity(0.74), in: Circle())
                            .dsGlass(.clear, interactive: true, in: .circle, fallbackFill: DSColor.surfaceElevated)
                            .frame(maxWidth: .infinity)
                    }
                }
                .opacity(0.85)
                .contentShape(Rectangle())
            }
            .buttonStyle(DSPressStyle())
            .accessibilityHidden(true)

            Button(action: openProfile) {
                Label("前往我的", systemImage: "person.crop.circle")
                    .font(.headline)
                    .padding(.horizontal, DSSpacing.sm)
            }
            .buttonStyle(.glassProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .accessibilityHint("登录 Kia 账号或体验模拟凯酷")
            Text("当前为演示数据。到「我的」添加账号，可登录 Kia 或体验模拟凯酷。")
                .font(.footnote)
                .multilineTextAlignment(.center)
                .foregroundStyle(DSColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .dsGlassGroup()
        .padding(.vertical, 12)
    }
}
