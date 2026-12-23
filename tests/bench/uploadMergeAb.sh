#!/bin/bash
# A/B of UI_RANGE_MERGE_GAP (candidate) against 0 (base: no gap merged) on a Mac, one process per run under
# tests/bench/bevyBase/probe.m; the pair order alternates by round. Run from the void tree root:
#   sh tests/bench/uploadMergeAb.sh <pairs> <seconds>
# Prints "RESULT pair bench variant n cpu_ms gpu_ms busy_ms wall_ms drawable" per run (summary.awk).
set -eu
PAIRS="$1"; SECS="$2"
HERE="$(cd "$(dirname "$0")" && pwd)"
OUT="$PWD/out/uploadMergeAb"
mkdir -p "$OUT"
clang -dynamiclib -fobjc-arc -framework Foundation -framework Metal -framework QuartzCore "$HERE/bevyBase/probe.m" -o "$OUT/probe.dylib"
GAP=src/void2d/batcher/lists.ms
BENCHES="benchUiGrid benchEditorTyping benchScroll"
for v in cand base; do
	[ "$v" = base ] && sed -i '' 's/UI_RANGE_MERGE_GAP: int32 = [0-9]*;/UI_RANGE_MERGE_GAP: int32 = 0;/' "$GAP"
	for b in $BENCHES; do msc build "tests/bench/$b.ms" --release --output="$OUT/$b-$v" >"$OUT/build-$b-$v.log" 2>&1 || { tail -20 "$OUT/build-$b-$v.log"; exit 1; }; done
done
run() { # bench variant mode label pair
	env DYLD_INSERT_LIBRARIES="$OUT/probe.dylib" BENCH_MODE="$3" BENCH_SECONDS="$SECS" "$OUT/$1-$2" >"$OUT/$4-$5-$2.log" 2>&1 &
	pid=$!; sleep "$SECS"; kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true
	echo "RESULT $5 $4 $2 $(awk -v warm=4 -f "$HERE/bevyBase/summary.awk" "$OUT/$4-$5-$2.log" 2>&1)"

}
# The editor benches run a fixed frame count and report; no probe, their own process-CPU line.
fixed() { # bench variant label pair
	"$OUT/$1-$2" >"$OUT/$3-$4-$2.log" 2>&1 || true
	echo "RESULT $4 $3 $2 $(grep -E 'frameProcessCpu.ms|\.uploads |uploadBytes' "$OUT/$3-$4-$2.log" | tr '\n' ' ')"
}
p=1
while [ "$p" -le "$PAIRS" ]; do
	if [ $((p % 2)) = 1 ]; then order="cand base"; else order="base cand"; fi
	for v in $order; do
		run benchUiGrid "$v" touch gridTouch "$p"
		run benchUiGrid "$v" static gridStatic "$p"
		fixed benchEditorTyping "$v" typing "$p"
		fixed benchScroll "$v" scroll "$p"
	done
	p=$((p + 1))
done
