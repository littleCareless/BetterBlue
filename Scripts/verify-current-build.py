"""Check the sources, configuration and artifacts of a completed local iOS build."""
from pathlib import Path
import argparse
import hashlib
import plistlib
import shlex
import subprocess

root = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("start_marker", type=Path, help="File touched immediately before the build")
parser.add_argument("build_log", type=Path, help="Full xcodebuild output")
parser.add_argument("--source-pins", type=Path)
parser.add_argument("--configuration", choices=("Debug", "Release"), default="Debug")
parser.add_argument("--code-only", action="store_true",
                    help="Check an unsigned Release compile without asset catalogs. Never a distributable build.")
locations = parser.add_mutually_exclusive_group()
locations.add_argument("--derived-data", type=Path, help="Isolated xcodebuild -derivedDataPath")
locations.add_argument("--build-root", type=Path,
                       help="Build directory containing Products and Intermediates.noindex for -target")
args = parser.parse_args()
start = args.start_marker.stat().st_mtime_ns
log = args.build_log.read_text()

def require(condition, reason):
    if not condition:
        raise SystemExit("FAIL: " + reason)

kit = root / "BetterBlueKit"
require(kit.resolve() == kit, "Unexpected symlink for local package")
require(f"BetterBlueKit: {kit} @ local" in log and "** BUILD SUCCEEDED **" in log,
        "Missing local package resolution or successful build")
require(str(root.parent / "BetterBlueKit") + "/" not in log, "Sibling checkout referenced")
if args.build_root:
    build = args.build_root.absolute()
    settings = {line.strip() for line in log.splitlines()}
    for key, name in (("SYMROOT", "Products"), ("OBJROOT", "Intermediates.noindex")):
        require(f"{key} = {build / name}" in settings, f"Log does not match {key}")
else:
    derived = Path.home() / "Library/Developer/Xcode/DerivedData"
    candidates = ([args.derived_data.absolute() / "info.plist"] if args.derived_data else derived.glob("BetterBlue-*/info.plist"))
    matches = [p.parent for p in candidates
               if p.is_file() and plistlib.loads(p.read_bytes()).get("WorkspacePath") == str(root / "BetterBlue.xcodeproj")]
    require(len(matches) == 1, f"Expected one DerivedData directory, found {matches}")
    build = matches[0] / "Build"
variant = f"{args.configuration}-iphoneos"
app = build / "Products" / variant / "BetterBlue.app"
require(str(app) in log, "Log does not identify this product")
if args.code_only:
    require(args.configuration == "Release" and "CODE_SIGNING_ALLOWED = NO" in log,
            "Code-only verification requires an unsigned Release build")
    require("*.xcassets" in log and not (app / "Assets.car").exists(),
            "Expected an explicit build without asset catalogs")
    print("CODE ONLY: Release compile and link. No asset catalogs or distribution signature.")
else:
    require((app / "Assets.car").is_file(), "Missing app asset catalog")
if (app / "embedded.mobileprovision").is_file():
    # The extension chooses its storage based on its own entitlements. A
    # matching plist alone does not guarantee it can see the phone's data.
    routes = set()
    for bundle in (app, app / "PlugIns/WidgetExtension.appex"):
        info = plistlib.loads((bundle / "Info.plist").read_bytes())
        signature = plistlib.loads(subprocess.check_output(
            ["codesign", "-d", "--entitlements", "-", "--xml", str(bundle)], stderr=subprocess.DEVNULL))
        group = info.get("BBAppGroupIdentifier")
        keychain = info.get("BBWidgetKeychainGroup")
        if group and group in signature.get("com.apple.security.application-groups", []):
            routes.add(("App Group", group))
        else:
            require(keychain and keychain in signature.get("keychain-access-groups", []),
                    f"No authorized widget data store: {bundle.name}")
            routes.add(("Keychain", keychain))
    require(len(routes) == 1, "App and widget use different data stores")
    print("PASS signed widget data access via", routes.pop()[0])
for name in ("build-check", "build-device"):
    require(not (root / name).exists(), "Stale build location: " + name)

