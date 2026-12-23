export function wordOf(bits: float64): int32 {
	return (bits >= 2147483648.0 ? bits - 4294967296.0 : bits) as int32;
}

export function uint32Bits(w: int32): uint32 {
	const wide = w as int64;
	return (wide < (0 as int64) ? wide + (0x100000000 as int64) : wide) as uint32;
}

function powerOfTwo(n: int32): float64 {
	let x = 1.0;
	for (let i: int32 = 0; i < n; i++) { x = x * 2.0; }
	for (let i: int32 = 0; i > n; i--) { x = x / 2.0; }
	return x;
}

function roundEven(x: float64): float64 {
	const below = Math.floor(x);
	const rest = x - below;
	if (rest != 0.5) { return rest < 0.5 ? below : below + 1.0; }
	return Math.floor(below / 2.0) * 2.0 == below ? below : below + 1.0;
}

export function f32Bits(v: float64): float64 {
	if (v == 0.0) { return 0.0; }
	const sign = v < 0.0 ? 2147483648.0 : 0.0;
	let a = v < 0.0 ? -v : v;
	let e: int32 = 0;
	while (a >= 2.0) {
		a = a / 2.0;
		e++;
	}
	while (a < 1.0) {
		a = a * 2.0;
		e--;
	}
	const field = e >= -126 ?
		((e + 127) as float64) * 8388608.0 + roundEven((a - 1.0) * 8388608.0) :
		roundEven(a * powerOfTwo(e + 149));
	return field >= 2139095040.0 ? -1.0 : sign + field;
}
