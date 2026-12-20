import Foundation

@MainActor final class UIWindow {
    let bounds = CGRect(x: 0, y: 0, width: 375, height: 812)
}

struct VehicleCameraFraming: Equatable {
    var yaw: Float = 0
    var zoom: Double = 1.39
    var offset: CGPoint = .zero
    static let home = Self()
}

@MainActor final class UnityNativeHost {
    static var starts = 0
    static var paused = false
    static var allowPresentation = true
    static var latestRevision = 0
    static var latestPull: Double?
    static var daylight: Bool?
    static var lighting: VehicleRenderBridge.Message?
    static var presentations = 0
    static var hideCount = 0
    var isAvailable: Bool { true }

    func start(window: UIWindow) -> Bool {
        Self.starts += 1
        return true
    }
    func setPaused(_ value: Bool) { Self.paused = value }
    func send(_ wire: String) {
        let message = try? JSONDecoder().decode(VehicleRenderBridge.Message.self, from: Data(wire.utf8))
        if let revision = message?.revision { Self.latestRevision = revision }
        Self.latestPull = message?.pull
        Self.daylight = message?.daylight
        Self.lighting = message
    }
    func present(_ visible: Bool) -> Bool {
        if !visible { Self.hideCount += 1 } else { Self.presentations += 1 }
        return !visible || Self.allowPresentation
    }
    func unload() {}
}

