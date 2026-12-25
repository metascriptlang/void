#!/bin/bash
# The matched Bevy / void2d rounds of docs/VOID2D.md "Bevy baseline", run from the void tree root on
# a Mac (a run-remote --mac job). Every arm is one process under probe.m; the sides of a round run
# one after the other and the order rotates by round.
# Default many_buttons pair (row U2): void-uiDefault bevy-uiDefault (void touch mode, borders and an icon image every 4th button).
# Text pairs (row T3): void-manyGlyphs bevy-manyGlyphs void-manyGlyphsRecompute bevy-manyGlyphsRecompute void-textPipeline bevy-textPipeline
#   (Bevy's many_glyphs runs with --no-text2d, its UI-text arm; both examples take resolution1800Text.patch and build with
#   cargo build --release --example many_glyphs --example text_pipeline).
# Mixed-texture pair (row S2): void-mixed10k bevy-mixed10k void-mixed100k bevy-mixed100k.
#   BEVY=<dir holding assets/branding/icon.png> [BEVY_BIN=<dir of the patched bevymark and many_buttons>] sh tests/bench/bevyBase/run.sh <rounds> <seconds> [arm...]
# S1 confirming window, one job (void sprites100k against Bevy interleaved, the largest command buffer's GPU span, then Bevy on a 4x4
# texture against void's base#4):
#   run-remote.sh --mac --cores 3 --job "bench: S1 confirm" -- bash -c 'BEVY=$HOME/work/bevy-2bddbdfd7 BEVY_BIN=$BEVY/target/release/examples; export BEVY BEVY_BIN; sh tests/bench/bevyBase/run.sh 3 30 void-sprites100k bevy-sprites100k && FT_FRAMES=600 sh tests/bench/bevyBase/trace.sh void-sprites100k bevy-sprites100k && sh tests/bench/bevyBase/run.sh 3 30 bevy-sprites100k4x4 && sh tests/bench/spriteVariantAb.sh 3 30 100000 base#4'
# The whole window of S1, S2 and U2 in one job: bevyBase/window.sh <rounds> <seconds>.
# Valid only when the output starts with "run-remote: m1m" (a local fallback prints gpu_ms=0).
# Bevy build, on m1m in ~/work/bevy-2bddbdfd7 (a checkout of bevy 2bddbdfd7): from the checkout root run
#   patch -p1 < msaaOff.patch; patch -p1 < resolution1800.patch; patch -p1 < spriteSide.patch; patch -p1 < birdsInside.patch
#   cargo build --release --example bevymark --example many_buttons
# spriteSide.patch reads BEVY_SPRITE_SIDE (pixels) into the sprites' custom_size; unset, a sprite keeps its texture size.
# Prints one "RESULT round arm n cpu_ms gpu_ms wall_ms drawable peak_mb" line per run (summary.awk).
set -eu
ROUNDS="$1"; SECONDS_PER_RUN="$2"; shift 2
HERE="$(cd "$(dirname "$0")" && pwd)"
OUT="$PWD/out/bevyBase"
mkdir -p "$OUT"
clang -dynamiclib -fobjc-arc -framework Foundation -framework Metal -framework QuartzCore "$HERE/probe.m" -o "$OUT/probe.dylib"
ICON="$BEVY/assets/branding/icon.png"
mkdir -p "$OUT/asset4x4/assets/branding"
python3 "$HERE/solidPng.py" "$OUT/asset4x4/assets/branding/icon.png" 4
EX="${BEVY_BIN:-$BEVY/target/release/examples}"
WARM="${WARM:-10}"
TEXT_SRC="$BEVY/crates/bevy_text/src"
ARMS="${*:-void-sprites10k bevy-sprites10k void-sprites100k bevy-sprites100k void-uiStatic void-uiTouch bevy-ui bevy-uiDefault}"

for f in benchSpritesMoving benchUiGrid benchManyGlyphs benchTextPipeline; do
	msc build "tests/bench/$f.ms" --release --output="$OUT/$f" >"$OUT/build-$f.log" 2>&1 || { tail -20 "$OUT/build-$f.log"; exit 1; }
done

