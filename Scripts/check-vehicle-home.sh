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
    echo "Home must not substitute a thumbnail or timed 2D preview while waiting for Unity" >&2
    exit 1
fi
grep -F -A1 'if modelDisplay == .image {' BetterBlue/Views/Components/Vehicle/HomePageComponents.swift | grep -Fq 'VehicleHeroArtwork()'
grep -Fq '.environment(\.vehicleModelDisplay, mode.display(unityAvailable: available, presenting: presenting))' BetterBlue/VehicleScene/Unity/VehicleUnityPresentation.swift
grep -q 'active: active && usable' BetterBlue/VehicleScene/Unity/VehicleUnityPresentation.swift
grep -Fq 'runtime.canRender(in: nativeWindowID)' BetterBlue/VehicleScene/Unity/VehicleUnityPresentation.swift
grep -Fq 'active: pendingSimulation == nil && selectedTab == .vehicle && !showingAddAccount && (accounts.isEmpty || showsVehicles)' BetterBlue/Views/MainView.swift
grep -q 'allowsUnity(launchSplashVisible: launchSplashVisible)' BetterBlue/VehicleScene/Unity/VehicleUnityPresentation.swift
grep -Fq '.environment(\.launchSplashVisible, coveringHome)' BetterBlue/BetterBlueApp.swift
grep -Fq '.allowsHitTesting(!coveringHome)' BetterBlue/BetterBlueApp.swift
grep -Fq '.accessibilityHidden(coveringHome)' BetterBlue/BetterBlueApp.swift
grep -Fq 'completionCriteria: .removed' BetterBlue/Views/Components/KiaSplashView.swift
grep -Fq 'unityWindow.windowLevel = window.windowLevel - 1' BetterBlue/VehicleScene/Unity/UnityNativeHost.mm
grep -q 'anchorPreference(key: UnityVehicleSlot.self' BetterBlue/Views/Components/Vehicle/HomePageComponents.swift
if [[ $# -gt 0 ]]; then
    app="$1"
    framework="$app/Frameworks/UnityFramework.framework"
    test -f "$framework/Data/globalgamemanagers"
    codesign --verify --deep --strict "$app"
    for bundle in "$app" "$app"/PlugIns/*.appex "$app"/Watch/*.app "$app"/Watch/*.app/PlugIns/*.appex; do
        for key in CFBundleDisplayName CFBundleName; do
            if [[ "$(plutil -extract "$key" raw "$bundle/Info.plist")" != "驰弦" ]]; then
                echo "Unexpected $key in $bundle" >&2
                exit 1
            fi
        done
    done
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
bash Scripts/test-vehicle-console.sh
bash Scripts/test-unity-lifecycle.sh
