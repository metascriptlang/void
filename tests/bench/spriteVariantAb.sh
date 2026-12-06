#!/bin/bash
# A/B of candidate sprite-GPU changes against the base tree, one process per run under bevyBase/probe.m
# (busy_ms is the GPU cost a frame, wall_ms the pace). Run from the void tree root on a Mac; it edits the
# tree it runs in (a run-remote copy) and restores it from a copy, so never run it in a worktree you keep.
#   sh tests/bench/spriteVariantAb.sh <rounds> <seconds> <count> <variant...>
# A variant NAME@TENTHS runs NAME's build with sprites TENTHS/10 pixels wide (base@192: half the side, a quarter the area).
# A suffix #N on a variant (base#4) draws an N x N solid texture instead of Bevy's icon: a sampling-cost control.
# Variants: base, texopt (blit optimizeContentsForGPUAccess after each texture write), private (sampled textures Private,
# written through a shared staging texture and a blit, as wgpu-hal does), fbonly (CAMetalLayer.framebufferOnly = YES), noclip (spritePlain stages drop the clipDistance
# varying and the discard: an upper bound, wrong for a clipped draw), fbonly+noclip.
# Prints "RESULT round variant n cpu_ms gpu_ms busy_ms wall_ms drawable" per run (summary.awk).
set -eu
ROUNDS="$1"; SECS="$2"; COUNT="$3"; shift 3
HERE="$(cd "$(dirname "$0")" && pwd)"
OUT="$PWD/out/spriteVariantAb"
mkdir -p "$OUT"
clang -dynamiclib -fobjc-arc -framework Foundation -framework Metal -framework QuartzCore "$HERE/bevyBase/probe.m" -o "$OUT/probe.dylib"
ICON="$BEVY/assets/branding/icon.png"
mkdir -p "$OUT/orig"; rsync -a --delete src/ "$OUT/orig/"
restore() { rsync -a --delete "$OUT/orig/" src/; }
for n in 4 32; do python3 - "$OUT/solid$n.png" "$n" <<'PY'
import struct, sys, zlib
n = int(sys.argv[2])
raw = b"".join(b"\x00" + bytes([200, 120, 60, 200]) * n for _ in range(n))
def chunk(t, d): return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d))
open(sys.argv[1], "wb").write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", n, n, 8, 6, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b""))
PY
done
apply() {
	case "$1" in
	*fbonly*) sed -i '' 's/layer.framebufferOnly = NO;/layer.framebufferOnly = YES;/' src/host/metalSurface.m ;;
	esac
	case "$1" in
	*texopt*)
		python3 - <<'PY'
p = "src/webgpu/metal/metal.m"
s = open(p).read()
a = "		bytesPerImage:(NSUInteger)bytesPerImage];\n}\n\nMtlSampler mtlNewSampler("
assert a in s
b = """		bytesPerImage:(NSUInteger)bytesPerImage];
	id<MTLTexture> t = (id<MTLTexture>)texture;
	if (t.storageMode != MTLStorageModePrivate) {
		id<MTLCommandBuffer> cb = [[t.device newCommandQueue] commandBuffer];
		id<MTLBlitCommandEncoder> blit = [cb blitCommandEncoder];
		[blit optimizeContentsForGPUAccess:t];
		[blit endEncoding];
		[cb commit];
		[cb waitUntilCompleted];
	}
}

MtlSampler mtlNewSampler("""
s = s.replace(a, b)
open(p, "w").write(s)
PY
		;;
	*private*)
		python3 - <<'PY'
