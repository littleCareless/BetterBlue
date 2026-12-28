#!/bin/bash
# Xcode 26 on macOS. Build the local package, then run only reviewed suites.
# A fixture mistake must never fall through to a live network connection.
set -euo pipefail
cd "$(dirname "$0")/../BetterBlueKit"

test -x /usr/bin/sandbox-exec || { echo 'Missing macOS sandbox-exec. No tests started.' >&2; exit 1; }
swiftc_path="$(xcrun --find swiftc)"
runner="$(dirname "$swiftc_path")/../libexec/swift/pm/swiftpm-testing-helper"
xctest_path="$(xcrun --find xctest)"
developer="$(xcrun --sdk macosx --show-sdk-platform-path)/Developer"
test -x "$runner" || { echo 'Missing Swift Testing helper. No tests started.' >&2; exit 1; }

# SwiftPM builds its manifest in its own sandbox. The two test executables
# run separately with the network rule. Keep the normal macOS home for the
# randomly named Keychain fixture. Replacing HOME can trigger a setup prompt.
swift build --build-tests -j 2 --disable-automatic-resolution
bundle="$(swift build --show-bin-path --disable-automatic-resolution)/BetterBlueKitPackageTests.xctest"
executable="$bundle/Contents/MacOS/BetterBlueKitPackageTests"
test -f "$executable"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
profile='(version 1) (allow default) (deny network-outbound (remote ip "*:*"))'

run_without_ip() {
    local scratch
    scratch="$(mktemp -d "$work/run.XXXXXXXX")"
    /usr/bin/sandbox-exec -p "$profile" /usr/bin/env -i \
        PATH=/usr/bin:/bin:/usr/sbin:/sbin HOME="$HOME" USER="$USER" TMPDIR="$scratch/" \
        DYLD_LIBRARY_PATH="$developer/usr/lib" \
        DYLD_FRAMEWORK_PATH="$developer/Library/Frameworks:$developer/Library/PrivateFrameworks" \
        "$@"
}

xctest_suites=(
    K5InspectionTests K5InspectionQualityTests K5DesktopReportTests K5TemperatureSourceTests
    KiaBLEKeysTests KiaChinaProfileTests KiaChinaTripTests KiaMyPageTests
    KiaPageDetailsTests KiaResponseFieldsTests KiaUserCenterTests KiaVehicleReadingTests
)
swift_suites=(
    APIClientBaseRedactionTests APIClientRedactionTests BetterBlueKitVersionTests CCSPResponseErrorTests
    ChinaDisplayTimeTests CoreEnumsTests Kia506Tests KiaAPIClientTests KiaAdditionalServicesTests
    KiaCPWSettingsTests KiaCabinTests KiaChinaRefreshTests KiaInstantClimateTests KiaJSONFormatTests
    KiaVehicleProfileCacheTests MeasurementsTests UtilityFunctionTests VehiclePresenceTests
    VehicleStatusTests VehicleTests WatchCommandJournalTests
)
classes="$(printf 'BetterBlueKitTests.%s,' "${xctest_suites[@]}")"
filter="$(IFS='|'; echo "${swift_suites[*]}")"
if ! run_without_ip "$xctest_path" -XCTest "${classes%,}" "$bundle" >"$work/xctest.log" 2>&1; then
    grep -E 'error:|failed|recorded an issue' "$work/xctest.log" | head -20 >&2 || true
    tail -40 "$work/xctest.log" >&2
    exit 1
fi
for suite in "${xctest_suites[@]}"; do
    grep -Fq "$suite" "$work/xctest.log" || { echo "Missing XCTest suite: $suite" >&2; exit 1; }
done
grep -E 'Executed [1-9][0-9]* tests, with 0 failures' "$work/xctest.log" | tail -1
if ! run_without_ip "$runner" --test-bundle-path "$executable" --testing-library swift-testing \
    --filter "$filter" >"$work/swift-testing.log" 2>&1; then
    grep -E 'error:|failed|recorded an issue' "$work/swift-testing.log" | head -20 >&2 || true
    tail -40 "$work/swift-testing.log" >&2
    exit 1
fi
grep -E "Test run with [1-9][0-9]* tests in ${#swift_suites[@]} suites passed" "$work/swift-testing.log"
echo "PASS K5 kit tests ran with outbound IP connections denied."