inputs = set()
for target, base, expected in [
    ("BetterBlueKit", kit / "Sources/BetterBlueKit", {
        "KiaAdditionalServices.swift", "KiaDiagnostic.swift", "KiaServiceQuery.swift", "KiaProfileBackup.swift",
        "K5Inspection.swift", "K5InspectionCatalog.swift", "K5ClimateHistory.swift", "K5InspectionQuality.swift",
        "KiaBodyStatus.swift"
    }),
    ("BetterBlue", root, {"AutoCareView.swift", "MoreView.swift", "VehicleMapSheet.swift", "K5InspectionView.swift"}),
]:
    files = list((build / "Intermediates.noindex").glob(
        f"{target}.build/{variant}/{target}.build/Objects-normal/arm64/{target}.SwiftFileList"))
    require(len(files) == 1, "No unique Swift input list for " + target)
    paths = [Path(s).resolve() for s in shlex.split(files[0].read_text())]
    sources = [p for p in paths if build.resolve() not in p.parents]
    require(all(base in p.parents for p in sources), "Foreign source in " + target)
    require(expected <= {p.name for p in sources}, "Missing current sources in " + target)
    inputs.update(sources)
    print(target, len(sources), "Swift inputs from", base)
inputs.update([root / "BetterBlue.xcodeproj/project.pbxproj", kit / "Package.swift", root / "BetterBlue/Info.plist"])
for path in inputs:
    require(path.stat().st_mtime_ns <= start, f"Changed since build started: {path}")
main = app / "BetterBlue"
require(main.is_file(), "Missing app executable")
# A scheme can link a debug stub, whereas a target build can link Swift
# directly into the executable. Check the actual Mach-O dependencies.
loads = subprocess.check_output(["/usr/bin/otool", "-L", str(main)], text=True)
debug = app / "BetterBlue.debug.dylib"
needs_debug = any(line.strip().split(" (", 1)[0].endswith("/" + debug.name)
                  for line in loads.splitlines()[1:])
require(needs_debug == debug.is_file(), "Missing or stale debug library in the built app")
require(args.configuration == "Debug" or not needs_debug, "Release links the debug library")
test_flags = (
    "-OfflineK5Review", "-TestCommandWatcher", "-TestBackgroundReceipt", "-TestReservationReceipt",
    "-AutoOpenAddAccount", "-AutoOpenChinaLogin", "-SeedFakeAccount", "-SkipNotificationPrompt",
    "-OpenPage", "-TopConsole", "-CheckK5Inspection", "-CheckClimateScenes", "-VehicleImageCheck",
    "-BLEKeyReadCheck", "k5-phase-a-read", "k5-nccw-native-check", "-VehicleRenderMetrics",
)
found_flags = set()
for path in ([main, debug] if needs_debug else [main]):
    require(path.stat().st_mtime_ns >= start, f"Old binary: {path}")
    binary = path.read_bytes()
    found_flags.update(flag for flag in test_flags if flag.encode() in binary)
    print(hashlib.sha256(binary).hexdigest(), path)
if args.configuration == "Release":
    watch, = (app / "Watch").glob("*.app")
    widget, = (app / "PlugIns").glob("*.appex")
    complication, = (watch / "PlugIns").glob("*.appex")
    for bundle in (app, widget, watch, complication):
        info = plistlib.loads((bundle / "Info.plist").read_bytes())
        require(info["CFBundleName"] == info["CFBundleDisplayName"] == "驰弦", f"Unexpected name: {bundle}")
        if bundle != app:
            executable = (bundle / info["CFBundleExecutable"]).read_bytes()
            found_flags.update(flag for flag in test_flags if flag.encode() in executable)
    require(not found_flags, f"Test arguments found in Release: {sorted(found_flags)}")
    print("PASS Release name and test argument exclusions in all four targets")
else:
    require("-OfflineK5Review" in found_flags, "Debug app lacks the offline garage launch argument")
    print("PASS Debug contains the offline garage launch argument")
unity = root / "UnityVehicle/Runtime/UnityFramework.framework/UnityFramework"
for path in (root / "UnityVehicle/Assets").rglob("*"):
    if path.is_file():
        require(path.stat().st_mtime_ns <= unity.stat().st_mtime_ns, f"Re-export Unity first: {path}")
require((app / "Frameworks/UnityFramework.framework/Data/globalgamemanagers").is_file(), "Missing Unity data")
cmd = ["python3", str(root / "Scripts/check-china-alignment.py"), str(app)]
if args.source_pins:
    cmd.extend(["--source-pins", str(args.source_pins)])
subprocess.run(cmd, check=True, cwd=root)
