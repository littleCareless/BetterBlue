#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
# Exercise the production policy independently of SwiftData and ActivityKit.
{
  echo 'import Foundation'
  sed -n '/^    enum Reason: String {/,/^    enum Configuration {/p' BetterBlue/Models/VehicleRefreshCoordinator.swift | sed '$d'
  cat <<'SWIFT'
let now = Date(timeIntervalSince1970: 10000)
typealias Policy = ChinaRefreshPolicy
for age in [-1.0, 0, 599, 600, 600.1] {
    precondition(Policy.stale(now.addingTimeInterval(-age), now: now) == (age > 600))
}
for reason in [Reason.coldLaunch, .foregroundResume, .homePageVisible, .manualRefresh,
               .remoteCommandCompleted, .networkRestored, .periodicRefresh, .vehicleChanged, .systemUpdate] {
    precondition(!Policy.allows(reason, active: false))
    precondition(Policy.allows(reason, active: true) == (reason == .manualRefresh))
}
print("China refresh policy passed")
SWIFT
} | xcrun swift -

bash Scripts/test-account-isolation.sh

# Catch accidental reintroduction of appearance-triggered cloud reads on the native pages.
python3 - <<'PY'
from pathlib import Path
import re

views = Path("BetterBlue/Views")
for page in ("AutoCareView", "SafetyScoreView", "KiaCpwWebView", "EngineReservationView",
             "ChinaTripView", "NoticeCenterView", "NotificationSettingsView"):
    source = (views / (page + ".swift")).read_text()
    manual = {"AutoCareView": 'Button("刷新诊断"', "SafetyScoreView": 'Button("刷新驾驶洞察"',
              "EngineReservationView": 'Button("刷新预约"', "ChinaTripView": "await reloadAll()"}
    assert manual.get(page, ".manualCloudRead(") in source and ".refreshable" in source, page
    for block in re.findall(r'\.onAppear\s*\{(.*?)\n        \}', source, re.S):
        assert "await load(" not in block and "await reloadAll(" not in block, page
    assert not re.search(r'\.task(?:\(id:[^)]*\))?\s*\{\s*await (load|reloadAll)\(', source), page

for page in ("ProfileView", "VehicleInfoView"):
    source = (views / (page + ".swift")).read_text()
    assert "cachedChinaProfile(for:" in source, page
    for task in re.findall(r'\.task\(id:[^)]*\) \{(.*?)\n +\}', source, re.S):
        assert "await " not in task, page

main = (views / "MainView.swift").read_text()
lifecycle = main.split(".onChange(of: scenePhase, initial: true)", 1)[1].split(".onReceive(", 1)[0]
assert "await " not in lifecycle and "weatherManager.refresh" not in lifecycle
assert "loadArtworkProfile" not in (views / "Components/Vehicle/VehicleArtwork.swift").read_text()
assert "registerChinaAPNs" not in Path("BetterBlue/BetterBlueApp.swift").read_text()
print("Manual cloud read entry points passed")

app = Path("BetterBlue/BetterBlueApp.swift").read_text()
garage = app.split("if BetterBlueApp.offlineReview {", 1)[1].split("#endif", 1)[0]
for needle in ("isStoredInMemoryOnly: true", "cloudKitDatabase: .none", "brand: .fake",
               "SimulatedK5.make(", "car.account = account", "return .ready(container)", "return .failed("):
    assert needle in garage, needle
for needle in ("createSharedModelContainer", "fetchVehicle", "await ", "initialize(", "ReservationAutoCheck"):
    assert needle not in garage, needle
for entry in (".onChange(of: reservationPhase", ".onOpenURL { url in", "private func runCommandWatcherSelfTest()"):
    block = app.split(entry, 1)[1].split("\n", 2)
    assert "guard !Self.offlineReview" in block[1], entry
root = app.split("private func rootView(", 1)[1].split("#else", 1)[0]
assert re.search(r'if Self\.offlineReview \{\s*MainView\(\)\s*\} else if', root)
for flag in ("-AutoOpenAddAccount", "-SeedFakeAccount", "-BLEKeyReadCheck"):
    assert f'if !BetterBlueApp.offlineReview, arguments.contains("{flag}")' in main, flag
