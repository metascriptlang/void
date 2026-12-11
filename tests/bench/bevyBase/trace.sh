#!/bin/bash
# Per-frame event traces (frameTrace.m, frameTrace.py) of void and Bevy sprite scenes, run from the void
# tree root on a Mac (a run-remote --mac job).
#   BEVY=<dir holding assets/branding/icon.png> [BEVY_BIN=<dir of the patched bevymark>] sh tests/bench/bevyBase/trace.sh <arm...>
# Arms: void-sprites10k bevy-sprites10k void-sprites100k bevy-sprites100k. VOID_BENCH=<name> traces
# another tests/bench entry in place of benchSpritesMoving (with BENCH_COUNT in the environment).
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"
OUT="$PWD/out/frameTrace"
mkdir -p "$OUT"
clang -dynamiclib -fobjc-arc -framework Foundation -framework Metal -framework QuartzCore "$HERE/frameTrace.m" -o "$OUT/frameTrace.dylib"
ICON="$BEVY/assets/branding/icon.png"
EX="${BEVY_BIN:-$BEVY/target/release/examples}"
BENCH="${VOID_BENCH:-benchSpritesMoving}"
FRAMES="${FT_FRAMES:-1500}"
SKIP=$(( FRAMES / 5 > 300 ? 300 : FRAMES / 5 ))
msc build "tests/bench/$BENCH.ms" --release --output="$OUT/$BENCH" >"$OUT/build-$BENCH.log" 2>&1 || { tail -20 "$OUT/build-$BENCH.log"; exit 1; }
for arm in "$@"; do
	case "$arm" in
	void-sprites10k)   cmd="BENCH_COUNT=10000 BENCH_SECONDS=120 BENCH_IMAGE=$ICON $OUT/$BENCH" ;;
	void-sprites100k)  cmd="BENCH_COUNT=100000 BENCH_SECONDS=120 BENCH_IMAGE=$ICON $OUT/$BENCH" ;;
	bevy-sprites10k)   cmd="BEVY_ASSET_ROOT=$BEVY $EX/bevymark --benchmark --waves 1 --per-wave 10000" ;;
	bevy-sprites100k)  cmd="BEVY_ASSET_ROOT=$BEVY $EX/bevymark --benchmark --waves 1 --per-wave 100000" ;;
	*) echo "trace.sh: unknown arm $arm" >&2; exit 2 ;;
	esac
	echo "== $arm"
	env DYLD_INSERT_LIBRARIES="$OUT/frameTrace.dylib" FT_OUT="$OUT/$arm.tsv" FT_FRAMES="$FRAMES" ${EXTRA_ENV:-} $cmd >"$OUT/$arm.log" 2>&1 || true
	tail -1 "$OUT/$arm.log"
	python3 "$HERE/frameTrace.py" "$OUT/$arm.tsv" "$SKIP" 10
done
