#!/bin/bash
# Run the phone's authorization gate against local substitutes. No vehicle or biometric calls.
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
python3 - "$work/check.swift" <<'PY'
from pathlib import Path
import sys
source = Path("BetterBlue/Models/Account.swift").read_text()
for name, write in [
    ("applyChinaAction", "api.submitExtra("),
    ("sendCommand", "api.sendCommandWithOutcome("),
    ("lowBeamAndHorn", "api.hornAndLight("),
    ("setChinaEngineReservation", "api.setEngineReservation("),
    ("cancelChinaEngineReservation", "api.cancelEngineReservation("),
    ("updateCPWSettings", "api.updateCPWSettings("),
    ("saveChinaUserSetup", "api.saveCPWSetup("),
    ("requestSurroundViewCapture", "api.requestSurroundViewCapture("),
]:
    body = source.split("    func " + name + "(", 1)[1].split("\n    }", 1)[0]
    assert body.count("RemoteControlAuth.authorize(") == 1 and body.index("RemoteControlAuth.authorize(") < body.index(write), name
gate = source.split("@MainActor\nenum RemoteControlAuth", 1)[1].split("\nprivate extension VehicleCommand", 1)[0]
gate = gate.replace("#if os(iOS)", "").replace("#endif", "")
gate = gate.replace("Bundle.main.bundleURL.pathExtension", "Fixture.extensionName")
gate = gate.replace("guard isEnabled else { return }", "guard Fixture.enabled else { return }")
# Tri-state default: unset means enabled, explicit false is the only opt-out,
# and launch must not materialise the default into the shared defaults.
assert "UserDefaults.standard.object(forKey: key) as? Bool ?? true" in source
assert "static func publishCurrentPreference()" in source
app = Path("BetterBlue/BetterBlueApp.swift").read_text()
assert "RemoteControlAuth.publishCurrentPreference()" in app
security = Path("BetterBlue/Views/UserCenter/AccountSecurityView.swift").read_text()
assert "@AppStorage(RemoteControlAuth.key) private var biometricEnabled = true" in security
assert ".deviceOwnerAuthentication," in source and "deviceOwnerAuthenticationWithBiometrics" not in gate
gate = gate[:gate.index("    private static var sharedDefaults")] + gate[gate.index("    static func authenticate"):]
gate = gate.replace("sharedDefaults?.object(forKey: key) as? Bool", "Fixture.shared")
Path(sys.argv[1]).write_text("""import Foundation
@MainActor enum Fixture {
    static var enabled = true
    static var shared: Bool?
    static var extensionName = "app"
    static var available = true
    static var result = true
    static var failure: LAError?
    static var prompts = 0
}
enum LAError: Error {
    case userCancel, systemCancel, appCancel, notInteractive, biometryLockout, authenticationFailed
    var code: LAError { self }
}
@MainActor final class LAContext {
    enum Policy { case deviceOwnerAuthentication }
    var localizedFallbackTitle = ""
    var touchIDAuthenticationAllowableReuseDuration = 0
    func invalidate() {}
    func canEvaluatePolicy(_ policy: Policy, error: inout NSError?) -> Bool { Fixture.available }
    func evaluatePolicy(_ policy: Policy, localizedReason: String) async throws -> Bool {
        Fixture.prompts += 1
        if let failure = Fixture.failure { throw failure }
        return Fixture.result
    }
}
@MainActor enum RemoteControlAuth""" + gate)
PY
cat >>"$work/check.swift" <<'SWIFT'
@main struct Checks {
    @MainActor static func expect(_ allowed: Bool) async {
        do {
            try await RemoteControlAuth.authorize("测试")
            precondition(allowed)
        } catch { precondition(!allowed) }
    }
    @MainActor static func main() async {
        Fixture.enabled = false
        await expect(true)
        precondition(Fixture.prompts == 0)
        Fixture.enabled = true
        await expect(true)
        await expect(true)
        precondition(Fixture.prompts == 2)
        Fixture.available = false
        await expect(false)
        Fixture.available = true
        Fixture.result = false
        await expect(false)
        Fixture.result = true
        for error in [LAError.userCancel, .systemCancel, .appCancel, .notInteractive, .biometryLockout, .authenticationFailed] {
            Fixture.failure = error
            await expect(false)
        }
        Fixture.extensionName = "appex"
        await expect(false)
        Fixture.shared = true
        await expect(false)
        Fixture.shared = false
        await expect(true)
        print("Remote authorization: 8 write paths and 14 policy cases passed")
    }
}
SWIFT
xcrun swiftc -parse-as-library "$work/check.swift" -o "$work/check"
"$work/check"
