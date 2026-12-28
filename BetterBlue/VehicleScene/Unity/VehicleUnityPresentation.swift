import SwiftUI
import UIKit

extension EnvironmentValues {
    @Entry var launchSplashVisible = false
    @Entry var vehicleUnityEnabled = false
    @Entry var vehicleModelDisplay = VehicleModelMode.Display.image
    var vehicleUnityPresenting: Bool { vehicleModelDisplay == .scene }
}

struct UnityVehicleSlot: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil

    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

/// Collapse only the native background layers when the Unity window is visible.
struct VehicleFallbackBackdrop: ViewModifier {
    @Environment(\.vehicleUnityPresenting) private var presenting
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.opacity(presenting ? 0 : 1)
            .animation(presenting && !reduceMotion ? .easeOut(duration: 0.38) : nil, value: presenting)
    }
}

/// The full-screen Unity window renders the whole scene behind the native controls.
struct VehicleUnityPresentation: ViewModifier {
    let active: Bool
    let engineRunning: Bool
    let mirrors: VehicleRenderBridge.MirrorState
    var weather: VehicleRenderBridge.Weather = .sunny
    var chinaClock = false
    var defaultMode: VehicleModelMode = .scene
    @Environment(\.launchSplashVisible) private var launchSplashVisible
    @AppStorage(VehicleModelMode.preferenceKey) private var mode: VehicleModelMode?
    @AppStorage(VehicleRenderBridge.Place.preferenceKey) private var place = VehicleRenderBridge.Place.studio
    @Environment(\.colorScheme) private var scheme
    #if DEBUG
    @State private var reviewPlace: VehicleRenderBridge.Place?
    #endif
    private var selectedPlace: VehicleRenderBridge.Place {
        #if DEBUG
        if let reviewPlace { return reviewPlace }
        #endif
        return place
    }
    private var appearance: ColorScheme {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-VehicleNight") { return .dark }
        if ProcessInfo.processInfo.arguments.contains("-VehicleDay") { return .light }
        #endif
        return scheme
    }
    @Environment(\.scenePhase) private var phase
    @State private var nativeWindowID: ObjectIdentifier?
    private let runtime = UnityRuntimeManager.shared

    private var selectedMode: VehicleModelMode {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-VehicleImageCheck") { return .image }
        #endif
        return mode ?? defaultMode
    }

    private var unityConfigured: Bool {
        #if targetEnvironment(simulator) || targetEnvironment(macCatalyst)
        false
        #else
        return runtime.available
        #endif
    }

    func body(content: Content) -> some View {
        if unityConfigured {
            // Keep the view hierarchy and probe stable across changes. A false
            // visibility signal parks even a player with a cached viewport.
            let mode = selectedMode
            let available = runtime.canRender(in: nativeWindowID)
            let usable = mode.allowsUnity(launchSplashVisible: launchSplashVisible) && available
            let appActive = phase == .active
            let presenting = active && usable && runtime.isPresenting(in: nativeWindowID)
            content
                .environment(\.colorScheme, appearance)
                .environment(\.vehicleUnityEnabled, usable)
                .environment(\.vehicleModelDisplay, mode.display(unityAvailable: available, presenting: presenting))
                .overlayPreferenceValue(UnityVehicleSlot.self) { slot in
                    GeometryReader { proxy in
                        let frame = slot.map { proxy[$0].integral }
                        UnityWindowProbe(
                            rect: frame,
                            active: active && usable,
                            presenting: presenting,
                            appActive: appActive,
                            engineRunning: engineRunning,
                            mirrors: mirrors,
                            daylight: appearance == .light,
                            weather: weather,
                            place: selectedPlace,
                            chinaClock: chinaClock
                        ) { window in
                            if nativeWindowID != window { nativeWindowID = window }
                        }
                        .accessibilityHidden(true)
                    }
                    .allowsHitTesting(false)
                }
                #if DEBUG
                .task {
                    if ProcessInfo.processInfo.arguments.contains("-CheckVehicleOrbit") {
                        reviewPlace = .highlands
                        defer {
                            runtime.setCamera(.home, pull: 0)
                            reviewPlace = nil
                        }
                        do {
                            try await Task.sleep(for: .seconds(4))
                            for degrees in [0, 38, 128, 218, 308, 360] {
                                var framing = VehicleCameraFraming.home
                                framing.yaw = Float(degrees) * .pi / 180
                                runtime.setCamera(framing, pull: 0)
                                NSLog("[OrbitReview] %d", degrees)
                                try await Task.sleep(for: .seconds(8))
                            }
                        } catch { return }
                        return
                    }
                    guard ProcessInfo.processInfo.arguments.contains("-CheckVehiclePlaces") else { return }
                    defer { reviewPlace = nil }
                    for item in VehicleRenderBridge.Place.allCases {
                        reviewPlace = item
                        NSLog("[PlaceReview] %@", item.rawValue)
                        do { try await Task.sleep(for: .seconds(9)) } catch { return }
                    }
                }
                #endif
                .onReceive(NotificationCenter.default.publisher(for: .init("K5UnityVehicleEvent"))) { event in
                    if let json = event.object as? String { runtime.receive(json) }
                }
                .onReceive(NotificationCenter.default.publisher(for: .init("K5UnityStopped"))) { _ in
                    runtime.playerStopped()
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
                    runtime.memoryWarning()
                }
                .onReceive(NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification)) { _ in
                    runtime.refreshPowerPolicy()
                }
                .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
                    runtime.refreshPowerPolicy()
                }
        } else {
            content.environment(\.colorScheme, appearance)
        }
    }
}