armCommand() {
	case "$1" in
	void-sprites10k)   echo "env DYLD_INSERT_LIBRARIES=$OUT/probe.dylib BENCH_COUNT=10000 BENCH_SECONDS=$SECONDS_PER_RUN BENCH_IMAGE=$ICON $OUT/benchSpritesMoving" ;;
	void-sprites100k)  echo "env DYLD_INSERT_LIBRARIES=$OUT/probe.dylib BENCH_COUNT=100000 BENCH_SECONDS=$SECONDS_PER_RUN BENCH_IMAGE=$ICON $OUT/benchSpritesMoving" ;;
	void-sprites100kByVelocity) echo "env DYLD_INSERT_LIBRARIES=$OUT/probe.dylib BENCH_COUNT=100000 BENCH_ORDER=velocity BENCH_SECONDS=$SECONDS_PER_RUN BENCH_IMAGE=$ICON $OUT/benchSpritesMoving" ;;
	void-mixed10k)     echo "env DYLD_INSERT_LIBRARIES=$OUT/probe.dylib BENCH_COUNT=10000 BENCH_TEXTURES=4 BENCH_SECONDS=$SECONDS_PER_RUN BENCH_IMAGE=$ICON $OUT/benchSpritesMoving" ;;
	void-mixed100k)    echo "env DYLD_INSERT_LIBRARIES=$OUT/probe.dylib BENCH_COUNT=100000 BENCH_TEXTURES=4 BENCH_SECONDS=$SECONDS_PER_RUN BENCH_IMAGE=$ICON $OUT/benchSpritesMoving" ;;
	void-uiStatic)     echo "env DYLD_INSERT_LIBRARIES=$OUT/probe.dylib BENCH_MODE=static BENCH_SECONDS=$SECONDS_PER_RUN $OUT/benchUiGrid" ;;
	void-uiTouch)      echo "env DYLD_INSERT_LIBRARIES=$OUT/probe.dylib BENCH_MODE=touch BENCH_SECONDS=$SECONDS_PER_RUN $OUT/benchUiGrid" ;;
	bevy-sprites10k)   echo "env DYLD_INSERT_LIBRARIES=$OUT/probe.dylib BEVY_ASSET_ROOT=$BEVY $EX/bevymark --benchmark --waves 1 --per-wave 10000" ;;
	bevy-sprites100k)  echo "env DYLD_INSERT_LIBRARIES=$OUT/probe.dylib BEVY_ASSET_ROOT=$BEVY $EX/bevymark --benchmark --waves 1 --per-wave 100000" ;;
	bevy-sprites100kOrdered) echo "env DYLD_INSERT_LIBRARIES=$OUT/probe.dylib BEVY_ASSET_ROOT=$BEVY $EX/bevymark --benchmark --waves 1 --per-wave 100000 --ordered-z" ;;
	bevy-sprites100k4x4) echo "env DYLD_INSERT_LIBRARIES=$OUT/probe.dylib BEVY_ASSET_ROOT=$OUT/asset4x4 BEVY_SPRITE_SIDE=256 $EX/bevymark --benchmark --waves 1 --per-wave 100000" ;;
	bevy-mixed10k)     echo "env DYLD_INSERT_LIBRARIES=$OUT/probe.dylib BEVY_ASSET_ROOT=$BEVY $EX/bevymark --benchmark --waves 1 --per-wave 10000 --material-texture-count 4 --ordered-z" ;;
	bevy-mixed100k)    echo "env DYLD_INSERT_LIBRARIES=$OUT/probe.dylib BEVY_ASSET_ROOT=$BEVY $EX/bevymark --benchmark --waves 1 --per-wave 100000 --material-texture-count 4 --ordered-z" ;;
	void-uiDefault)    echo "env DYLD_INSERT_LIBRARIES=$OUT/probe.dylib BENCH_UI=default BENCH_IMAGE=$ICON BENCH_MODE=touch BENCH_SECONDS=$SECONDS_PER_RUN $OUT/benchUiGrid" ;;
	bevy-ui)           echo "env DYLD_INSERT_LIBRARIES=$OUT/probe.dylib BEVY_ASSET_ROOT=$BEVY $EX/many_buttons --no-borders --image-freq 0" ;;
	bevy-uiDefault)    echo "env DYLD_INSERT_LIBRARIES=$OUT/probe.dylib BEVY_ASSET_ROOT=$BEVY $EX/many_buttons" ;;
	void-manyGlyphs)   echo "env DYLD_INSERT_LIBRARIES=$OUT/probe.dylib BENCH_FONT=$TEXT_SRC/FiraMono-subset.ttf BENCH_SECONDS=$SECONDS_PER_RUN $OUT/benchManyGlyphs" ;;
	void-manyGlyphsRecompute) echo "env DYLD_INSERT_LIBRARIES=$OUT/probe.dylib BENCH_FONT=$TEXT_SRC/FiraMono-subset.ttf BENCH_RECOMPUTE=1 BENCH_SECONDS=$SECONDS_PER_RUN $OUT/benchManyGlyphs" ;;
	void-textPipeline) echo "env DYLD_INSERT_LIBRARIES=$OUT/probe.dylib BENCH_MONO=$BEVY/assets/fonts/FiraMono-Medium.ttf BENCH_BOLD=$BEVY/assets/fonts/FiraSans-Bold.ttf BENCH_SECONDS=$SECONDS_PER_RUN $OUT/benchTextPipeline" ;;
	bevy-manyGlyphs)   echo "env DYLD_INSERT_LIBRARIES=$OUT/probe.dylib BEVY_ASSET_ROOT=$BEVY $EX/many_glyphs --no-text2d" ;;
	bevy-manyGlyphsRecompute) echo "env DYLD_INSERT_LIBRARIES=$OUT/probe.dylib BEVY_ASSET_ROOT=$BEVY $EX/many_glyphs --no-text2d --recompute-text" ;;
	bevy-textPipeline) echo "env DYLD_INSERT_LIBRARIES=$OUT/probe.dylib BEVY_ASSET_ROOT=$BEVY $EX/text_pipeline" ;;
	*) echo "run.sh: unknown arm $1" >&2; exit 2 ;;
	esac
}

round=1
while [ "$round" -le "$ROUNDS" ]; do
	set -- $ARMS
	shift_by=$(( (round - 1) % $# ))
	ordered=""; i=0
	for a in "$@"; do ordered="$ordered $(( (i + $# - shift_by) % $# )):$a"; i=$((i + 1)); done
	for entry in $(echo $ordered | tr ' ' '\n' | sort -n | cut -d: -f2); do
		log="$OUT/$entry-r$round.log"
		cmd="$(armCommand "$entry")"
		$cmd >"$log" 2>&1 &
		pid=$!
		sleep "$SECONDS_PER_RUN"
		kill "$pid" 2>/dev/null || true
		wait "$pid" 2>/dev/null || true
		echo "RESULT $round $entry $(awk -v warm=$WARM -f "$HERE/summary.awk" "$log" 2>&1)"
	done
	round=$((round + 1))
done