addition = (views / "Components/AddAccountView.swift").read_text()
assert 'if !BetterBlueApp.offlineReview, ProcessInfo.processInfo.arguments.contains("-AutoOpenChinaLogin")' in addition
assert re.search(r'if !BetterBlueApp.offlineReview, selectedBrand != \.fake \{\s*chinaWebLoginSection', addition)
assert 'Label("体验模拟凯酷"' in addition and 'selectedBrand = .fake' in addition
local = addition.split('private func addFakeAccount()', 1)[1].split('private func saveAndFinish(', 1)[0]
assert 'SimulatedK5.createAccount(' in local and 'openNewSimulation?(target)' in local
for name in ('loadVehicles', 'initialize(', 'onLoginComplete', 'saveAndFinish', 'await ', 'makeChinaClient'):
    assert name not in local, name
assert r'.environment(\.openNewSimulation, beginSimulation)' in main
assert 'pendingSimulation?.resolve(accounts: accounts, vehicles: displayedVehicles)' in main
assert '.disabled(pendingSimulation != nil)' in main and 'selectedTab = .vehicle' in main
assert 'sheetPresentation.dismiss()' in main.split('private func beginSimulation', 1)[1].split('private func openVehicle', 1)[0]
print("PASS local demo route, selection and official login separation")
assert "guard !BetterBlueApp.offlineReview" in lifecycle
assert "guard !BetterBlueApp.offlineReview" in main.split("private func publishWidgets", 1)[1].split("}", 1)[0]
assert "guard !BetterBlueApp.offlineReview" in Path("BetterBlue/PhoneAppearanceSync.swift").read_text()
assert ".defaultAppStorage(AppPreferences.local)" in app
assert "VehicleRenderBridge.Place.migrateSelection(in: AppPreferences.local)" in Path(
    "BetterBlue/VehicleScene/Unity/UnityRuntimeManager.swift").read_text()
assert "!BBAccount.offlineReview && FileManager.default.ubiquityIdentityToken" in Path(
    "BetterBlue/Models/SharedModelContainer.swift").read_text()
mapping = (views / "VehicleMapSheet.swift").read_text()
assert mapping.index("else if BetterBlueApp.offlineReview") < mapping.index("VehiclePositionMap(vehicle:")
assert "guard canAct else" in mapping and ".disabled(!canAct)" in mapping
fuel = (views / "FuelDashboard.swift").read_text()
assert "guard !BetterBlueApp.offlineReview" in fuel.split("func locate()", 1)[1].split("}", 1)[0]
assert re.search(r"if BetterBlueApp.offlineReview \{.*?\} else \{\s+stationSection", fuel, re.S)
cards = (views / "Components/Vehicle/HomePageComponents.swift").read_text()
assert "guard !BetterBlueApp.offlineReview" in cards.split("private var coordinate:", 1)[1].split("}", 1)[0]
assert re.search(r"if !BetterBlueApp.offlineReview \{\s+Button \{ scannerPresented", cards)
intent = Path("Widget/VehicleAppIntents.swift").read_text()
for entry in ("struct StopLiveActivityIntent:", "struct K5WidgetRemoteIntent:", "private func sendNotification(", "public func refreshWidgets()"):
    assert "guard !BBAccount.offlineReview" in intent.split(entry, 1)[1].split("\n}", 1)[0], entry
inspection = (views / "K5InspectionView.swift").read_text()
for needle in ("URLSession", "fetchVehicle", ".refresh(", "submitExtra(", ".sendCommand(", ".offlinePages"):
    assert needle not in inspection, needle
print("Offline launch, widget isolation and read-only inspection entry points passed")

account = Path("BetterBlue/Models/Account.swift").read_text()
def member(name):
    return account.split("    func " + name + "(", 1)[1].split("\n    }", 1)[0]

start, send = member("startClimate"), member("sendCommand")
for method in (start, send):
    assert method.index("preflight: (@MainActor () throws -> Void)? = nil") < method.index("onReceipt:")
assert "preflight: preflight," in start
assert send.count("try Task.checkCancellation()") == 3
assert len(re.findall(r'try Task\.checkCancellation\(\)\s+try preflight\?\(\)', send)) == 3
assert "try await RemoteControlAuth.authorize(command.verificationAction)" in send
assert "if let onReceipt" in send and "trackCommand(" in send
assert "BetterBlueApp." not in account
assert "BBVehicle.BindingIdentity" in send and send.count("guard stillSelected()") >= 5
for name in ("updateCPWSettings", "saveChinaUserSetup", "setChinaEngineReservation",
             "cancelChinaEngineReservation", "applyChinaAction", "lowBeamAndHorn"):
    body = member(name)
    assert body.index("guard canUseChinaServices") < body.index("RemoteControlAuth.authorize("), name
print("China client guards and per-command preflight checks passed")
PY
