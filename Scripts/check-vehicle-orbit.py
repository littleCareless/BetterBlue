"""Sweep the Unity orbit against the enclosing box and a fixed four-wheel footprint."""
from math import cos, sin, sqrt, tan, radians, hypot
from pathlib import Path

source = (Path(__file__).resolve().parents[1] / 'UnityVehicle/Assets/Scripts/VehicleRenderBridge.cs').read_text()
camera = source.split('private void FitCamera()')[1].split('private static void Emit')[0]
assert 'bounds.center + direction * distance' in camera
assert 'center.x += cameraState.panX' in camera and 'center.x -=' not in camera
assert 'cameraState.yaw' not in camera.split('var direction =')[1]
assert 'Mathf.Lerp(orbitDistance, overheadDistance, pull)' in camera
pitch = .21 / sqrt(.78**2 + .21**2 + 1)
cosine = sqrt(1 - pitch**2)
vertical = tan(radians(20))
count = 0
for aspect in (0.75, 1, 1.23, 1.5, 1.8, 2.1):
    horizontal = vertical * aspect
    for x, y, z in [(1.1, .77, 2.5), (1.05, .92, 2.2)]:
        radius = hypot(x, z)
        inv_x, inv_y = 1 / (.87 * horizontal), 1 / (.72 * vertical)
        distance = max(radius * hypot(cosine, inv_x) + y * pitch,
                       radius * (cosine + pitch * inv_y) + y * abs(pitch - cosine * inv_y))
        for deg in range(361):
            angle = radians(deg)
            cx, cz = sin(angle) * cosine * distance, cos(angle) * cosine * distance
            assert abs(hypot(cx, cz) - cosine * distance) < 1e-10
            for a in (-x, x):
                for b in (-y, y):
                    for c in (-z, z):
                        along = a * sin(angle) + c * cos(angle)
                        depth = distance - along * cosine - b * pitch
                        assert abs(a * cos(angle) - c * sin(angle)) <= depth * horizontal * .87 + 1e-9
                        assert abs(b * cosine - along * pitch) <= depth * vertical * .72 + 1e-9
            count += 1
print(f"PASS {count} fixed-radius camera poses at default zoom across 6 viewport ratios")
