#!/bin/bash
# A/B of candidate sprite-GPU changes against the base tree, one process per run under bevyBase/probe.m
# (busy_ms is the GPU cost a frame, wall_ms the pace). Run from the void tree root on a Mac; it edits the
# tree it runs in (a run-remote copy) and restores it from a copy, so never run it in a worktree you keep.
#   sh tests/bench/spriteVariantAb.sh <rounds> <seconds> <count> <variant...>
# A variant NAME@TENTHS runs NAME's build with sprites TENTHS/10 pixels wide (base@192: half the side, a quarter the area).
# A suffix #N on a variant (base#4) draws an N x N solid texture instead of Bevy's icon: a sampling-cost control.
# Variants: base, managed (src/webgpu/metal copied from $MANAGED_METAL: the sampled textures Managed or Shared and
# written by replaceRegion, as before they became Private), overlay (the files under $OVERLAY, a directory inside the tree
# laid out like src/, copied over src/: the base of a change), fbonly (CAMetalLayer.framebufferOnly = YES), noclip (spritePlain stages drop the clipDistance
# varying and the discard: an upper bound, wrong for a clipped draw), fbonly+noclip, and for the mixed-texture row S2
# (BENCH_TEXTURES=4 reaches the bench from the caller's environment): noswitch (spriteMultiSample always samples
# spriteTex0: wrong pixels, the upper bound of the slot switch), slots4 (SPRITE_MULTI_SLOTS = 4: four texture bindings
# and a four-way switch). Both regenerate the shader modules. bevyfs keeps the varyings and samples times colour; bevyio also
# passes only uv and a flat colour, Bevy's sprite.wgsl interface (both an upper bound, wrong for a clipped or premultiplied draw).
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
for n in 4 32; do python3 "$HERE/bevyBase/solidPng.py" "$OUT/solid$n.png" "$n"; done
regenCachedByShader2dHash() {
	key="$(shasum src/void2d/shader2d.ms | cut -c1-16)"; cache="$OUT/regen2d-$key"
	if [ ! -d "$cache" ]; then
		bash scripts/regen-shaders.sh >"$OUT/regen.log" 2>&1 || { tail -20 "$OUT/regen.log"; exit 1; }
		diff -rq src/void2d/shader2dModules "$OUT/orig/void2d/shader2dModules" >/dev/null &&
			{ echo "spriteVariantAb: the variant's shader2d.ms changed but regen-shaders.sh left src/void2d/shader2dModules/ as it was" >&2; tail -20 "$OUT/regen.log" >&2; exit 1; }
		mkdir -p "$cache/metallib"
		cp src/void2d/shader2dModules.ms "$cache/"
		cp -R src/void2d/shader2dModules "$cache/"
		cp src/shader/metallib/*.metallib "$cache/metallib/" 2>/dev/null || true
	fi
	cp "$cache/shader2dModules.ms" src/void2d/shader2dModules.ms
	rm -r src/void2d/shader2dModules && cp -R "$cache/shader2dModules" src/void2d/
	cp "$cache"/metallib/*.metallib src/shader/metallib/ 2>/dev/null || true
}
apply() {
	case "$1" in
	*fbonly*) sed -i '' 's/layer.framebufferOnly = NO;/layer.framebufferOnly = YES;/' src/host/metalSurface.m ;;
	esac
	case "$1" in
	*managed*)
		[ -d "${MANAGED_METAL:-}" ] || { echo "managed needs MANAGED_METAL: a directory inside the tree holding src/webgpu/metal of main before the sampled textures became Private" >&2; exit 2; }
		cp "$MANAGED_METAL"/backend.ms "$MANAGED_METAL"/metal.h "$MANAGED_METAL"/metal.m src/webgpu/metal/ ;;
	esac
	case "$1" in
	*overlay*)
		[ -d "${OVERLAY:-}" ] || { echo "overlay needs OVERLAY: a directory inside the tree laid out like src/" >&2; exit 2; }
		rsync -a "$OVERLAY"/ src/ ;;
	esac
	case "$1" in
	*noswitch*|*slots4*)
		MODE="$1" python3 - <<'PY'
import os, re
p = "src/void2d/shader2d.ms"
s = open(p).read()
a = s.index("function spriteMultiSample(")
b = s.index("export const PATTERN_TIE_BIAS")
if "noswitch" in os.environ["MODE"]:
	body = ("function spriteMultiSample(slot: int32, uv: Vec2f, b: SpriteMultiBindings): Vec4f {\n"
		"\treturn textureSample(b.spriteTex0, b.spriteSmp, uv);\n}\n\n")
else:
	body = s[a:b]
	body = re.sub(r"\t\tcase (?:[4-9]|1[0-3]):\n[^\n]*\n\t\t\tbreak;\n", "", body)
	body = body.replace("spriteTex14", "spriteTex3")
	s = re.sub(r"\t@binding\((?:[4-9]|1[0-4])\) spriteTex\d+: Texture2d;\n", "", s)
	s = s.replace("SPRITE_MULTI_SLOTS: int32 = 15;", "SPRITE_MULTI_SLOTS: int32 = 4;")
	a = s.index("function spriteMultiSample(")
	b = s.index("export const PATTERN_TIE_BIAS")
open(p, "w").write(s[:a] + body + s[b:])
PY
		regenCachedByShader2dHash ;;
	esac
	case "$1" in
	*bevyfs*)
		python3 - <<'PY'
p = "src/void2d/shader2d.ms"
s = open(p).read()
a = s.index("export function spritePlainFs(")
b = s.index("export struct SpriteMultiPlainVaryings")
body = ("export function spritePlainFs(input: SpritePlainInput, b: SpriteBindings): Vec4f {\n"
	"\treturn textureSample(b.spriteTex, b.spriteSmp, input.uv) * input.color;\n}\n\n")
open(p, "w").write(s[:a] + body + s[b:])
PY
		regenCachedByShader2dHash ;;
	esac
	case "$1" in
	*bevyio*)
		python3 - <<'PY'
p = "src/void2d/shader2d.ms"
s = open(p).read()
a = s.index("export struct SpritePlainVaryings")
b = s.index("export struct SpriteMultiPlainVaryings")
lanes = "\tuv: Vec2f;\n\t@interpolate(flat) color: Vec4f;\n"
body = ("export struct SpritePlainVaryings {\n" + lanes + "\t@builtin(position) clip: Vec4f;\n}\n\n"
	"export struct SpritePlainInput {\n" + lanes + "}\n\n"
	"export function spritePlainVs(input: SpriteAttributes, b: SpriteVertexBindings): SpritePlainVaryings {\n"
	"\tconst v = spriteVs(input, b);\n\treturn { uv: v.uv, color: v.color, clip: v.clip };\n}\n\n"
	"export function spritePlainFs(input: SpritePlainInput, b: SpriteBindings): Vec4f {\n"
	"\treturn textureSample(b.spriteTex, b.spriteSmp, input.uv) * input.color;\n}\n\n")
open(p, "w").write(s[:a].replace("\thook,\n", "\thook,\n\tinterpolate,\n", 1) + body + s[b:])
PY
		regenCachedByShader2dHash ;;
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
		regenCachedByShader2dHash ;;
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
		echo "RESULT $r $v $(awk -v warm="${WARM:-8}" -f "$HERE/bevyBase/summary.awk" "$log" 2>&1)"
	done
	r=$((r + 1))
done
