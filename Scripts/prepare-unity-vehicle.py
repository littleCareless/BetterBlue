"""Tune the Unity import copy only. Preserve binary buffers."""
import hashlib
import json
import struct
import sys
from pathlib import Path

source, destination = map(Path, sys.argv[1:])
if source.resolve() == destination.resolve():
    raise ValueError("Never overwrite the original GLB")
data = source.read_bytes()
magic, version, size, length, kind = struct.unpack_from("<4sIII4s", data)
if (magic, version, size, kind) != (b"glTF", 2, len(data), b"JSON"):
    raise ValueError("Expected a GLB 2.0 JSON chunk")
doc = json.loads(data[20:20+length])


def is_flat_glass(texture):
    if not texture:
        return False
    image = doc['images'][doc['textures'][texture['index']]['source']]
    if 'bufferView' not in image:
        return False
    view = doc['bufferViews'][image['bufferView']]
    offset = 28 + length + view.get('byteOffset', 0)
    digest = hashlib.sha256(data[offset:offset + view['byteLength']]).hexdigest()
    return digest == 'b2163ae459c98960fd0f364ddab1d8f964dc74fb3291f3f2e1d43596bad02716'


for material in doc["materials"]:
    name = material.get("name", "")
    pbr = material.setdefault("pbrMetallicRoughness", {})
    if name == "primary":
        pbr.update(metallicFactor=0.24, roughnessFactor=0.39)
        if pbr.get('baseColorFactor', [])[:3] == [0.8193024396896362] * 3:
            pbr['baseColorFactor'][:3] = [0.76, 0.79, 0.82]
        coat = 'KHR_materials_clearcoat'
        if coat not in doc.setdefault('extensionsUsed', []):
            doc['extensionsUsed'].append(coat)
        material.setdefault('extensions', {})[coat] = dict(clearcoatFactor=0.96, clearcoatRoughnessFactor=0.22)
    elif name in ("glass.0", "glass.1"):
        if is_flat_glass(pbr.get('baseColorTexture')):
            del pbr['baseColorTexture']
        pbr.update(baseColorFactor=[0.10, 0.15, 0.18, 0.49], metallicFactor=0, roughnessFactor=0.19)
    elif name == 'tembus_red.0':
        pbr.update(metallicFactor=0, roughnessFactor=0.21)
    elif name in ('back_chrome_light.0', 'light_pantulan.0'):
        pbr.update(metallicFactor=0.72, roughnessFactor=0.27)
    elif name in ('left_front_light', 'right_front_light'):
        pbr.update(metallicFactor=0.16, roughnessFactor=0.25)
    elif name in ('hub_rb.0', 'hub_rf.0'):
        pbr.update(metallicFactor=0.32, roughnessFactor=0.46)
    elif name == 'wheels.4':
        pbr.update(metallicFactor=0.74, roughnessFactor=0.44)
    elif name == 'wheels.6':
        pbr.update(metallicFactor=0.68, roughnessFactor=0.30)
    elif name == 'wheels.3':
        pbr.update(metallicFactor=0, roughnessFactor=0.83)
chunk = json.dumps(doc, separators=(",", ":")).encode()
chunk += b" " * (-len(chunk) % 4)
destination.write_bytes(struct.pack("<4sIII4s", magic, version, size + len(chunk) - length,
                                    len(chunk), kind) + chunk + data[20+length:])
