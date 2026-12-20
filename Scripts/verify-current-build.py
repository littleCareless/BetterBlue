"""Verify a successful local Debug build against the selected workspace and build start marker."""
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
parser.add_argument("--derived-data", type=Path, help="Isolated xcodebuild -derivedDataPath")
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
derived = Path.home() / "Library/Developer/Xcode/DerivedData"
candidates = ([args.derived_data.absolute() / "info.plist"] if args.derived_data else derived.glob("BetterBlue-*/info.plist"))
matches = [p.parent for p in candidates
           if plistlib.loads(p.read_bytes()).get("WorkspacePath") == str(root / "BetterBlue.xcodeproj")]
require(len(matches) == 1, f"Expected one DerivedData directory, found {matches}")
build = matches[0] / "Build"
app = build / "Products/Debug-iphoneos/BetterBlue.app"
require(str(app) in log, "Log does not identify this product")
for name in ("build-check", "build-device"):
    require(not (root / name).exists(), "Stale build location: " + name)

inputs = set()
for target, base, expected in [
    ("BetterBlueKit", kit / "Sources/BetterBlueKit", {"KiaAdditionalServices.swift", "KiaDiagnostic.swift", "KiaServiceQuery.swift", "KiaProfileBackup.swift"}),
    ("BetterBlue", root, {"AutoCareView.swift", "MoreView.swift", "VehicleMapSheet.swift"}),
]:
    files = list((build / "Intermediates.noindex").glob(
        f"{target}.build/Debug-iphoneos/{target}.build/Objects-normal/arm64/{target}.SwiftFileList"))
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
for path in [app / "BetterBlue", app / "BetterBlue.debug.dylib"]:
    require(path.stat().st_mtime_ns >= start, f"Old binary: {path}")
    print(hashlib.sha256(path.read_bytes()).hexdigest(), path)
unity = root / "UnityVehicle/Runtime/UnityFramework.framework/UnityFramework"
for path in (root / "UnityVehicle/Assets").rglob("*"):
    if path.is_file():
        require(path.stat().st_mtime_ns <= unity.stat().st_mtime_ns, f"Re-export Unity first: {path}")
require((app / "Frameworks/UnityFramework.framework/Data/globalgamemanagers").is_file(), "Missing Unity data")
cmd = ["python3", str(root / "Scripts/check-china-alignment.py"), str(app)]
if args.source_pins:
    cmd.extend(["--source-pins", str(args.source_pins)])
subprocess.run(cmd, check=True, cwd=root)
