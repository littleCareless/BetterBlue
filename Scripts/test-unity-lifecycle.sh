#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
work="$(mktemp -d)"
trap 'rm "$work/UnityRuntimeManager.swift" "$work/check" 2>/dev/null || true; rmdir "$work"' EXIT
sourceDir=BetterBlue/VehicleScene/Unity
sed '/^import UIKit$/d' "$sourceDir/UnityRuntimeManager.swift" > "$work/UnityRuntimeManager.swift"
xcrun swiftc -parse-as-library Scripts/Tests/UnityLifecycle.swift "$work/UnityRuntimeManager.swift" "$sourceDir/VehicleRenderBridge.swift" -o "$work/check"
pids=()
for scenario in places tab-return mirror-state automatic-lights thermal overscroll appearance gesture-reversal presentation-fails warm-resize-timeout missing-ready missing-frame detach-resume app-resign-resume success; do
  "$work/check" "$scenario" &
  pids+=("$!")
done
result=0
for pid in "${pids[@]}"; do wait "$pid" || result=1; done
exit "$result"
