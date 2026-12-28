#!/bin/bash
# After a BetterBlueKit debug test build, exercise the same SwiftData model
# and fake provider as the app. Keep the test process offline even if a
# future test accidentally instantiates a production client.
set -euo pipefail
cd "$(dirname "$0")/.."
test -x /usr/bin/sandbox-exec || { echo 'Missing macOS sandbox-exec. No tests started.' >&2; exit 1; }
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
objects=BetterBlueKit/.build/debug/BetterBlueKit.build
test -d "$objects" || { echo 'Run bash Scripts/test-k5-kit-offline.sh first.' >&2; exit 1; }
{
    # Keep the actual status merge. The UI waiter is the only omitted side effect.
    sed '/^    \/\/ Simple actor to manage wake-up continuations/,$d; s/^import BetterBlueKit$/@testable import BetterBlueKit/; /^        wakeUpStatusWaiters()$/d' BetterBlue/Models/Vehicle.swift
    echo '}'
    sed -n '/^extension BBVehicle {/,/^private struct VehicleRow: View/{ /^private struct VehicleRow: View/d; p; }' BetterBlue/Views/FakeVehicleListView.swift
    sed -n '/^private extension BBVehicle {/,/^}/p; /^private struct SimulationFlag</,/^#Preview/{ /^#Preview/d; p; }' BetterBlue/Views/FakeVehicleSetupView.swift
    echo 'extension BBVehicle {'
    sed -n '/    func toVehicle()/,$p' BetterBlue/Utility/VehicleUtility.swift
    # Same action groups, profile checks and widget projection as on the phone.
    echo '@MainActor enum AppPreferences { static let local = UserDefaults.standard }'
    sed -n '/^struct GarageControl: /,/^}/p' Widget/VehicleWidgetIntent.swift
    sed -n '/^struct VehicleQuickCommand: /,/^}/p; /^enum QuickCommandSlots {/,/^}/p' BetterBlue/Views/Components/Vehicle/QuickCommandGrid.swift
    # Use the app's real inverse relationships and scene save/select/delete code.
    echo '@MainActor'
    sed -n '/^enum ClimatePresetEdit {/,/^}/p' BetterBlue/Views/Components/ClimatePresetsSection.swift
    sed -n '/^private struct AuxiliaryBatterySnapshot {/,/^}/p' BetterBlue/Views/K5InspectionView.swift
    cat Scripts/Tests/K5Offline.swift
} > "$work/Check.swift"
# Whole-module optimization also checks isolation of the editor's rollback state.
xcrun swiftc -parse-as-library -swift-version 6 -O -whole-module-optimization -target "$(uname -m)-apple-macos14" \
    -I BetterBlueKit/.build/debug/Modules "$work/Check.swift" \
    BetterBlue/Models/ClimatePreset.swift BetterBlue/Utility/SwiftDataFakeVehicleProvider.swift \
    BetterBlue/Utility/TemperatureDisplay.swift \
    "$objects"/*.o -o "$work/check"
/usr/bin/sandbox-exec -p '(version 1) (allow default) (deny network-outbound (remote ip "*:*"))' \
    /usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin HOME="$HOME" USER="$USER" TMPDIR="$work/" "$work/check"
echo "PASS in-memory garage tests ran with outbound IP connections denied."
