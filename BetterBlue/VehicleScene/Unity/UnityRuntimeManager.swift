import SwiftUI
import UIKit
import OSLog

enum VehicleModelMode: String, CaseIterable {
    case image = "2D"
    case scene = "3D"

    static let preferenceKey = "vehicleModelMode"

    // Unity creates its own UIWindow during runEmbedded, before Swift can
    // lower its level. Keep it out of the entire splash, including dismissal.
    func allowsUnity(launchSplashVisible: Bool) -> Bool {
        self == .scene && !launchSplashVisible
    }

    // The splash can temporarily prevent startup without changing the chosen model.
    enum Display { case image, waitingForFrame, scene }

    func display(unityAvailable: Bool, presenting: Bool) -> Display {
        guard self == .scene, unityAvailable else { return .image }
        return presenting ? .scene : .waitingForFrame
    }
}

struct RenderScheduler {
    var thermalState: ProcessInfo.ThermalState = .nominal
    var lowPower = false

    func interval(interactive: Bool, animated: Bool) -> Int {
        if thermalState == .critical { return 4 }
        if thermalState == .serious || lowPower { return interactive ? 2 : 4 }
        return interactive ? 1 : (animated ? 3 : 4)
    }
}

@MainActor
@Observable
final class UnityRuntimeManager {
    static let shared = UnityRuntimeManager()

    var available: Bool { host.isAvailable }
    private(set) var presenting = false
    private(set) var failed = false

    @ObservationIgnored private let host = UnityNativeHost()
    @ObservationIgnored private lazy var bridge = VehicleRenderBridge { [host] in host.send($0) }
    private let log = Logger(subsystem: "com.ning.BetterBlue", category: "UnityVehicle")
    private weak var owner: UIWindow?
    private var started = false
    private var ready = false
    private var didReportFirstViewport = false
    private var visible = false
    private var appActive = true
    private var paused = false
    private var trimOnResume = false
    private var pendingAck = false
    private var viewport: VehicleRenderBridge.Viewport?
    private var parkedViewport: VehicleRenderBridge.Viewport?
    private var camera = VehicleCameraFraming.home
    private var pull: CGFloat = 0
    private var revision = 0
    private var engineRunning = false
    private var mirrors = VehicleRenderBridge.MirrorState()
    private var resetMirrors = true
    private var daylight = false
    private var chinaClock = false
    private var place: VehicleRenderBridge.Place = .studio
    private var weather: VehicleRenderBridge.Weather = .sunny
    private var interactive = false
    private var idleTask: Task<Void, Never>?
    private var presentationTask: Task<Void, Never>?

    private var scheduler = RenderScheduler()

    private init() {
        VehicleRenderBridge.Place.migrateSelection(in: AppPreferences.local)
        refreshPowerPolicy()
    }

    func refreshPowerPolicy() {
        let process = ProcessInfo.processInfo
        scheduler = RenderScheduler(thermalState: process.thermalState, lowPower: process.isLowPowerModeEnabled)
        sendState()
    }

    func isPresenting(in window: ObjectIdentifier?) -> Bool {
        guard let owner, let window else { return false }
        return ObjectIdentifier(owner) == window && presenting
    }

    /// The embedded player belongs to its original UIWindowScene. A second
    /// scene can still use the native artwork without waiting for its own ack.
    func canRender(in window: ObjectIdentifier?) -> Bool {
        guard !failed else { return false }
        guard started else { return true }
        guard let owner else { return false }
        return window == nil || window == ObjectIdentifier(owner)
    }

