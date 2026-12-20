import json
import struct
from collections import Counter
from pathlib import Path

import numpy as np


def audit(path):
    raw = path.read_bytes()
    magic, version, length, size, kind = struct.unpack_from('<4sIII4s', raw)
    if (magic, version, length, kind) != (b'glTF', 2, len(raw), b'JSON') or raw[24 + size:28 + size] != b'BIN\x00':
        raise ValueError('Expected embedded GLB 2.0 buffers')
    document = json.loads(raw[20:20 + size])

    def read(index):
        accessor = document['accessors'][index]
        view = document['bufferViews'][accessor['bufferView']]
        if view['buffer'] != 0 or 'sparse' in accessor or accessor.get('normalized'):
            raise ValueError('Unsupported accessor layout')
        dtype = np.dtype({5126: '<f4', 5123: '<u2', 5125: '<u4', 5121: 'u1'}[accessor['componentType']])
        width = {'VEC3': 3, 'VEC2': 2, 'SCALAR': 1}[accessor['type']]
        stride = view.get('byteStride', width * dtype.itemsize)
        start = accessor.get('byteOffset', 0)
        count = accessor['count']
        if start + (count - 1) * stride + width * dtype.itemsize > view['byteLength']:
            raise ValueError('Accessor exceeds buffer view')
        offset = 28 + size + view.get('byteOffset', 0) + start
        return np.ndarray((count, width), dtype, raw, offset, (stride, dtype.itemsize))

    totals = Counter()
    issues = []
    for mesh in document['meshes']:
        for primitive in mesh['primitives']:
            if primitive.get('mode', 4) != 4:
                raise ValueError('Only triangle lists are supported')
            attributes = primitive['attributes']
            positions, normals, texture = [read(attributes[key]).astype(np.float64) for key in ('POSITION', 'NORMAL', 'TEXCOORD_0')]
            faces = read(primitive['indices']).reshape(-1, 3)
            if not all(np.isfinite(array).all() for array in (positions, normals, texture)):
                raise ValueError(f'Non-finite attribute in {mesh.get("name")}')
            triangles = positions[faces]
            cross = np.cross(triangles[:, 1] - triangles[:, 0], triangles[:, 2] - triangles[:, 0])
            uv = texture[faces]
            first = uv[:, 1] - uv[:, 0]
            second = uv[:, 2] - uv[:, 0]
            findings = {
                'zero_area': int(np.count_nonzero(np.all(cross == 0, axis=1))),
                'repeated_index_faces': len(faces) - len(np.unique(np.sort(faces, axis=1), axis=0)),
                'collapsed_uv': int(np.count_nonzero(first[:, 0] * second[:, 1] == first[:, 1] * second[:, 0])),
                'non_unit_normals': int(np.count_nonzero(abs(np.linalg.norm(normals, axis=1) - 1) > 0.01)),
            }
            totals.update(findings)
            totals.update(vertices=len(positions), triangles=len(faces), primitives=1)
            if any(findings.values()):
                issues.append(dict(mesh=mesh.get('name'), **findings))
    return dict(totals=totals, issues=issues)


if __name__ == '__main__':
    source = Path(__file__).resolve().parents[1] / 'BetterBlue/Resources/vehicle-model.glb'
    print(json.dumps(audit(source), indent=2))
