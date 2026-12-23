// WGSL saturates a float out of the integer range, GLSL leaves the result undefined.
export function int32Of(x: float32): int32 {
	if (!(x >= -2147483648.0 && x < 2147483648.0)) {
		unreachable("an int vector of a float: it is not finite, or outside the int32 range");
	}
	return x as int32;
}

// WGSL converts between i32 and u32 by their bits; MetaScript's `as` checks the range instead.
export function int32Bits(u: uint32): int32 {
	const wide = u as int64;
	return (wide > (0x7FFFFFFF as int64) ? wide - (0x100000000 as int64) : wide) as int32;
}

export function uint32Bits(i: int32): uint32 {
	const wide = i as int64;
	return (wide < (0 as int64) ? wide + (0x100000000 as int64) : wide) as uint32;
}

export function finite(x: float32): float32 {
	if (!(Math.abs(x) <= 3.4028234663852886e38)) {
		unreachable("modf and frexp: an infinity or NaN has no result the targets agree on");
	}
	return x;
}

export function highestBit(x: uint32): int32 {
	let rest = x;
	let at = -1;
	while (rest != 0) {
		at += 1;
		rest = rest >> 1;
	}
	return at;
}

export function lowestBit(x: uint32): int32 {
	if (x == 0) { return -1; }
	let rest = x;
	let at = 0;
	while ((rest & 1) == 0) {
		at += 1;
		rest = rest >> 1;
	}
	return at;
}

// floor(log2(a)) of a positive finite a, corrected for log2's rounding at a power of two.
export function binaryExponent(a: float64): float64 {
	let e = Math.floor(Math.log2(a));
	if (Math.pow(2.0, e) > a) { e -= 1.0; }
	if (Math.pow(2.0, e + 1.0) <= a) { e += 1.0; }
	return e;
}

// IEEE binary32 by arithmetic, as halfBits is binary16. WGSL leaves the bits of an infinity or NaN
// indeterminate, so the oracle refuses both ways.
export function floatToBits(x: float32): uint32 {
	if (!(Math.abs(x) <= 3.4028234663852886e38)) {
		unreachable("bitcast: an infinity or NaN has no defined bits in WGSL");
	}
	const sign: uint32 = x < 0.0 || (x == 0.0 && 1.0 / x < 0.0) ? 0x80000000 : 0;
	const a = Math.abs(x) as float64;
	if (a < 1.1754943508222875e-38) { return sign | ((a * Math.pow(2.0, 149.0)) as uint32); }
	const e = binaryExponent(a);
	const fraction = (a / Math.pow(2.0, e) - 1.0) * 8388608.0;
	return sign | (((e + 127.0) as uint32) << 23) | (fraction as uint32);
}

export function bitsToFloat(bits: uint32): float32 {
	const exponent = (bits >> 23) & 255;
	if (exponent == 255) {
		unreachable("bitcast: bits of an infinity or NaN are indeterminate in WGSL");
	}
	const fraction = (bits & 0x7FFFFF) as float64;
	const magnitude = exponent == 0 ? fraction * Math.pow(2.0, -149.0) :
		(1.0 + fraction / 8388608.0) * Math.pow(2.0, (exponent as float64) - 127.0);
	return (bits & 0x80000000) != 0 ? -magnitude as float32 : magnitude as float32;
}

// WGSL's data packing: component 0 in the low bits, a normalized value ⌊0.5 + scale * clamp⌋ as the
// specification defines it. A NaN has no defined packing, so the oracle refuses it.
export function packedUnorm(x: float32, scale: float32): uint32 {
	if (x != x) { unreachable("a pack of NaN is indeterminate"); }
	return Math.floor(0.5 + scale * Math.min(1.0, Math.max(0.0, x))) as uint32;
}

export function packedSnorm(x: float32, scale: float32, mask: uint32): uint32 {
	if (x != x) { unreachable("a pack of NaN is indeterminate"); }
	const n = Math.floor(0.5 + scale * Math.min(1.0, Math.max(-1.0, x)));
	return uint32Bits(n as int32) & mask;
}

function signedField(bits: uint32, width: uint32): int32 {
	const field = bits & ((1 << width) - 1);
	return int32Bits(field >= (1 << (width - 1)) ? field | (0xFFFFFFFF << width) : field);
}

export function unorm(bits: uint32, width: uint32, shift: uint32): float32 {
	const top = (1 << width) - 1;
	return ((bits >> shift) & top) as float32 / (top as float32);
}

export function snorm(bits: uint32, width: uint32, shift: uint32): float32 {
	const top = (1 << (width - 1)) - 1;
	return Math.max(
		signedField(bits >> shift, width) as float32 / (top as float32), -1.0) as float32;
}

function nearestEven(x: float64): float64 {
	const down = Math.floor(x);
	const rest = x - down;
	return rest > 0.5 || (rest == 0.5 && down % 2.0 == 1.0) ? down + 1.0 : down;
}

// IEEE binary16 by arithmetic, rounding to nearest even. A component the format cannot hold
// (|x| >= 65520, NaN) has no defined pack in WGSL, so the oracle refuses it.
export function halfBits(x: float32): uint32 {
	if (!(Math.abs(x) < 65520.0)) { unreachable("pack2x16float: a component outside f16's range"); }
	const sign: uint32 = x < 0.0 || (x == 0.0 && 1.0 / x < 0.0) ? 0x8000 : 0;
	const a = Math.abs(x) as float64;
	if (a < 0.00006103515625) { return sign | (nearestEven(a * 16777216.0) as uint32); }
	let e = binaryExponent(a);
	let fraction = nearestEven((a / Math.pow(2.0, e) - 1.0) * 1024.0);
	if (fraction == 1024.0) {
		e += 1.0;
		fraction = 0.0;
	}
	return sign | (((e + 15.0) as uint32) << 10) | (fraction as uint32);
}

export function halfValue(bits: uint32): float32 {
	const exponent = (bits >> 10) & 31;
	if (exponent == 31) { unreachable("unpack2x16float: an infinity or NaN component"); }
	const fraction = (bits & 1023) as float64;
	const magnitude = exponent == 0 ? fraction / 16777216.0 :
		(1.0 + fraction / 1024.0) * Math.pow(2.0, (exponent as float64) - 15.0);
	return (bits & 0x8000) != 0 ? -magnitude as float32 : magnitude as float32;
}
