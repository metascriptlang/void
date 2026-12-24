export function median(samples: Readonly<Span<float64>>): float64 {
	let sorted: Vec<float64> = [...samples];
	sorted.sortBy((a: float64, b: float64): number => a - b);
	return sorted[(sorted.length as int32) / 2];
}

export function windowMedian(samples: Readonly<Span<float64>>, from: int32): float64 {
	let window: Vec<float64> = [];
	for (let i = from; i < (samples.length as int32); i++) { window.push(samples[i]); }
	if (window.length == 0) { return 0.0; }
	return median(window);
}
