import SwiftUI
import WatchConnectivity

struct PhoneAppearanceSync: ViewModifier {
    let mode: String
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        content
            .onChange(of: mode, initial: true) { _, _ in publish() }
            .onChange(of: scheme) { _, _ in publish() }
            .onChange(of: phase) { _, value in
                if value == .active { publish() }
            }
    }

    private func publish() {
        guard !BetterBlueApp.offlineReview else { return }
        WidgetVehicleSummary.publishTheme(mode)
        PhoneThemeSession.shared.publish(mode, dark: mode == "system" ? scheme == .dark : mode == "dark")
    }
}

@MainActor
private final class PhoneThemeSession: NSObject, WCSessionDelegate {
    static let shared = PhoneThemeSession()
    private var latest = [String: String]()

    func publish(_ mode: String, dark: Bool) {
        guard WCSession.isSupported() else { return }
        latest = ["profileAppearance": mode, "resolvedAppearance": dark ? "dark" : "light"]
        let session = WCSession.default
        if session.delegate == nil {
            session.delegate = self
            session.activate()
        } else {
            send()
        }
    }

    private func send() {
        let session = WCSession.default
        #if DEBUG
        if session.activationState == .activated, ProcessInfo.processInfo.arguments.contains("-CheckPairedWatch") {
            let info = ["paired": session.isPaired, "installed": session.isWatchAppInstalled,
                        "reachable": session.isReachable]
            try? JSONEncoder().encode(info).write(to: URL.documentsDirectory.appendingPathComponent("watch-check.json"), options: .atomic)
        }
        #endif
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled,
              !latest.isEmpty, session.applicationContext as? [String: String] != latest else { return }
        do { try session.updateApplicationContext(latest) }
        catch { print("Watch appearance sync failed: \(error.localizedDescription)") }
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState,
                             error: Error?) {
        if state == .activated { Task { @MainActor in self.send() } }
    }
    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in self.send() }
    }
    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
    nonisolated func sessionDidDeactivate(_ session: WCSession) { session.activate() }
}
