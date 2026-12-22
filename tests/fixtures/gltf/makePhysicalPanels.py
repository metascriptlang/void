"""Writes physicalPanels.gltf, which tests/integration/physicalMaterials.ms draws with Void and
tests/integration/web/physicalThree.html with three.js.

Five square panels at z = 0, one row for each material, each panel with one normal of its own: under
the sun's highlight, facing the camera, off the highlight, grazing, and turned from the sun. A normal
that does not turn leaves nothing to a pixel's neighbours, so a point reads the same a pixel away.
The node "backdrop" is two unlit halves behind them, for what is transparent, and "sun" the light.

Run: python tests/fixtures/gltf/makePhysicalPanels.py
"""

import base64
import json
import math
import os
import struct

HERE = os.path.dirname(os.path.abspath(__file__))
CENTRES = [-1.7, -0.85, 0.0, 0.85, 1.7]
HALF_WIDTH, HALF_HEIGHT = 0.4, 0.6
EYE = (0.0, 0.0, 3.0)
SUN = (0.4, 0.5, 0.77)
SUN_LUX = 2.0
BACKDROP_Z, BACKDROP_HALF = -2.0, 6.0
# The halves meet between pixels 195 and 196 of 320 under the checks' camera (60 degrees high), where
# two panels of "dispersion" send red, green and blue to different sides.
BACKDROP_EDGE = 36.0 * (EYE[2] - BACKDROP_Z) * math.tan(math.radians(30.0)) / 120.0


def unit(v):
    length = math.sqrt(sum(c * c for c in v))
    return tuple(c / length for c in v)


def dot(a, b):
    return sum(x * y for x, y in zip(a, b))


def cross(a, b):
    return (a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0])


def panel_normals():
    sun = unit(SUN)
    middle = []
    for x in CENTRES:
        toward = unit((EYE[0] - x, EYE[1], EYE[2]))
        middle.append(unit(tuple(a + b for a, b in zip(toward, sun))))
    turned = (-0.45, -0.35, 0.82)
    off = tuple(c + d for c, d in zip(middle[3], (0.22, -0.12, 0.0)))
    return [unit(turned), (0.0, 0.0, 1.0), middle[2], unit(off), unit((0.7, 0.3, 0.8))]


def turn_from_minus_z(direction):
    """The rotation that takes -Z to `direction`."""
    axis = cross((0.0, 0.0, -1.0), direction)
    w = 1.0 + dot((0.0, 0.0, -1.0), direction)
    length = math.sqrt(dot(axis, axis) + w * w)
    return [axis[0] / length, axis[1] / length, axis[2] / length, w / length]


def surface(base, metallic, roughness, extensions=None):
    material = {"pbrMetallicRoughness": {
        "baseColorFactor": [*base, 1.0], "metallicFactor": metallic, "roughnessFactor": roughness}}
    if extensions:
        material["extensions"] = {"KHR_materials_" + name: value for name, value in extensions.items()}
    return material


CLAY = (0.6, 0.3, 0.15)
MATERIALS = {
    "control": surface(CLAY, 0.0, 0.8),
    "metal": surface(CLAY, 1.0, 0.6),
    "clearcoat": surface(CLAY, 0.0, 0.7, {
        "clearcoat": {"clearcoatFactor": 0.9, "clearcoatRoughnessFactor": 0.4}}),
    "sheen": surface(CLAY, 0.0, 0.7, {
        "sheen": {"sheenColorFactor": [0.9, 0.5, 0.8], "sheenRoughnessFactor": 0.45}}),
    "specular": surface(CLAY, 0.0, 0.45, {
        "ior": {"ior": 1.9}, "specular": {"specularFactor": 0.8, "specularColorFactor": [1.0, 0.6, 0.3]}}),
    "iridescence": surface((0.2, 0.2, 0.25), 0.4, 0.45, {
        "iridescence": {"iridescenceFactor": 1.0, "iridescenceIor": 1.4, "iridescenceThicknessMaximum": 420.0}}),
    "anisotropy": surface(CLAY, 0.0, 0.35, {
        "anisotropy": {"anisotropyStrength": 0.7, "anisotropyRotation": 0.6}}),
    "transmission": surface((0.95, 0.9, 0.8), 0.0, 0.4, {
        "transmission": {"transmissionFactor": 0.9}, "ior": {"ior": 1.4},
        "volume": {"thicknessFactor": 0.6, "attenuationDistance": 0.8, "attenuationColor": [0.4, 0.8, 0.6]}}),
    "dispersion": surface((1.0, 1.0, 1.0), 0.0, 0.05, {
        "transmission": {"transmissionFactor": 1.0}, "volume": {"thicknessFactor": 5.0},
        "dispersion": {"dispersion": 20.0}}),
}
BACKDROP = [(0.9, 0.25, 0.1), (0.1, 0.4, 0.9)]


