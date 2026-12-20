"""Check the two built-in Unity environments and an optional iOS export log."""
from pathlib import Path
import re
import sys

root = Path(__file__).resolve().parent.parent
assets = root / "UnityVehicle/Assets"
gallery = root / "BetterBlue/Assets.xcassets"
swift = (root / "BetterBlue/VehicleScene/Unity/VehicleRenderBridge.swift").read_text()
cases = re.search(r"enum Place:.*?\{\s*case ([^\n]+)", swift, re.S)[1]
assert cases.strip() == "studio, highlands"
assert not list(gallery.glob("place_*.imageset"))
assert not (assets / "Resources/Places").exists()
assert (assets / "Scripts/VehicleStudio.hlsl").is_file()
for name in ("VehicleTwilight.shader", "VehicleTwilightGround.shader"):
    shader = (assets / "Scripts" / name).read_text()
    assert "StudioWall(ray)" in shader and "PlaceColor(" not in shader
bridge = (assets / "Scripts/VehicleRenderBridge.cs").read_text()
assert 'id != "highlands"' in bridge and "LoadPlace" not in bridge
if len(sys.argv) > 1:
    log = Path(sys.argv[1]).read_text()
    assert not re.search(r"[km]b\s+[\d.]+% Assets/Resources/Places/", log)
    assert "Shader error" not in log
print("PASS studio and highlands only")
