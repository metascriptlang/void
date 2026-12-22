"""An unlit 2x2 quad drawing ../ktx2/gradientBc1.ktx2, as blockWall.gltf with the image beside it and
blockWall.glb with it inside. Run from this directory."""
import base64
import json
import struct

positions = struct.pack("<12f", -1, -1, 0, 1, -1, 0, 1, 1, 0, -1, 1, 0)
normals = struct.pack("<12f", *([0, 0, 1] * 4))
uvs = struct.pack("<8f", 0, 1, 1, 1, 1, 0, 0, 0)
indices = struct.pack("<6H", 0, 1, 2, 0, 2, 3)
geometry = positions + normals + uvs + indices
image = open("../ktx2/gradientBc1.ktx2", "rb").read()


def document(source, buffer, views):
    return {
        "asset": {"version": "2.0"}, "scene": 0, "scenes": [{"nodes": [0]}], "nodes": [{"mesh": 0}],
        "extensionsUsed": ["KHR_texture_basisu", "KHR_materials_unlit"], "extensionsRequired": ["KHR_texture_basisu"],
        "meshes": [{"primitives": [{"attributes": {"POSITION": 0, "NORMAL": 1, "TEXCOORD_0": 2}, "indices": 3, "material": 0}]}],
        "materials": [{"pbrMetallicRoughness": {"baseColorTexture": {"index": 0}}, "extensions": {"KHR_materials_unlit": {}}}],
        "textures": [{"extensions": {"KHR_texture_basisu": {"source": 0}}}], "images": [source], "buffers": [buffer],
        "bufferViews": [{"buffer": 0, "byteOffset": 0, "byteLength": 48}, {"buffer": 0, "byteOffset": 48, "byteLength": 48},
                        {"buffer": 0, "byteOffset": 96, "byteLength": 32}, {"buffer": 0, "byteOffset": 128, "byteLength": 12}] + views,
        "accessors": [{"bufferView": 0, "componentType": 5126, "count": 4, "type": "VEC3", "min": [-1, -1, 0], "max": [1, 1, 0]},
                      {"bufferView": 1, "componentType": 5126, "count": 4, "type": "VEC3"},
                      {"bufferView": 2, "componentType": 5126, "count": 4, "type": "VEC2"},
                      {"bufferView": 3, "componentType": 5123, "count": 6, "type": "SCALAR"}],
    }


def padded(data, fill):
    return data + fill * (-len(data) % 4)


inline = "data:application/octet-stream;base64," + base64.b64encode(geometry).decode()
beside = document({"uri": "gradientBc1.ktx2", "mimeType": "image/ktx2"}, {"byteLength": len(geometry), "uri": inline}, [])
open("blockWall.gltf", "w").write(json.dumps(beside, separators=(",", ":")) + "\n")

binary = padded(geometry + image, b"\0")
inside = document({"bufferView": 4, "mimeType": "image/ktx2"}, {"byteLength": len(geometry) + len(image)},
                  [{"buffer": 0, "byteOffset": len(geometry), "byteLength": len(image)}])
text = padded(json.dumps(inside, separators=(",", ":")).encode(), b" ")
chunks = struct.pack("<II", len(text), 0x4E4F534A) + text + struct.pack("<II", len(binary), 0x004E4942) + binary
open("blockWall.glb", "wb").write(struct.pack("<III", 0x46546C67, 2, 12 + len(chunks)) + chunks)
