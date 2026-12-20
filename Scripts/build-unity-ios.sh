#!/bin/bash
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
unity_project="$repo/UnityVehicle"
unity_version="$(awk '$1 == "m_EditorVersion:" {print $2}' "$unity_project/ProjectSettings/ProjectVersion.txt")"
editor="${UNITY_EDITOR:-/Applications/Unity/Hub/Editor/$unity_version/Unity.app/Contents/MacOS/Unity}"
[[ -x "$editor" ]] || {
    echo "Unity $unity_version Editor and iOS Build Support are required. Set UNITY_EDITOR to the installed executable." >&2
    exit 2
}
output="${UNITY_BUILD_DIR:-$repo/.unity-build}"
mkdir -p "$output"
output="$(cd "$output" && pwd)"
# A fresh staging directory avoids mixing framework binaries with an older Data export.
stage="$(mktemp -d "$output/ios.XXXXXX")"
export_dir="$stage/export"
products="$stage/frameworks"
configuration="${CONFIGURATION:-Debug}"

python3 "$repo/Scripts/prepare-unity-vehicle.py" "$repo/BetterBlue/Resources/vehicle-model.glb" "$stage/vehicle.glb"
printf 'Unity %s\n' "$unity_version"
xcodebuild -version
xcodebuild -version -sdk iphoneos SDKVersion
"$editor" -batchmode -quit -nographics -buildTarget iOS -projectPath "$unity_project" \
    -executeMethod K5Garage.Editor.VehicleIOSBuild.Export \
    -vehicleExportPath "$export_dir" -vehicleModelPath "$stage/vehicle.glb" \
    -logFile "$stage/Unity.log" || { tail -60 "$stage/Unity.log"; exit 1; }
if /usr/bin/grep -F "Failed to import Assets/Generated/vehicle.glb" "$stage/Unity.log"; then
    echo "error: glTFast reported a vehicle import failure. Check vehicle.glb.meta reportItems." >&2
    exit 1
fi
if /usr/bin/grep -F "Shader error in 'K5Garage/Vehicle " "$stage/Unity.log"; then
    echo "error: A vehicle shader failed to compile. See $stage/Unity.log." >&2
    exit 1
fi

if [[ -f "$unity_project/Packages/packages-lock.json" ]]; then
    cp "$unity_project/Packages/packages-lock.json" "$stage/Unity-packages-lock.json"
fi

xcodebuild -project "$export_dir/Unity-iPhone.xcodeproj" -target UnityFramework \
    -sdk iphoneos -configuration Release ARCHS=arm64 ONLY_ACTIVE_ARCH=NO \
    SYMROOT="$stage/unity-products" OBJROOT="$stage/unity-objects" \
    CONFIGURATION_BUILD_DIR="$products" CODE_SIGNING_ALLOWED=NO \
    >"$stage/UnityFramework-xcodebuild.log" 2>&1 || { tail -80 "$stage/UnityFramework-xcodebuild.log"; exit 1; }

test -f "$products/UnityFramework.framework/UnityFramework"
test -d "$products/UnityFramework.framework/Data"
/usr/bin/otool -L "$products/UnityFramework.framework/UnityFramework" >"$stage/UnityFramework-dependencies.txt"

# Publish the last successful Unity export for normal iPhone builds.
runtime="$unity_project/Runtime/UnityFramework.framework"
mkdir -p "$runtime"
/usr/bin/rsync -a --delete "$products/UnityFramework.framework/" "$runtime/"
echo 'K5_EXCLUDED_SCENE[sdk=iphoneos*] =' > "$unity_project/Runtime/Scene.xcconfig"
workspace="$stage/BetterBlueUnity.xcworkspace"
mkdir -p "$workspace"
python3 - "$workspace" "$repo/BetterBlue.xcodeproj" "$export_dir/Unity-iPhone.xcodeproj" <<'PY'
from pathlib import Path
import sys
import xml.etree.ElementTree as xml
workspace, *projects = sys.argv[1:]
root = xml.Element('Workspace', version='1.0')
for project in projects:
    xml.SubElement(root, 'FileRef', location=f'absolute:{project}')
xml.ElementTree(root).write(Path(workspace) / 'contents.xcworkspacedata', encoding='UTF-8', xml_declaration=True)
PY

xcodebuild -workspace "$workspace" -scheme BetterBlue -configuration "$configuration" \
    -destination "${IOS_DESTINATION:-generic/platform=iOS}" -derivedDataPath "$stage/native" \
    -allowProvisioningUpdates \
    build >"$stage/BetterBlue-xcodebuild.log" 2>&1 || { tail -80 "$stage/BetterBlue-xcodebuild.log"; exit 1; }
app="$stage/native/Build/Products/$configuration-iphoneos/BetterBlue.app"

test -d "$app/Frameworks/UnityFramework.framework/Data"
/usr/bin/codesign --verify --deep --strict "$app"
printf 'Signed app: %s\nWorkspace: %s\n' "$app" "$workspace"
