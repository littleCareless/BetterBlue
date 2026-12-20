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
PY