    func update(
        window: UIWindow?,
        rect: CGRect?,
        visible: Bool,
        engineRunning: Bool,
        mirrors: VehicleRenderBridge.MirrorState = .init(),
        daylight: Bool = false,
        weather: VehicleRenderBridge.Weather = .sunny,
        place: VehicleRenderBridge.Place = .studio,
        chinaClock: Bool = false,
        appActive: Bool = true
    ) {
        guard let window, canRender(in: ObjectIdentifier(window)) else { return }
        // SwiftUI can briefly remove the slot during layout or sheet transitions.
        let nextViewport = rect.flatMap { viewport(for: $0, in: window.bounds) } ?? viewport
        self.visible = visible && nextViewport != nil
        if !self.visible {
            self.appActive = appActive
            park()
            return
        }
        let wasAppActive = self.appActive
        self.appActive = appActive
        if !appActive {
            // Keep the last rendered 3D frame on screen during swipe-up / App Switcher /
            // Control Center / background snapshotting. UnityNativeHost forwards UIApplication
            // lifecycle events to pause Unity's loop without hiding the window or flashing to 2D.
            cancelViewportWait()
            idleTask?.cancel()
            interactive = false
            return
        }
        // A confirmed frame can be shown immediately on the same tab/window.
        // Reuse only an unchanged scene. A resize or account switch needs a new ack.
        let resumeFrame = paused && ready && !trimOnResume && wasAppActive &&
            parkedViewport == nextViewport && self.engineRunning == engineRunning &&
            self.daylight == daylight && self.place == place && self.weather == weather &&
            self.chinaClock == chinaClock && self.mirrors == mirrors
        parkedViewport = nil
        if !started {
            self.owner = window
            started = true
            #if DEBUG
            let launchTime = CACurrentMediaTime()
            #endif
            guard host.start(window: window) else { fail("Unable to start UnityFramework"); return }
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-SplashTiming") {
                NSLog("[SplashProbe] Unity startup %.1f ms", (CACurrentMediaTime() - launchTime) * 1000)
            }
            #endif
        } else if paused {
            host.setPaused(false)
            paused = false
            if resumeFrame {
                guard host.present(true) else { fail("Unity window is unavailable"); return }
                viewport = nextViewport
                presenting = true
            }
        }
        if trimOnResume && ready {
            bridge.trimResources()
            trimOnResume = false
        }
        let moved = viewport != nextViewport
        let needsResumeFrame = !wasAppActive && (pendingAck || !presenting)
        if moved || needsResumeFrame {
            viewport = nextViewport
            // A queued acknowledgement may have arrived while inactive.
            // Unity only acknowledges a revision once, even after resuming.
            revision += 1
            pendingAck = true
            // Keep the last scene visible while Unity renders the updated framing.
            waitForViewportFrame()
        }
        let environmentChanged = self.engineRunning != engineRunning || self.daylight != daylight || self.place != place || self.weather != weather
            || self.chinaClock != chinaClock || self.mirrors != mirrors
        if self.mirrors.owner != mirrors.owner || !wasAppActive || !presenting { resetMirrors = true }
        self.mirrors = mirrors
        self.chinaClock = chinaClock
        self.daylight = daylight
        self.engineRunning = engineRunning
        self.weather = weather
        self.place = place
        if moved || environmentChanged || needsResumeFrame || resumeFrame {
            requestFullRate()
            sendState()
        } else if !wasAppActive {
            sendState()
        }
    }

    func detach(window: UIWindow) {
        guard owner === window else { return }
        visible = false
        park()
    }

    func setCamera(_ framing: VehicleCameraFraming, pull: CGFloat) {
        guard camera != framing || self.pull != pull else { return }
        camera = framing
        self.pull = pull
        guard appActive else { return }
        requestFullRate()
        sendState()
    }

    func receive(_ json: String) {
        guard started, !failed else { return }
        do {
            let event = try bridge.decode(json)
            switch event.kind {
            case .ready:
                guard !ready else { return }
                log.notice("Unity vehicle scene reported Ready")
                ready = true
                sendState()
            case .viewportRendered:
                guard ready, visible, appActive, !paused, pendingAck, event.revision == revision else { return }
                guard presenting || host.present(true) else { fail("Unity window is unavailable"); return }
                presenting = true
                pendingAck = false
                cancelViewportWait()
                if !didReportFirstViewport {
                    didReportFirstViewport = true
                    log.notice("Unity vehicle viewport rendered and presented")
                    #if DEBUG
                    if ProcessInfo.processInfo.arguments.contains("-SplashTiming") { NSLog("[SplashProbe] vehicle visible") }
                    #endif
                }
            case .failed:
                fail(event.detail ?? "Unity scene initialization failed")
            case .renderState, .trimResources:
                break
            }
        } catch {
            fail("Incompatible Unity vehicle bridge")
        }
    }

    func playerStopped() {
        fail("Unity player stopped")
    }

    func memoryWarning() {
        guard started, !failed else { return }
        parkedViewport = nil
        if appActive && visible && ready && !paused {
            bridge.trimResources()
        } else {
            trimOnResume = true
        }
    }

    private func viewport(for rect: CGRect, in window: CGRect) -> VehicleRenderBridge.Viewport? {
        guard rect.width > 0, rect.height > 0, window.width > 0, window.height > 0,
              rect.minX.isFinite, rect.minY.isFinite else { return nil }
        // A slot can scroll completely offscreen. Clamp the projection, never
        // park the full-window scene just because the user reached an edge.
        let width = min(rect.width, window.width)
        let height = min(rect.height, window.height)
        let rect = CGRect(x: min(max(rect.minX, window.minX), window.maxX - width),
                          y: min(max(rect.minY, window.minY), window.maxY - height),
                          width: width, height: height)
        return .init(x: (rect.minX - window.minX) / window.width,
                     y: (window.maxY - rect.maxY) / window.height,
                     width: rect.width / window.width, height: rect.height / window.height)
    }

    private func requestFullRate() {
        interactive = true
        idleTask?.cancel()
        idleTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(650))
            guard !Task.isCancelled, let self else { return }
            self.interactive = false
            self.sendState()
        }
    }

    private func sendState() {
        guard appActive, ready, visible, !paused, let viewport else { return }
        let interval = scheduler.interval(interactive: interactive, animated: weather.isAnimated)
        bridge.render(viewport: viewport, camera: camera, revision: revision, engineRunning: engineRunning,
                      frameInterval: interval, pull: pull, daylight: daylight, weather: weather, place: place, chinaClock: chinaClock,
                      mirrorPose: mirrors.pose, resetMirrors: resetMirrors)
        resetMirrors = false
    }

    private func hide() {
        if presenting { _ = host.present(false) }
        presenting = false
    }

    private func waitForViewportFrame() {
        // Layout changes can supersede a revision without granting the renderer more time.
        guard presentationTask == nil else { return }
        let frameTimeout: Duration = .seconds(5)
        let timeout: Duration = didReportFirstViewport ? frameTimeout : .seconds(25)
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        presentationTask = Task { [weak self] in
            try? await clock.sleep(until: deadline)
            guard !Task.isCancelled, let self, self.visible, !self.paused else { return }
            self.log.warning("Unity viewport delayed, resending current state")
            // Unity emits viewportRendered only once per revision. Request a
            // fresh acknowledgement if the first one was lost in transit.
            if self.ready && !self.presenting { self.revision += 1 }
            self.sendState()
            // A resize can keep the last confirmed frame indefinitely. Without
            // one, give a late Ready/ack one more window before committing to 2D.
            if self.presenting {
                self.presentationTask = nil
                return
            }
            try? await Task.sleep(for: frameTimeout)
            guard !Task.isCancelled, self.visible, self.appActive, !self.paused,
                  self.pendingAck, !self.presenting else { return }
            self.fail("Unity did not present a viewport after retry")
        }
    }

    private func cancelViewportWait() {
        presentationTask?.cancel()
        presentationTask = nil
    }

    private func park() {
        if !paused {
            parkedViewport = presenting && !pendingAck && !failed ? viewport : nil
        }
        cancelViewportWait()
        pendingAck = false
        hide()
        idleTask?.cancel()
        interactive = false
        if started && !paused {
            host.setPaused(true)
            paused = true
        }
        // Require a live slot before showing even a cached frame.
        viewport = nil
    }

    private func fail(_ reason: String) {
        guard !failed else { return }
        failed = true
        park()
        log.error("\(reason, privacy: .public)")
    }
}
