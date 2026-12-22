"""The Radiance files src/test/hdrCheck.ms reads: pictures made here, written by ffmpeg's encoder, runs
from 8 texels across and flat texels under that. Prints the digest each must decode to, FNV-1a over the
RGBA halves row by row, from what ffmpeg reads back. Needs ffmpeg and numpy; run from this directory."""
import subprocess

import numpy as np


def ffmpeg(*arguments, data=None):
    return subprocess.run(["ffmpeg", "-v", "error", "-y", *arguments], input=data, stdout=subprocess.PIPE, check=True).stdout


def planar(rgb):
    return np.stack([rgb[..., 1], rgb[..., 2], rgb[..., 0]]).astype("<f4").tobytes()


def digest(rgba):
    total = 2166136261
    for word in rgba.astype(np.float16).view(np.uint16).reshape(-1).tolist():
        total = ((total ^ word) * 16777619) & 0xFFFFFFFF
    return total


def make(name, width, height):
    y, x = np.mgrid[0:height, 0:width].astype(np.float64)
    rgb = np.stack([x / width, y / height, np.full_like(x, 0.25)], axis=-1)
    rgb[1:3, 1:3] = [900.0, 700.0, 300.0]
    rgb[height - 1] = 0.0
    size = ["-f", "rawvideo", "-pix_fmt", "gbrpf32le", "-s", f"{width}x{height}"]
    ffmpeg(*size, "-i", "-", "-frames:v", "1", "-f", "image2", "-c:v", "hdr", name, data=planar(rgb))
    read = np.frombuffer(ffmpeg("-i", name, "-f", "rawvideo", "-pix_fmt", "gbrpf32le", "-"), "<f4").reshape(3, height, width)
    rgba = np.stack([read[2], read[0], read[1], np.ones_like(read[0])], axis=-1)
    print(f'{{ name: "{name}", width: {width}, height: {height}, sum: {digest(np.minimum(rgba, 65504))} }},', rgba[1, 1], rgba[0, 1])


make("runs.hdr", 40, 20)
make("flat.hdr", 6, 5)
