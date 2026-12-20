#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if grep -REn --include='*.swift' 'import (SceneKit|VehicleRenderer)|use(Filament|UnityVehicle)Renderer|VehicleSceneView(Filament|SceneKit)|VehicleAppearanceMenu' BetterBlue; then
    echo "Unexpected renderer or home appearance menu" >&2
    exit 1
fi
grep -q 'Embed Unity vehicle scene' BetterBlue.xcodeproj/project.pbxproj
grep -q 'relativePath = BetterBlueKit;' BetterBlue.xcodeproj/project.pbxproj
if grep -Eq 'VehicleThumbnail|delayedFallback|fallbackStage' BetterBlue/Views/Components/Vehicle/HomePageComponents.swift; then
    echo "Home must use only the Unity vehicle scene" >&2
    exit 1
fi
grep -q 'anchorPreference(key: UnityVehicleSlot.self' BetterBlue/Views/Components/Vehicle/HomePageComponents.swift
if [[ $# -gt 0 ]]; then
    app="$1"
    framework="$app/Frameworks/UnityFramework.framework"
    test -f "$framework/Data/globalgamemanagers"
    codesign --verify --deep --strict "$app"
    python3 Scripts/verify-unity-dependencies.py "$app"
    assets="$(xcrun assetutil --info "$app/Assets.car")"
    for image in dl3c_ABP car_sedan car_suv car_mpv; do
        grep -q "\"$image\"" <<< "$assets"
    done
    if find UnityVehicle/Assets/Scripts UnityVehicle/Assets/Editor BetterBlue/Resources/vehicle-model.glb -type f -newer UnityVehicle/Runtime/UnityFramework.framework/UnityFramework -print -quit | grep -q .; then
        echo 'Unity sources are newer than the local export. Run bash Scripts/build-unity-ios.sh.' >&2
        exit 1
    fi
fi
bash Scripts/test-unity-lifecycle.sh
