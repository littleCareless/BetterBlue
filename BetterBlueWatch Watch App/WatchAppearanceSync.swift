import SwiftUI
import WatchConnectivity

struct WatchAppearanceSync: ViewModifier {
    @AppStorage("resolvedAppearance") private var resolved = "dark"
    @Environment(\.isLuminanceReduced) private var dimmed

    func body(content: Content) -> some View {
        let light = resolved == "light" && !dimmed
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(light ? Color.white : Color.black)
            .environment(\.colorScheme, light ? .light : .dark)
            .onAppear { WatchThemeSession.shared.start() }
    }
}

private final class WatchThemeSession: NSObject, WCSessionDelegate {
    static let shared = WatchThemeSession()

    func start() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        session.delegate = self
        session.activate()
    }

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState,
                 error: Error?) {
        if state == .activated { apply(session.receivedApplicationContext) }
    }

    func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) {
        apply(context)
    }

    private func apply(_ context: [String: Any]) {
        guard let mode = context["profileAppearance"] as? String,
              ["light", "dark", "system"].contains(mode),
              let value = context["resolvedAppearance"] as? String,
              ["light", "dark"].contains(value) else { return }
        DispatchQueue.main.async {
            UserDefaults.standard.set(mode, forKey: "profileAppearance")
            UserDefaults.standard.set(value, forKey: "resolvedAppearance")
        }
    }
}
