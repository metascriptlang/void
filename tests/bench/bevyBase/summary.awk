# Reads the probe lines of one run on stdin (warm seconds skipped: -v warm=8) and prints the median
# per-frame CPU ms, GPU ms and frame wall ms over the remaining seconds, then the seconds counted and the peak phys_footprint (peak_mb, cumulative: its last value).
#   awk -v warm=8 -f summary.awk run.log
function median(a, n,   i, j, t) {
	for (i = 2; i <= n; i++) { t = a[i]; for (j = i - 1; j >= 1 && a[j] > t; j--) a[j + 1] = a[j]; a[j + 1] = t }
	return n % 2 ? a[(n + 1) / 2] : (a[n / 2] + a[n / 2 + 1]) / 2
}
/text in it draws nothing/ { noFont = 1 }
/^probe / {
	for (i = 2; i <= NF; i++) { split($i, kv, "="); v[kv[1]] = kv[2] }
	t = v["t"] + 0
	if (t > warm && pf > 0 && v["frames"] - pf > 0) {
		frames = v["frames"] - pf
		n++
		cpu[n] = (v["cpu_ms"] - pc) / frames
		gpu[n] = (v["gpu_ms"] - pg) / frames
		busy[n] = (v["busy_ms"] - pb) / frames
		wall[n] = 1000.0 / frames
		drawable = v["drawable"]
		peak = v["peak_mb"]
	}
	pf = v["frames"]; pc = v["cpu_ms"]; pg = v["gpu_ms"]; pb = v["busy_ms"]
}
END {
	if (noFont) { print "summary: the font did not load, so no text was drawn" > "/dev/stderr"; exit 1 }
	if (n == 0) { print "summary: no probe seconds after the warm-up" > "/dev/stderr"; exit 1 }
	printf "n %d cpu_ms %.4f gpu_ms %.4f busy_ms %.4f wall_ms %.4f drawable %s peak_mb %s\n", n, median(cpu, n), median(gpu, n), median(busy, n), median(wall, n), drawable, peak
}
