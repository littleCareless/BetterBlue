import json
import struct
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path


def split_glb(data):
    magic, version, size, length, kind = struct.unpack_from('<4sIII4s', data)
    if (magic, version, size, kind) != (b'glTF', 2, len(data), b'JSON') or length % 4:
        raise ValueError('Invalid GLB header or alignment')
    return json.loads(data[20:20 + length]), data[20 + length:]


class VehicleImport(unittest.TestCase):
    def test_production_copy(self):
        root = Path(__file__).resolve().parents[2]
        source = root / 'BetterBlue/Resources/vehicle-model.glb'
        original = source.read_bytes()
        before, buffers = split_glb(original)
        with tempfile.TemporaryDirectory() as folder:
            target = Path(folder) / 'vehicle.glb'
            command = [sys.executable, root / 'Scripts/prepare-unity-vehicle.py', source, target]
            subprocess.run(command, check=True)
            result = target.read_bytes()
            subprocess.run(command, check=True)
            self.assertEqual(result, target.read_bytes())
        after, imported = split_glb(result)
        self.assertEqual(original, source.read_bytes())
        self.assertEqual(buffers, imported)
        for key in ('meshes', 'nodes', 'accessors', 'images', 'textures'):
            self.assertEqual(before[key], after[key])
        materials = {item['name']: item for item in after['materials']}
        coat = 'KHR_materials_clearcoat'
        self.assertEqual(after['extensionsUsed'].count(coat), 1)
        self.assertGreater(materials['primary']['extensions'][coat]['clearcoatFactor'], 0)
        for name in ('glass.0', 'glass.1'):
            self.assertEqual(materials[name]['alphaMode'], 'BLEND')
            base = materials[name]['pbrMetallicRoughness']
            self.assertNotIn('baseColorTexture', base)
            self.assertTrue(0 < base['baseColorFactor'][3] < 1)
