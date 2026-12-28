#!/bin/bash
# Exercise the app's actual preference routing in a temporary home. Contacting
# iCloud, reloading widgets, or inheriting a regular garage setting fails the test.
set -euo pipefail
cd "$(dirname "$0")/.."
test -x /usr/bin/sandbox-exec
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
objects=BetterBlueKit/.build/debug/BetterBlueKit.build
test -d "$objects" || { echo 'Run bash Scripts/test-k5-kit-offline.sh first.' >&2; exit 1; }
{
    sed -e '/^import WidgetKit$/d' \
        -e 's/^ *#if canImport(ActivityKit)/#if false/' \
        -e 's/^ *#if canImport(UserNotifications)/#if false/' \
        -e 's/NSUbiquitousKeyValueStore.default/forbiddenCloudStore/g' \
        BetterBlue/Utility/AppSettings.swift
    echo 'enum BBAccount {'
    sed -n '/^    static let offlineReview: Bool = {/,/^    }()/p' BetterBlue/Models/Account.swift
    echo '}'
    cat <<'SWIFT'
private var forbiddenCloudStore: NSUbiquitousKeyValueStore {
    fatalError("Attempted to access the cloud preference store")
}
enum AppIdentifiers {
    static let appGroup = "K5Garage.fixture." + UUID().uuidString
}
struct WidgetCenter: Sendable {
    static let shared = Self()
    func reloadAllTimelines() { fatalError("Attempted to publish offline settings") }
}
@main struct TestPreferences {
    @MainActor static func main() {
        precondition(BBAccount.offlineReview)
        let regular = UserDefaults.standard
        let widget = UserDefaults(suiteName: AppIdentifiers.appGroup)!
        let key = "widget.slot.1.visible"
        regular.set("dark", forKey: "profileAppearance")
        regular.set("old-plate", forKey: "plate")
        widget.set(true, forKey: key)
        widget.set(Temperature.Units.fahrenheit.rawValue, forKey: "TemperatureUnit")
        widget.set("previous-vehicle", forKey: "WatchComplicationVIN")
        let store = AppPreferences.local
        precondition(store !== regular && AppPreferences.widgetStore === store)
        precondition(store.object(forKey: "plate") == nil && store.object(forKey: "profileAppearance") == nil)
        precondition(store.string(forKey: "vehicleModelMode") == "3D")
        store.set("light", forKey: "profileAppearance")
        store.set("demo", forKey: "plate")
        AppPreferences.widgetStore.set(false, forKey: key)
        let settings = AppSettings.shared
        precondition(settings.preferredDistanceUnit == .kilometers && settings.preferredTemperatureUnit == .celsius)
        precondition(settings.watchComplicationSelection == nil && AppSettings.liveWatchComplicationSelection() == nil)
        settings.preferredTemperatureUnit = .fahrenheit
        settings.preferredTemperatureUnit = .celsius
        settings.preferredDistanceUnit = .miles
        settings.notificationsEnabled = true
        settings.liveActivitiesEnabled = true
        settings.watchComplicationSelection = "demo-car"
        settings.watchComplicationColor = .teal
        precondition(store.string(forKey: "TemperatureUnit") == Temperature.Units.celsius.rawValue)
        precondition(store.string(forKey: "DistanceUnit") == Distance.Units.miles.rawValue)
        precondition(widget.string(forKey: "TemperatureUnit") == Temperature.Units.fahrenheit.rawValue)
        precondition(widget.string(forKey: "WatchComplicationVIN") == "previous-vehicle")
        precondition(!widget.bool(forKey: "NotificationsEnabled") && !widget.bool(forKey: "LiveActivitiesEnabled"))
        precondition(regular.string(forKey: "profileAppearance") == "dark" && widget.bool(forKey: key))
        precondition(regular.string(forKey: "plate") == "old-plate" && !store.bool(forKey: key))
        print("PASS private preferences, launch arguments, units, theme, plate, no cloud or widget publication")
    }
}
SWIFT
} > "$work/Check.swift"
xcrun swiftc -parse-as-library -D DEBUG -swift-version 6 -target "$(uname -m)-apple-macos26" \
    -I BetterBlueKit/.build/debug/Modules "$work/Check.swift" "$objects"/*.o -o "$work/check"
/usr/bin/sandbox-exec -p '(version 1) (allow default) (deny network-outbound (remote ip "*:*"))' \
    /usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin HOME="$work" CFFIXED_USER_HOME="$work" \
    TMPDIR="$work/" "$work/check" -OfflineK5Review -vehicleModelMode 3D
