#!/bin/bash
# One window of the Bevy baseline rows S1, S2, U2 and T3, run from the void tree root on a Mac (one run-remote --mac job):
#   run-remote.sh --mac --cores 3 --job "bench: window" -- bash -c 'BEVY=$HOME/work/bevy-2bddbdfd7 BEVY_BIN=$BEVY/target/release/examples; export BEVY BEVY_BIN; sh tests/bench/bevyBase/window.sh <rounds> <seconds> ["S1 S2 U2"]'
# Valid only when the output starts with "run-remote: m1m". Rounds and seconds are arguments, because a SECONDS variable in
# the environment is bash's own timer. The rows run as:
#   S1  void-sprites100k bevy-sprites100k, then bevy-sprites100k4x4 and base#4 (void's 4x4 texture); FT_FRAMES (600) frames of
#       trace.sh on the first pair, once (FT_FRAMES under 300 leaves frameTrace.py no complete frame to report)
#   S2  base noswitch slots4 (BENCH_TEXTURES=4, spriteVariantAb.sh) and void-mixed100k bevy-mixed100k
#   U2  void-uiDefault bevy-uiDefault
#   T3  the six text arms of run.sh, only when named
# run.sh and spriteVariantAb.sh each rotate their arms by round. The last block gives each arm's median over the rounds.
set -eu
ROUNDS="$1"; SECS="$2"
HERE="$(cd "$(dirname "$0")" && pwd)"
: "${BEVY:?window.sh needs BEVY, the Bevy checkout}"
export WARM=$(( SECS > 20 ? 10 : SECS / 3 ))
OUT="$PWD/out/window"
mkdir -p "$OUT"
LOG="$OUT/results.log"
: > "$LOG"
started=$(date +%s)
step() { echo "-- $*" >&2; "$@" >> "$LOG" 2>&1 || { echo "window.sh: failed: $*" >&2; tail -5 "$LOG" >&2; exit 1; }; }

ROWS="${3:-S1 S2 U2}"
for row in $ROWS; do
	case "$row" in
	S1)
		step sh "$HERE/run.sh" "$ROUNDS" "$SECS" void-sprites100k bevy-sprites100k bevy-sprites100k4x4
		step sh "$HERE/trace.sh" void-sprites100k bevy-sprites100k
		step sh "$HERE/../spriteVariantAb.sh" "$ROUNDS" "$SECS" 100000 base#4 ;;
	S2)
		step sh "$HERE/run.sh" "$ROUNDS" "$SECS" void-mixed100k bevy-mixed100k
		( export BENCH_TEXTURES=4; step sh "$HERE/../spriteVariantAb.sh" "$ROUNDS" "$SECS" 100000 base noswitch slots4 ) ;;
	U2)
		step sh "$HERE/run.sh" "$ROUNDS" "$SECS" void-uiDefault bevy-uiDefault ;;
	T3)
		step sh "$HERE/run.sh" "$ROUNDS" "$SECS" void-manyGlyphs bevy-manyGlyphs void-manyGlyphsRecompute bevy-manyGlyphsRecompute void-textPipeline bevy-textPipeline ;;
	S1fs)
		step sh "$HERE/run.sh" "$ROUNDS" "$SECS" void-sprites100k bevy-sprites100k
		step sh "$HERE/../spriteVariantAb.sh" "$ROUNDS" "$SECS" 100000 base bevyfs ;;
	*) echo "window.sh: unknown row $row (S1, S1fs, S2, U2, T3)" >&2; exit 2 ;;
	esac
done

echo
echo "SUMMARY window rounds=$ROUNDS seconds=$SECS wall_s=$(( $(date +%s) - started ))"
awk '
function median(a, n,   i, j, t) {
	for (i = 2; i <= n; i++) { t = a[i]; for (j = i - 1; j >= 1 && a[j] > t; j--) a[j + 1] = a[j]; a[j + 1] = t }
	return n % 2 ? a[(n + 1) / 2] : (a[n / 2] + a[n / 2 + 1]) / 2
}
/^RESULT / {
	arm = $3
	if (!(arm in seen)) { seen[arm] = 1; order[++arms] = arm }
	if ($4 == "summary:") { failed[arm]++; next }
	for (i = 4; i < NF; i += 2) { key[$i] = $(i + 1) }
	n[arm]++
	cpu[arm, n[arm]] = key["cpu_ms"]; gpu[arm, n[arm]] = key["gpu_ms"]; busy[arm, n[arm]] = key["busy_ms"]
	wall[arm, n[arm]] = key["wall_ms"]; peak[arm, n[arm]] = key["peak_mb"]
}
END {
	printf "%-22s %6s %9s %9s %9s %9s %8s\n", "arm", "rounds", "cpu_ms", "gpu_ms", "busy_ms", "wall_ms", "peak_mb"
	for (k = 1; k <= arms; k++) {
		arm = order[k]; m = n[arm]
		if (m == 0) { printf "%-22s no result (%d failed)\n", arm, failed[arm]; continue }
		for (r = 1; r <= m; r++) { c[r] = cpu[arm, r]; g[r] = gpu[arm, r]; b[r] = busy[arm, r]; w[r] = wall[arm, r]; p[r] = peak[arm, r] }
		printf "%-22s %6d %9.3f %9.3f %9.3f %9.3f %8.1f\n", arm, m, median(c, m), median(g, m), median(b, m), median(w, m), median(p, m)
	}
}' "$LOG"
echo "trace.sh, as printed"
grep -A8 '^== ' "$LOG" | head -40