@main struct RuntimeAcceptance {
    @MainActor static func main() async throws {
        let manager = UnityRuntimeManager.shared
        let window = UIWindow()
        let rect = CGRect(x: 10, y: 115, width: 355, height: 256)
        let scenario = CommandLine.arguments[1]

        func check(_ condition: Bool, _ detail: String, line: UInt = #line) {
            precondition(condition, "\(scenario): \(detail). failed=\(manager.failed) presenting=\(manager.presenting) paused=\(UnityNativeHost.paused)", line: line)
        }
        func show(_ frame: CGRect) {
            manager.update(window: window, rect: frame, visible: true, engineRunning: false)
        }
        func ack(_ revision: Int) {
            manager.receive("{\"version\":3,\"kind\":\"viewportRendered\",\"revision\":\(revision)}")
        }
        show(rect)
        if scenario != "missing-ready" {
            manager.receive(#"{"version":3,"kind":"ready"}"#)
            check(UnityNativeHost.latestRevision == 1, "send viewport after Ready")
        }
        switch scenario {
        case "mirror-state":
            ack(UnityNativeHost.latestRevision)
            let other = UIWindow()
            func sync(_ owner: UIWindow, _ pose: VehicleRenderBridge.MirrorState.Pose) {
                manager.update(window: window, rect: rect, visible: true, engineRunning: false,
                               mirrors: .init(owner: ObjectIdentifier(owner), pose: pose))
                check(UnityNativeHost.lighting?.mirrorPose == pose.rawValue, "mirror pose")
            }
            sync(window, .folded)
            check(UnityNativeHost.lighting?.resetMirrors == true, "initial pose")
            sync(window, .open)
            check(UnityNativeHost.lighting?.resetMirrors == false, "animate lock changes")
            sync(window, .folded)
            sync(window, .folded)
            sync(window, .open)
            sync(other, .unknown)
            check(UnityNativeHost.lighting?.resetMirrors == true, "no carryover between vehicles")
            sync(other, .folded)
            manager.update(window: window, rect: rect, visible: true, engineRunning: false, appActive: false)
            sync(other, .open)
            check(UnityNativeHost.lighting?.resetMirrors == true, "resume without replay")
        case "automatic-lights":
            ack(UnityNativeHost.latestRevision)
            for day in [true, false] {
                for weather in VehicleRenderBridge.Weather.allCases {
                    for running in [true, false] {
                        manager.update(window: window, rect: rect, visible: true, engineRunning: running,
                                       daylight: day, weather: weather)
                        let lights = UnityNativeHost.lighting
                        let clearVisibility = weather == .sunny || weather == .cloudy
                        check(lights?.runningLights == running, "DRL and tail follow engine")
                        check(lights?.headlamps == (running && !(day && clearVisibility)), "automatic low beam")
                        check(lights?.fogLights == (running && weather == .foggy), "fog lights")
                    }
                }
            }
            manager.update(window: window, rect: rect, visible: true, engineRunning: true, weather: .foggy)
            manager.detach(window: window)
            show(rect)
            ack(UnityNativeHost.latestRevision)
            check(UnityNativeHost.lighting?.runningLights == false && UnityNativeHost.lighting?.fogLights == false,
                  "returning with engine off clears previous lighting")
        case "thermal":
            var policy = RenderScheduler()
            check(policy.interval(interactive: true, animated: true) == 1, "interaction")
            check(policy.interval(interactive: false, animated: true) == 3, "precipitation")
            policy.thermalState = .serious
            check(policy.interval(interactive: true, animated: false) == 2, "serious")
            policy.thermalState = .critical
            check(policy.interval(interactive: true, animated: true) == 4, "critical")
            policy.thermalState = .nominal
            policy.lowPower = true
            check(policy.interval(interactive: false, animated: true) == 4, "low power")
            policy.lowPower = false
            check(policy.interval(interactive: true, animated: false) == 1, "recovery")
        case "missing-ready", "missing-frame":
            try await Task.sleep(for: .seconds(27))
            check(!manager.failed && !UnityNativeHost.paused, "late renderer can recover")
            if scenario == "missing-ready" { manager.receive(#"{"version":3,"kind":"ready"}"#) }
            ack(UnityNativeHost.latestRevision)
            check(manager.presenting, "late first frame presents")
        case "places":
            typealias Place = VehicleRenderBridge.Place
            let suite = "PlaceTest-" + UUID().uuidString
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            check(Place.allCases == [.studio, .highlands], "only two places")
            for (stored, expected) in [("removed", "studio"), ("highlands", "highlands"), ("studio", "studio")] {
                defaults.set(stored, forKey: Place.preferenceKey)
                Place.migrateSelection(in: defaults)
                check(defaults.string(forKey: Place.preferenceKey) == expected, "migrate obsolete settings only")
            }
            ack(1)
            for place in VehicleRenderBridge.Place.allCases.reversed() {
                manager.update(window: window, rect: rect, visible: true, engineRunning: false, place: place)
                check(UnityNativeHost.lighting?.place == place, "selection serialized")
                check(manager.presenting && UnityNativeHost.latestRevision == 1, "no camera refit")
            }
            manager.detach(window: window)
            manager.update(window: window, rect: rect, visible: true, engineRunning: false, place: .highlands)
            check(UnityNativeHost.latestRevision == 2 && !manager.presenting, "changed place requires fresh frame")
            ack(2)
            check(manager.presenting && UnityNativeHost.starts == 1, "same player")
        case "tab-return":
            ack(1)
            for _ in 0..<12 {
                manager.update(window: window, rect: nil, visible: false, engineRunning: false)
                manager.detach(window: window)
                check(UnityNativeHost.paused && !manager.presenting, "no offscreen rendering")
                show(rect)
                check(manager.presenting && UnityNativeHost.latestRevision == 1, "reuse without waiting for ack")
            }
            check(UnityNativeHost.starts == 1, "single player")
            manager.detach(window: window)
            manager.memoryWarning()
            show(rect)
            check(!manager.presenting && UnityNativeHost.latestRevision == 2, "trim requires fresh frame")
            ack(2)
            manager.detach(window: window)
            manager.update(window: window, rect: rect, visible: true, engineRunning: true)
            check(!manager.presenting && UnityNativeHost.latestRevision == 3, "no stale lamp state")
            ack(3)
            manager.detach(window: window)
            manager.update(window: window, rect: rect.offsetBy(dx: 0, dy: 20), visible: true, engineRunning: true)
            check(!manager.presenting && UnityNativeHost.latestRevision == 4, "resize needs fresh frame")
        case "detach-resume":
            let oldRevision = UnityNativeHost.latestRevision
            manager.detach(window: window)
            try await Task.sleep(for: .seconds(27))
            check(!manager.failed && !manager.presenting && UnityNativeHost.paused, "park cancels cold watchdog")
            show(rect)
            let newRevision = UnityNativeHost.latestRevision
            check(newRevision > oldRevision && !UnityNativeHost.paused, "reentry resumes with a new revision")
            ack(oldRevision)
            check(!manager.presenting, "stale acknowledgement ignored")
            ack(newRevision)
            check(manager.presenting && !manager.failed, "latest revision presents")
        case "success":
            ack(UnityNativeHost.latestRevision - 1)
            check(!manager.presenting, "stale acknowledgement ignored")
            ack(UnityNativeHost.latestRevision)
            try await Task.sleep(for: .seconds(27))
            check(manager.presenting && !manager.failed, "presenting cancels cold watchdog")
        case "warm-resize-timeout":
            let previous = UnityNativeHost.latestRevision
            ack(previous)
            check(manager.presenting, "initial presentation")
            show(rect.offsetBy(dx: 1, dy: 0))
            ack(previous)
            check(manager.presenting && !manager.failed && UnityNativeHost.hideCount == 0, "existing frame remains during resize")
            for adjustment in 2 ... 7 {
                try await Task.sleep(for: .seconds(1))
                if manager.failed { break }
                show(rect.offsetBy(dx: CGFloat(adjustment), dy: 0))
            }
            check(!manager.failed && manager.presenting && UnityNativeHost.hideCount == 0,
                  "slow resize keeps last frame")
            manager.update(window: window, rect: nil, visible: true, engineRunning: false)
            check(manager.presenting && !UnityNativeHost.paused, "transient missing slot keeps scene")
            ack(UnityNativeHost.latestRevision)
        case "overscroll":
            ack(UnityNativeHost.latestRevision)
            for day in [true, false] {
                for y in [-300, -500, -900, -480, -1200, 1100, 0] {
                    manager.update(window: window, rect: rect.offsetBy(dx: 0, dy: CGFloat(y)),
                                   visible: true, engineRunning: false, daylight: day)
                    ack(UnityNativeHost.latestRevision)
                    check(manager.presenting && !UnityNativeHost.paused, "scroll cannot park Unity")
                    check(UnityNativeHost.daylight == day && UnityNativeHost.hideCount == 0, "stable appearance")
                }
            }
            check(UnityNativeHost.presentations == 1, "one presentation across both edges")
        case "appearance":
            ack(UnityNativeHost.latestRevision)
            manager.setCamera(.home, pull: 0.56)
            for day in [true, false, true] {
                manager.update(window: window, rect: rect, visible: true, engineRunning: false, daylight: day)
                check(UnityNativeHost.daylight == day && UnityNativeHost.latestPull == 0.56, "appearance keeps pose")
            }
            show(rect.offsetBy(dx: 1, dy: 0))
            ack(UnityNativeHost.latestRevision)
            check(UnityNativeHost.presentations == 1 && UnityNativeHost.hideCount == 0, "no window cycling")
        case "gesture-reversal":
            ack(UnityNativeHost.latestRevision)
            for progress in [0.30, 0.82, 1.0, 0.55, 0.20, 0.0] {
                manager.setCamera(.home, pull: progress)
                check(UnityNativeHost.latestPull == progress, "exact gesture progress crosses bridge")
                check(manager.presenting && UnityNativeHost.hideCount == 0, "camera progress keeps current window")
            }
        case "presentation-fails":
            UnityNativeHost.allowPresentation = false
            ack(UnityNativeHost.latestRevision)
            check(manager.failed && !manager.presenting && UnityNativeHost.paused, "native presentation failure is reported")
        case "app-resign-resume":
            ack(UnityNativeHost.latestRevision)
            check(manager.presenting && UnityNativeHost.hideCount == 0, "initial presentation")
            // Trigger a pending viewport change right before resigning active.
            let pendingRevision = UnityNativeHost.latestRevision + 1
            show(rect.offsetBy(dx: 2, dy: 0))
            check(UnityNativeHost.latestRevision == pendingRevision, "revision bumped before resign")
            // Simulate swipe-up / App Switcher / background (appActive = false, still on vehicle tab).
            manager.update(window: window, rect: rect.offsetBy(dx: 2, dy: 0), visible: true, engineRunning: false, daylight: false, appActive: false)
            check(manager.presenting && !UnityNativeHost.paused && UnityNativeHost.hideCount == 0,
                  "resigning active keeps 3D frame presented without hiding or pausing via park")
            // Wait past the 5s warm timeout to confirm watchdog is suspended while inactive.
            try await Task.sleep(for: .seconds(6))
            check(!manager.failed && manager.presenting && UnityNativeHost.hideCount == 0,
                  "inactive app does not trigger warm watchdog timeout")
            // Return to active and verify Unity resumes cleanly without cycling window.
            manager.update(window: window, rect: rect.offsetBy(dx: 2, dy: 0), visible: true, engineRunning: false, daylight: false, appActive: true)
            ack(UnityNativeHost.latestRevision)
            check(!manager.failed && manager.presenting && UnityNativeHost.presentations == 1 && UnityNativeHost.hideCount == 0,
                  "returning active keeps single presentation")
            // A parked player cannot restart after unload.
            manager.update(window: window, rect: rect.offsetBy(dx: 2, dy: 0), visible: true, engineRunning: false, daylight: false, appActive: false)
            manager.memoryWarning()
            check(manager.presenting && !manager.failed, "memory warning preserves player")
            show(rect)
            check(manager.presenting && !UnityNativeHost.paused, "resume after memory warning")
        default:
            preconditionFailure(scenario)
        }
        check(UnityNativeHost.starts == 1, "one Unity runtime")
        print("PASS \(scenario)")
    }
}