p = "src/webgpu/metal/metal.m"
s = open(p).read()
a = "	desc.resourceOptions = (renderTarget || storage)\n		? MTLResourceStorageModePrivate"
assert a in s
s = s.replace(a, "	desc.resourceOptions = (1)\n		? MTLResourceStorageModePrivate")
a = "	[(id<MTLTexture>)texture replaceRegion:MTLRegionMake3D("
b = """	id<MTLTexture> dst = (id<MTLTexture>)texture;
	if (dst.storageMode == MTLStorageModePrivate) {
		MTLTextureDescriptor *sd = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:dst.pixelFormat width:(NSUInteger)width height:(NSUInteger)height mipmapped:NO];
		sd.storageMode = MTLStorageModeShared;
		id<MTLTexture> src = [dst.device newTextureWithDescriptor:sd];
		[src replaceRegion:MTLRegionMake2D(0, 0, (NSUInteger)width, (NSUInteger)height) mipmapLevel:0 withBytes:(const uint8_t *)data + offset bytesPerRow:(NSUInteger)bytesPerRow];
		id<MTLCommandBuffer> cb = [[dst.device newCommandQueue] commandBuffer];
		id<MTLBlitCommandEncoder> blit = [cb blitCommandEncoder];
		[blit copyFromTexture:src sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake((NSUInteger)width, (NSUInteger)height, 1) toTexture:dst destinationSlice:(NSUInteger)slice destinationLevel:(NSUInteger)level destinationOrigin:MTLOriginMake((NSUInteger)x, (NSUInteger)y, 0)];
		[blit endEncoding];
		[cb commit];
		[cb waitUntilCompleted];
		return;
	}
"""
assert a in s
s = s.replace(a, b + a, 1)
open(p, "w").write(s)
PY
		;;
	esac
	case "$1" in
	*noclip*)
		python3 - <<'PY'
p = "src/void2d/shader2d.ms"
s = open(p).read()
a = s.index("export struct SpritePlainVaryings")
b = s.index("export struct SpriteMultiPlainVaryings")
t = s[a:b]
t = t.replace("\tclipDistance: Vec4f;\n", "")
t = t.replace("\t\tclipDistance: v.clipDistance,\n", "")
t = t.replace("\tconst d = input.clipDistance;\n\tif (min(min(d.x, d.y), min(d.z, d.w)) < 0.0) {\n\t\tdiscard();\n\t}\n", "")
open(p, "w").write(s[:a] + t + s[b:])
PY
		sh scripts/regen-shaders.sh >"$OUT/regen.log" 2>&1 || { tail -20 "$OUT/regen.log"; exit 1; } ;;
	esac
}
for v in "$@"; do
	v="${v%%[@#]*}"
	[ -x "$OUT/bench-$v" ] && [ "${REBUILD:-1}" = 0 ] && continue
	restore
	apply "$v"
	msc build tests/bench/benchSpritesMoving.ms --release --output="$OUT/bench-$v" >"$OUT/build-$v.log" 2>&1 || { tail -20 "$OUT/build-$v.log"; exit 1; }
done
restore
r=1
while [ "$r" -le "$ROUNDS" ]; do
	set -- "$@"
	n=$#; k=$(( (r - 1) % n )); i=0
	order=""
	for v in "$@"; do order="$order $(( (i + n - k) % n )):$v"; i=$((i + 1)); done
	for v in $(echo $order | tr ' ' '\n' | sort -n | cut -d: -f2); do
		log="$OUT/$v-r$r.log"
		tenths=384; case "$v" in *@*) tenths="${v#*@}"; tenths="${tenths%%#*}" ;; esac
		image="$ICON"; case "$v" in *#*) image="$OUT/solid${v#*#}.png" ;; esac
		env DYLD_INSERT_LIBRARIES="$OUT/probe.dylib" BENCH_COUNT="$COUNT" BENCH_SECONDS="$SECS" BENCH_IMAGE="$image" BENCH_BIRD_TENTHS="$tenths" "$OUT/bench-${v%%[@#]*}" >"$log" 2>&1 &
		pid=$!; sleep "$SECS"; kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true
		echo "RESULT $r $v $(awk -v warm=8 -f "$HERE/bevyBase/summary.awk" "$log" 2>&1)"
	done
	r=$((r + 1))
done
