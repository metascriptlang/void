@inline export function minFour(a: float32, b: float32, c: float32, d: float32): float32 {
	let out: float32 = a < b ? a : b;
	if (c < out) { out = c; }
	if (d < out) { out = d; }
	return out;
}

@inline export function maxFour(a: float32, b: float32, c: float32, d: float32): float32 {
	let out: float32 = a > b ? a : b;
	if (c > out) { out = c; }
	if (d > out) { out = d; }
	return out;
}
