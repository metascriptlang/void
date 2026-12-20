# Writes texturedScene.glb again as texturedSplit.gltf with its buffer and its image in files of
# their own, and a second texture over the same image with a linear sampler, drawn by "doubleTexel".
#
#     python3 tests/fixtures/gltf/splitTexturedGlb.py
import json
import pathlib
import struct

here = pathlib.Path(__file__).parent
glb = (here / "texturedScene.glb").read_bytes()
length = struct.unpack_from("<I", glb, 12)[0]
document = json.loads(glb[20 : 20 + length])
binary = glb[28 + length :][: document["buffers"][0]["byteLength"]]

view = document["bufferViews"][document["images"][0]["bufferView"]]
start = view.get("byteOffset", 0)
(here / "texturedSplit.png").write_bytes(binary[start : start + view["byteLength"]])
(here / "texturedSplit.bin").write_bytes(binary)
document["buffers"][0]["uri"] = "texturedSplit.bin"
document["images"] = [{"uri": "texturedSplit.png"}]
document["samplers"].append({"magFilter": 9729, "minFilter": 9729, "wrapS": 10497, "wrapT": 10497})
document["textures"].append({"source": 0, "sampler": 1})
document["materials"][4]["pbrMetallicRoughness"]["baseColorTexture"]["index"] = 1
(here / "texturedSplit.gltf").write_text(json.dumps(document, indent=1) + "\n")
