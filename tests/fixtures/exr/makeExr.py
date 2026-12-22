"""The OpenEXR files src/test/exrCheck.ms reads, written by OpenEXR's own library (pip install OpenEXR
numpy) and its exrmaketiled, from pictures made here. Prints the digest each lossless one must decode to:
FNV-1a over the RGBA halves, row by row, read back by the same library. Run from this directory."""
import struct
import subprocess

import Imath
import numpy as np
import OpenEXR as exr

WIDTH, HEIGHT = 37, 35
np.seterr(all="ignore")


def picture(width=WIDTH, height=HEIGHT):
    """A slope with a sun in it, a clear corner, a negative texel and, to the right, grain."""
    y, x = np.mgrid[0:height, 0:width].astype(np.float64)
    noise = np.random.default_rng(7).random((height, width, 3)) * 0.02
    base = np.round(np.stack([x / width, y / height, (x + y) / (width + height)], axis=-1) * 128) / 128
    base[:, width * 3 // 4:] += noise[:, width * 3 // 4:]
    base[4:9, 20:26] *= 900.0
    alpha = np.clip((x + y) / 20.0, 0.0, 1.0)
    rgba = np.dstack([base * alpha[..., None], alpha])
    rgba[2, 3, :3] = [-0.25, 0.0, 65504.0]
    return rgba.astype(np.float16)


def digest(rgba):
    total = 2166136261
    for word in rgba.astype(np.float16).view(np.uint16).reshape(-1).tolist():
        total = ((total ^ word) * 16777619) & 0xFFFFFFFF
    return total


def rgba_of(name):
    """What the library reads, as the texels Void keeps: an opaque alpha where the file has none, the
    largest half for what a half cannot hold, 0 for what is no number."""
    channels = exr.File(name, separate_channels=True).channels()
    plane = {key: channel.pixels.astype(np.float64) for key, channel in channels.items()}
    colour = [plane[c] for c in "RGB"] if "R" in plane else [plane["Y"]] * 3
    alpha = plane.get("A", np.ones_like(colour[0]))
    texels = np.nan_to_num(np.dstack(colour + [alpha]), nan=0.0, posinf=65504.0, neginf=-65504.0)
    return np.clip(texels, -65504.0, 65504.0).astype(np.float16)


def packed(name, raw):
    """`name`, once its first block is known to be compressed: a file may hold one as it is instead."""
    data = open(name, "rb").read()
    at = 8
    while data[at]:
        kind = data.index(0, at) + 1
        value = data.index(0, kind) + 1
        at = value + 4 + struct.unpack_from("<I", data, value)[0]
    block = struct.unpack_from("<Q", data, at + 1)[0]
    assert struct.unpack_from("<I", data, block + 4)[0] < raw, f"{name} is not compressed"
    return name


LINES = {exr.PIZ_COMPRESSION: 32, exr.ZIP_COMPRESSION: 16, exr.PXR24_COMPRESSION: 16, exr.B44_COMPRESSION: 32,
         exr.B44A_COMPRESSION: 32, exr.DWAA_COMPRESSION: 32, exr.DWAB_COMPRESSION: 256}


def store(name, compression, channels, **header):
    exr.File({"compression": compression, "type": exr.scanlineimage, **header}, channels).write(name)
    return name


def write(name, compression, channels, **header):
    store(name, compression, channels, **header)
    arrays = [getattr(channel, "pixels", channel) for channel in channels.values()]
    return packed(name, sum(a[:LINES.get(compression, 1)].nbytes for a in arrays))


def planes(rgba, names="RGBA"):
    return {name: np.ascontiguousarray(rgba[..., i]) for i, name in enumerate(names)}


def report(name):
    rgba = rgba_of(name)
    print(f'{{ name: "{name}", width: {rgba.shape[1]}, height: {rgba.shape[0]}, sum: {digest(rgba)} }},')


rgba = picture()
METHODS = {
    "rle": exr.RLE_COMPRESSION, "zips": exr.ZIPS_COMPRESSION, "zip": exr.ZIP_COMPRESSION,
    "piz": exr.PIZ_COMPRESSION, "pxr24": exr.PXR24_COMPRESSION, "b44": exr.B44_COMPRESSION, "b44a": exr.B44A_COMPRESSION,
}
report(store("none.exr", exr.NO_COMPRESSION, planes(rgba)))
for method, compression in METHODS.items():
    report(write(f"{method}.exr", compression, planes(rgba)))

# More than 1 << 14 values in a block, for which PIZ has another wavelet.
steps = np.arange(190 * 33 * 3, dtype=np.uint16).reshape(3, 33, 190).transpose(1, 2, 0).copy().view(np.float16)
report(write("pizManyValues.exr", exr.PIZ_COMPRESSION, planes(steps, "RGB")))

# A row has no wavelet, so its Huffman codes are as long as these counts make them: past 14 bits.
counts, following = [], [1, 1]
while sum(counts) + following[0] < 4096 * 3:
    counts.append(following[0])
    following = [following[1], sum(following)]
row = np.repeat(np.arange(len(counts)), counts)
row = np.append(row, np.full(4096 * 3 - len(row), len(counts) - 1))
np.random.default_rng(3).shuffle(row)
row = (row.astype(np.float64) * 0.125).astype(np.float16).reshape(1, 4096, 3)
report(write("longCodes.exr", exr.PIZ_COMPRESSION, planes(row, "RGB")))

# 32-bit samples, one that no half holds, and a whole-number channel beside them that is not colour.
wide = picture().astype(np.float32)[..., :3]
wide[1, 1] = [1e9, -1e9, 1e-9]
wide[1, 2] = [np.nan, np.inf, -np.inf]
extra = {"Z": wide[..., 0].copy(), "id": np.arange(WIDTH * HEIGHT, dtype=np.uint32).reshape(HEIGHT, WIDTH)}
for method in ["zip", "piz", "pxr24"]:
    report(write(f"{method}Float.exr", METHODS[method], {**planes(wide, "RGB"), **extra}))
report(write("b44Float.exr", exr.B44_COMPRESSION, {**planes(rgba), "Depth": extra["Z"], "id": extra["id"]}))

report(write("grey.exr", exr.ZIP_COMPRESSION, {"Y": rgba[..., 1].copy()}))
report(write("shifted.exr", exr.ZIP_COMPRESSION, planes(rgba), dataWindow=(
    np.array([-5, -9], dtype=np.int32), np.array([WIDTH - 6, HEIGHT - 10], dtype=np.int32))))
write("curved.exr", exr.B44_COMPRESSION, {
    name: exr.Channel(plane, 1, 1, True) for name, plane in planes(np.abs(rgba)[..., :3], "RGB").items()})

subprocess.run(["exrmaketiled", "-o", "-z", "pxr24", "-t", "16", "8", "pxr24.exr", "tiles.exr"], check=True)
subprocess.run(["exrmaketiled", "-m", "-t", "16", "16", "zip.exr", "tilesMips.exr"], check=True)
subprocess.run(["exrmaketiled", "-r", "-t", "16", "16", "zip.exr", "tilesRips.exr"], check=True)
for name in ["tiles.exr", "tilesMips.exr", "tilesRips.exr"]:
    report(name)

exr.File([
    exr.Part({"compression": exr.ZIP_COMPRESSION, "type": exr.scanlineimage}, planes(rgba), "beauty"),
    exr.Part({"compression": exr.ZIP_COMPRESSION, "type": exr.scanlineimage}, {"Z": extra["Z"]}, "depth"),
]).write("parts.exr")
report("parts.exr")

# Lossy ones, each beside what the library reads from it, uncompressed, to compare within a tolerance.
mixed = {**planes(rgba), "Z": extra["Z"], "id": extra["id"], "side.R": rgba[..., 1].copy(),
         "side.G": rgba[..., 2].copy(), "side.B": rgba[..., 0].copy()}
write("dwaa.exr", exr.DWAA_COMPRESSION, mixed)
write("dwab.exr", exr.DWAB_COMPRESSION, planes(rgba))
write("dwaaFloat.exr", exr.DWAA_COMPRESSION, planes(np.nan_to_num(wide[2:], posinf=0, neginf=0), "RGB"))
write("dwaaGrey.exr", exr.DWAA_COMPRESSION, {"Y": rgba[..., 1].copy()})
for name in ["curved", "dwaa", "dwab", "dwaaFloat", "dwaaGrey"]:
    write(f"{name}Read.exr", exr.ZIP_COMPRESSION, planes(rgba_of(f"{name}.exr")))

even = np.abs(picture(100, 38).astype(np.float64))[..., :3]
luminance = (np.round(even @ [0.2126, 0.7152, 0.0722] * 16) / 16).astype(np.float16)
thin = np.maximum(luminance[::2, ::2], 1 / 16)
half = Imath.PixelType(Imath.PixelType.HALF)
for name, method in [("chroma", Imath.Compression.ZIP_COMPRESSION), ("chromaPiz", Imath.Compression.PIZ_COMPRESSION),
                     ("chromaDwaa", Imath.Compression.DWAA_COMPRESSION)]:
    header = exr.Header(100, 38)
    header["compression"] = Imath.Compression(method)
    header["channels"] = {"Y": Imath.Channel(half, 1, 1), "RY": Imath.Channel(half, 2, 2), "BY": Imath.Channel(half, 2, 2)}
    out = exr.OutputFile(f"{name}.exr", header)
    out.writePixels({"Y": luminance.tobytes(), **{
        key: (np.round((even[::2, ::2, c] - thin) / thin * 8) / 8).astype(np.float16).tobytes() for key, c in (("RY", 0), ("BY", 2))}})
    out.close()
    packed(f"{name}.exr", (100 * 32 + 2 * 50 * 16) * 2 // (2 if method == Imath.Compression.ZIP_COMPRESSION else 1))
    read = {key: c.pixels.astype(np.float64) for key, c in exr.File(f"{name}.exr", separate_channels=True).channels().items()}
    light = read["Y"]
    red, blue = [(np.repeat(np.repeat(read[key], 2, 0), 2, 1) + 1) * light for key in ("RY", "BY")]
    green = (light - red * 0.2126 - blue * 0.0722) / 0.7152
    write(f"{name}Read.exr", exr.ZIP_COMPRESSION, planes(np.maximum(np.dstack([red, green, blue]), 0).astype(np.float16), "RGB"))

# What is refused.
small = picture(8, 8)
store("refusedHtj2k.exr", exr.HTJ2K32_COMPRESSION, planes(small))
store("refusedWhole.exr", exr.ZIP_COMPRESSION, planes((small * 100).astype(np.uint32), "RGB"))
store("refusedLayers.exr", exr.ZIP_COMPRESSION, {"side.R": small[..., 0].copy(), "side.G": small[..., 1].copy(), "side.B": small[..., 2].copy()})
deep = np.empty((4, 4), dtype=object)
for y in range(4):
    for x in range(4):
        deep[y, x] = np.array([0.5, 0.25], dtype=np.float32)
exr.File({"compression": exr.ZIPS_COMPRESSION, "type": exr.deepscanline}, {"Z": deep}).write("refusedDeep.exr")
