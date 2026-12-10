#!/bin/bash
# The matched Bevy / void2d rounds of docs/VOID2D.md "Bevy baseline", run from the void tree root on
# a Mac (a run-remote --mac job). Every arm is one process under probe.m; the sides of a round run
# one after the other and the order rotates by round.
# Mixed-texture pair (row S2): void-mixed10k bevy-mixed10k void-mixed100k bevy-mixed100k.
#   BEVY=<dir holding assets/branding/icon.png> [BEVY_BIN=<dir of the patched bevymark and many_buttons>] sh tests/bench/bevyBase/run.sh <rounds> <seconds> [arm...]
# Prints one "RESULT round arm n cpu_ms gpu_ms wall_ms drawable peak_mb" line per run (summary.awk).
set -eu
ROUNDS="$1"; SECONDS_PER_RUN="$2"; shift 2
HERE="$(cd "$(dirname "$0")" && pwd)"
OUT="$PWD/out/bevyBase"
mkdir -p "$OUT"
clang -dynamiclib -fobjc-arc -framework Foundation -framework Metal -framework QuartzCore "$HERE/probe.m" -o "$OUT/probe.dylib"
ICON="$BEVY/assets/branding/icon.png"
EX="${BEVY_BIN:-$BEVY/target/release/examples}"
WARM="${WARM:-10}"
ARMS="${*:-void-sprites10k bevy-sprites10k void-sprites100k bevy-sprites100k void-uiStatic void-uiTouch bevy-ui bevy-uiDefault}"

for f in benchSpritesMoving benchUiGrid; do
	msc build "tests/bench/$f.ms" --release --output="$OUT/$f" >"$OUT/build-$f.log" 2>&1 || { tail -20 "$OUT/build-$f.log"; exit 1; }
done

armCommand() {
	case "$1" in
	void-sprites10k)   echo "env DYLD_INSERT_LIBRARIES=$OUT/probe.dylib BENCH_COUNT=10000 BENCH_SECONDS=$SECONDS_PER_RUN BENCH_IMAGE=$ICON $OUT/benchSpritesMoving" ;;
	void-sprites100k)  echo "env DYLD_INSERT_LIBRARIES=$OUT/probe.dylib BENCH_COUNT=100000 BENCH_SECONDS=$SECONDS_PER_RUN BENCH_IMAGE=$ICON $OUT/benchSpritesMoving" ;;
	void-mixed10k)     echo "env DYLD_INSERT_LIBRARIES=$OUT/probe.dylib BENCH_COUNT=10000 BENCH_TEXTURES=4 BENCH_SECONDS=$SECONDS_PER_RUN BENCH_IMAGE=$ICON $OUT/benchSpritesMoving" ;;
	void-mixed100k)    echo "env DYLD_INSERT_LIBRARIES=$OUT/probe.dylib BENCH_COUNT=100000 BENCH_TEXTURES=4 BENCH_SECONDS=$SECONDS_PER_RUN BENCH_IMAGE=$ICON $OUT/benchSpritesMoving" ;;
	void-uiStatic)     echo "env DYLD_INSERT_LIBRARIES=$OUT/probe.dylib BENCH_MODE=static BENCH_SECONDS=$SECONDS_PER_RUN $OUT/benchUiGrid" ;;
	void-uiTouch)      echo "env DYLD_INSERT_LIBRARIES=$OUT/probe.dylib BENCH_MODE=touch BENCH_SECONDS=$SECONDS_PER_RUN $OUT/benchUiGrid" ;;
	bevy-sprites10k)   echo "env DYLD_INSERT_LIBRARIES=$OUT/probe.dylib BEVY_ASSET_ROOT=$BEVY $EX/bevymark --benchmark --waves 1 --per-wave 10000" ;;
	bevy-sprites100k)  echo "env DYLD_INSERT_LIBRARIES=$OUT/probe.dylib BEVY_ASSET_ROOT=$BEVY $EX/bevymark --benchmark --waves 1 --per-wave 100000" ;;
	bevy-mixed10k)     echo "env DYLD_INSERT_LIBRARIES=$OUT/probe.dylib BEVY_ASSET_ROOT=$BEVY $EX/bevymark --benchmark --waves 1 --per-wave 10000 --material-texture-count 4 --ordered-z" ;;
	bevy-mixed100k)    echo "env DYLD_INSERT_LIBRARIES=$OUT/probe.dylib BEVY_ASSET_ROOT=$BEVY $EX/bevymark --benchmark --waves 1 --per-wave 100000 --material-texture-count 4 --ordered-z" ;;
	bevy-ui)           echo "env DYLD_INSERT_LIBRARIES=$OUT/probe.dylib BEVY_ASSET_ROOT=$BEVY $EX/many_buttons --no-borders --image-freq 0" ;;
	bevy-uiDefault)    echo "env DYLD_INSERT_LIBRARIES=$OUT/probe.dylib BEVY_ASSET_ROOT=$BEVY $EX/many_buttons" ;;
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
