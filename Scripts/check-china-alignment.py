"""Check compiled K5 actions, ATS coverage and viewer schemes without sending commands."""
from pathlib import Path
import argparse
import base64
import hashlib
import json
import plistlib

parser = argparse.ArgumentParser()
parser.add_argument("app", type=Path)
parser.add_argument("--source-pins", type=Path)
args = parser.parse_args()
app = args.app
widget = app / "PlugIns/WidgetExtension.appex"

def metadata(bundle):
    return json.loads((bundle / "Metadata.appintents/extract.actionsdata").read_text())

def info(bundle):
    return plistlib.loads((bundle / "Info.plist").read_bytes())

main = metadata(app)
extension = metadata(widget)
names = ["EngineStart", "ClimateStart", "DoorLock", "DoorUnLock", "LightAndHorn", "Light", "LightAndHornLowBeam"]
shortcuts = {entry["actionIdentifier"] for entry in main["autoShortcuts"]}
source = (Path(__file__).resolve().parents[1] / "Widget/VehicleAppIntents.swift").read_text()
for name in names:
    key = "K5" + name + "Intent"
    assert key in shortcuts, key
    action = main["actions"][key]
    assert [p["name"] for p in action["parameters"]] == ["message", "subMessage"], key
    assert action["authenticationPolicy"] == 2, key
    block = source.split("struct " + key + ":", 1)[1].split("\n}", 1)[0]
    assert 0 < block.index("requestConfirmation(actionName: .run") < block.index(".submit("), key
for key in ("VehicleWidgetIntent", "LockScreenConfiguration", "K5WidgetRemoteIntent"):
    assert key in extension["actions"], key
assert extension["actions"]["K5WidgetRemoteIntent"]["authenticationPolicy"] == 2
schemes = {s for item in info(app)["CFBundleURLTypes"] if item["CFBundleTypeRole"] == "Viewer"
           for s in item["CFBundleURLSchemes"]}
assert {"kia-china", "ccspsharek", "wxb158bd581363c75f", "ccspshareh", "blink-china"} <= schemes
for prefix in ("kd923042601.", "kd923042603."):
    assert any(s.startswith(prefix) for s in schemes)
pins = info(app)["NSAppTransportSecurity"]["NSPinnedDomains"]
assert set(pins) == {"prd.cn-ccapi.kia.com", "nccw.hyundaibluelink.com.cn", "oaas-k.hmgmobility.com.cn",
                     "uars-k.hmgmobility.com.cn", "api-ccs-map-stg.apolloxcloud.com"}
watch, = (app / "Watch").glob("*.app")
complication, = (watch / "PlugIns").glob("*.appex")
for bundle in (widget, watch, complication):
    assert info(bundle)["NSAppTransportSecurity"]["NSPinnedDomains"] == pins, bundle
if args.source_pins:
    original = plistlib.loads(args.source_pins.read_bytes())
    assert len(original) == 15
    for policy in pins.values():
        for identities in policy.values():
            for identity in identities:
                digest = identity["SPKI-SHA256-BASE64"]
                assert digest in original.values()
                data = base64.b64decode(digest, validate=True)
                assert len(data) == 32 and data != hashlib.sha256(b"").digest()
print("PASS: 7 Siri actions, 2 configurations, lock screen intent, viewer schemes, 5 ATS hosts across 4 targets")