def build():
    data, views, accessors = b"", [], []

    def accessor(values, components, bounds=False):
        nonlocal data
        flat = [c for v in values for c in v] if components > 1 else values
        packed = struct.pack("<%d%s" % (len(flat), "f" if components > 1 else "H"), *flat)
        views.append({"buffer": 0, "byteOffset": len(data), "byteLength": len(packed)})
        data += packed + b"\0" * (-len(packed) % 4)
        made = {"bufferView": len(views) - 1, "componentType": 5126 if components > 1 else 5123,
                "count": len(values), "type": {1: "SCALAR", 3: "VEC3", 4: "VEC4"}[components]}
        if bounds:
            made["min"] = [min(v[i] for v in values) for i in range(3)]
            made["max"] = [max(v[i] for v in values) for i in range(3)]
        accessors.append(made)
        return len(accessors) - 1

    def quads(rectangles, z, normals, tangents=None):
        positions = [(x, y, z) for left, right, half in rectangles
                     for x, y in ((left, -half), (right, -half), (right, half), (left, half))]
        attributes = {"POSITION": accessor(positions, 3, True),
                      "NORMAL": accessor([n for n in normals for _ in range(4)], 3)}
        if tangents:
            attributes["TANGENT"] = accessor([(*t, 1.0) for t in tangents for _ in range(4)], 4)
        corners = [4 * i + k for i in range(len(rectangles)) for k in (0, 1, 2, 0, 2, 3)]
        return attributes, accessor(corners, 1)

    normals = panel_normals()
    tangents = [unit(tuple(a - b * n[0] for a, b in zip((1.0, 0.0, 0.0), n))) for n in normals]
    panels, corners = quads(
        [(x - HALF_WIDTH, x + HALF_WIDTH, HALF_HEIGHT) for x in CENTRES], 0.0, normals, tangents)
    materials = [{"name": name, **made} for name, made in MATERIALS.items()]
    meshes = [{"primitives": [{"attributes": panels, "indices": corners, "material": i}]}
              for i in range(len(MATERIALS))]
    halves = []
    for side, color in enumerate(BACKDROP):
        left, right = (-BACKDROP_HALF, BACKDROP_EDGE) if side == 0 else (BACKDROP_EDGE, BACKDROP_HALF)
        attributes, indices = quads([(left, right, BACKDROP_HALF)], BACKDROP_Z, [(0.0, 0.0, 1.0)])
        halves.append({"attributes": attributes, "indices": indices, "material": len(materials)})
        materials.append({"name": "backdrop%d" % side, "extensions": {"KHR_materials_unlit": {}},
                          "pbrMetallicRoughness": {"baseColorFactor": [*color, 1.0]}})
    meshes.append({"primitives": halves})
    nodes = [{"name": name, "mesh": i} for i, name in enumerate([*MATERIALS, "backdrop"])]
    nodes.append({"name": "sun", "rotation": turn_from_minus_z(unit(tuple(-c for c in SUN))),
                  "extensions": {"KHR_lights_punctual": {"light": 0}}})
    used = sorted({name for m in materials for name in m.get("extensions", {})} | {"KHR_lights_punctual"})
    return {
        "asset": {"version": "2.0", "generator": "makePhysicalPanels.py"}, "extensionsUsed": used,
        "extensions": {"KHR_lights_punctual": {"lights": [{"type": "directional", "intensity": SUN_LUX}]}},
        "scene": 0, "scenes": [{"nodes": list(range(len(nodes)))}], "nodes": nodes, "meshes": meshes,
        "materials": materials, "accessors": accessors, "bufferViews": views,
        "buffers": [{"byteLength": len(data),
                     "uri": "data:application/octet-stream;base64," + base64.b64encode(data).decode()}],
    }


if __name__ == "__main__":
    with open(os.path.join(HERE, "physicalPanels.gltf"), "w", newline="\n") as out:
        out.write(json.dumps(build(), separators=(",", ":")) + "\n")
