#!/bin/bash
set -euo pipefail
name="${1:?Provide a unique round name}"
[[ "$name" =~ ^[a-zA-Z0-9_-]+$ ]] || exit 2
cd "$(dirname "$0")/.."
device="${K5_DEVICE_ID:?Set K5_DEVICE_ID to a paired device identifier}"
output="shots/automotive-reality/$name"
[[ ! -e "$output" ]] || { echo "Review directory already exists" >&2; exit 2; }
mkdir /tmp/k5-build.lock || exit 1
trap 'rmdir /tmp/k5-build.lock' EXIT
log=$(mktemp "/tmp/k5-scene-$name.XXXXXX")
echo "$log"
exec >>"$log" 2>&1
if [[ -n "${2:-}" ]]; then
    app="$2"
else
    bash Scripts/build-unity-ios.sh
    app=$(sed -n 's/^Signed app: //p' "$log" | tail -1)
fi
[[ -d "$app" && "$app" == *.app ]] || exit 1
bash Scripts/check-vehicle-home.sh "$app"
state=$(xcrun devicectl device info lockState --device "$device" --timeout 20)
[[ "$state" == *'passcodeRequired: false'* ]] || { echo 'DEVICE LOCKED'; exit 1; }
xcrun devicectl device install app --device "$device" --timeout 120 "$app"
uv run --with pillow python Scripts/review-vehicle.py "$device" "$output"
uv run --with pillow python Scripts/vehicle-contact-sheet.py "$output" "$output/matrix.png"
echo "DONE $(date)"