private struct UnityWindowProbe: UIViewRepresentable {
    let rect: CGRect?
    let active: Bool
    let presenting: Bool
    let appActive: Bool
    let engineRunning: Bool
    let mirrors: VehicleRenderBridge.MirrorState
    let daylight: Bool
    let weather: VehicleRenderBridge.Weather
    let place: VehicleRenderBridge.Place
    let chinaClock: Bool
    let windowChanged: (ObjectIdentifier?) -> Void

    func makeUIView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.backgroundColor = .clear
        view.isOpaque = false
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: ProbeView, context: Context) {
        view.daylight = daylight
        view.weather = weather
        view.place = place
        view.chinaClock = chinaClock
        view.rect = rect
        view.active = active
        view.presenting = presenting
        view.appActive = appActive
        view.engineRunning = engineRunning
        view.mirrors = mirrors
        view.windowChanged = windowChanged
        view.scheduleUpdate()
    }

    static func dismantleUIView(_ view: ProbeView, coordinator: ()) {
        view.dismantle()
    }

    final class ProbeView: UIView {
        var rect: CGRect?
        var daylight = false
        var weather: VehicleRenderBridge.Weather = .sunny
        var place: VehicleRenderBridge.Place = .studio
        var chinaClock = false
        var active = false
        var presenting = false
        private struct Background {
            weak var view: UIView?
            let color: UIColor?
            let opaque: Bool
        }
        private var backgrounds: [Background] = []

        // Unity is in the window below the native UI. TabView inserts additional
        // hosting views between the car and the root managed by UnityNativeHost.
        private func updateBackgrounds() {
            guard active, presenting, let window, let root = window.rootViewController?.view else {
                restoreBackgrounds()
                return
            }
            var ancestor = superview
            while let view = ancestor, view !== root, view !== window {
                if view.isOpaque || (view.backgroundColor?.cgColor.alpha ?? 0) > 0 {
                    if !backgrounds.contains(where: { $0.view === view }) {
                        backgrounds.append(Background(view: view, color: view.backgroundColor, opaque: view.isOpaque))
                    }
                    view.isOpaque = false
                    view.backgroundColor = .clear
                }
                ancestor = view.superview
            }
        }

        private func restoreBackgrounds() {
            for background in backgrounds {
                background.view?.backgroundColor = background.color
                background.view?.isOpaque = background.opaque
            }
            backgrounds.removeAll()
        }
        var appActive = true
        var engineRunning = false
        var mirrors = VehicleRenderBridge.MirrorState()
        var windowChanged: ((ObjectIdentifier?) -> Void)?
        private var pending = false
        private var dismantled = false
        private weak var previousWindow: UIWindow?
        private var lastReportedAvailability: Bool?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil { restoreBackgrounds() }
            if window == nil, let previousWindow { UnityRuntimeManager.shared.detach(window: previousWindow) }
            previousWindow = window
            scheduleUpdate()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            scheduleUpdate()
        }

        func scheduleUpdate() {
            guard !pending, !dismantled else { return }
            pending = true
            Task { @MainActor [weak self] in
                guard let self, !self.dismantled else { return }
                self.pending = false
                self.updateBackgrounds()
                let window = self.window
                self.windowChanged?(window.map(ObjectIdentifier.init))
                let rect = self.rect.map { self.convert($0, to: window) }
                #if DEBUG
                let available = window != nil && rect != nil && self.active && self.appActive
                if self.lastReportedAvailability != available {
                    self.lastReportedAvailability = available
                    NSLog("[Vehicle Unity] slot: window=%@, viewport=%@, active=%@, appActive=%@",
                          String(window != nil), String(rect != nil), String(self.active), String(self.appActive))
                }
                #endif
                UnityRuntimeManager.shared.update(window: window, rect: rect,
                                                  visible: self.active, engineRunning: self.engineRunning,
                                                  mirrors: self.mirrors,
                                                  daylight: self.daylight, weather: self.weather, place: self.place,
                                                  chinaClock: self.chinaClock, appActive: self.appActive)
            }
        }

        func dismantle() {
            dismantled = true
            restoreBackgrounds()
            windowChanged = nil
            if let window { UnityRuntimeManager.shared.detach(window: window) }
            previousWindow = nil
        }
    }
}
