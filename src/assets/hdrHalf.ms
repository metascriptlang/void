// Void Asset — half floats, the texels a float image keeps. Every backend filters rgba16float, and
// WebGL2 does not filter 32-bit floats (glTexStorage2D, OpenGL ES 3.0), so a file of either is kept as
// halves, as three.js keeps them by default (HDRLoader.js:41, EXRLoader.js:114 @61de141).

export const HALF_ONE: uint16 = 0x3C00;

const SIGN: int32 = 0x8000;
const EXPONENT: int32 = 0x7C00;
const FRACTION: int32 = 0x03FF;
const LARGEST: int32 = 0x7BFF;

// What one step of the fraction is worth, by the exponent.
const STEPS: readonly float32[] = [
	5.9604644775390625e-8, 5.9604644775390625e-8, 1.1920928955078125e-7, 2.384185791015625e-7, 4.76837158203125e-7,
	9.5367431640625e-7, 0.0000019073486328125, 0.000003814697265625, 0.00000762939453125, 0.0000152587890625,
	0.000030517578125, 0.00006103515625, 0.0001220703125, 0.000244140625, 0.00048828125, 0.0009765625, 0.001953125,
	0.00390625, 0.0078125, 0.015625, 0.03125, 0.0625, 0.125, 0.25, 0.5, 1.0, 2.0, 4.0, 8.0, 16.0, 32.0, 64.0,
];

// The nearest half, ties to even (Imath half.h). What is past the largest half is the largest, as in
// three.js (DataUtils.js:93-104 @61de141), and a NaN is 0: one such texel would spread through every
// filtered sample and through a whole environment bake. No bit of the float is looked at: the cast of a
// JavaScript build keeps module state (void2d/floatBits.jms), which a pool task may not touch.
export function halfOf(value: float32): uint16 {
	if (value != value) { return 0; }
	const sign: int32 = value < 0.0 ? SIGN : 0;
	const size: float32 = value < 0.0 ? -value : value;
	if (size >= 65520.0) { return (sign | LARGEST) as uint16; }
	let steps: float32 = size * (16777216.0 as float32);
	let doubled: int32 = 0;
	if (steps >= 67108864.0) { steps = steps * (0.0000152587890625 as float32); doubled += 16; }
	if (steps >= 262144.0) { steps = steps * (0.00390625 as float32); doubled += 8; }
	if (steps >= 16384.0) { steps = steps * (0.0625 as float32); doubled += 4; }
	if (steps >= 4096.0) { steps = steps * (0.25 as float32); doubled += 2; }
	if (steps >= 2048.0) { steps = steps * (0.5 as float32); doubled += 1; }
	const whole: int32 = steps as int32;
	const rest: float32 = steps - (whole as float32);
	const up: int32 = rest > 0.5 || (rest == 0.5 && (whole & 1) != 0) ? 1 : 0;
	return (sign | (doubled * 1024 + whole + up)) as uint16;
}

// The same of the 32 bits of a float.
export function halfOfBits(bits: uint32): uint16 {
	const size: uint32 = bits & 0x7FFFFFFF;
	if (size > 0x7F800000) { return 0; }
	const sign: int32 = (bits >> 31) != 0 ? SIGN : 0;
	if (size >= 0x477FF000) { return (sign | LARGEST) as uint16; }
	if (size >= 0x38800000) {
		const rounded: uint32 = (size - 0x38000000 + 0xFFF + ((size >> 13) & 1)) >> 13;
		return (sign | (rounded as int32)) as uint16;
	}
	const exponent: uint32 = size >> 23;
	if (exponent < 101) { return sign as uint16; }
	const shift: uint32 = 126 - exponent;
	const mantissa: uint32 = 0x800000 | (size & 0x7FFFFF);
	const half: uint32 = (1 as uint32) << (shift - 1);
	const rounded: uint32 = (mantissa + half - 1 + ((mantissa >> shift) & 1)) >> shift;
	return (sign | (rounded as int32)) as uint16;
}

export function floatOf(half: uint16): float32 {
	const bits = half as int32;
	const exponent: int32 = (bits & EXPONENT) >> 10;
	const steps: int32 = (bits & FRACTION) + (exponent == 0 ? 0 : 1024);
	const size: float32 = (steps as float32) * STEPS[exponent];
	return (bits & SIGN) != 0 ? -size : size;
}

// The 32 bits of the float a finite half is.
export function floatBitsOf(half: uint16): uint32 {
	const bits = half as int32;
	const sign: uint32 = (bits & SIGN) != 0 ? 0x80000000 : 0;
	let exponent: int32 = (bits & EXPONENT) >> 10;
	let fraction: int32 = bits & FRACTION;
	if (exponent == 0) {
		if (fraction == 0) { return sign; }
		exponent = 1;
		while ((fraction & 1024) == 0) { fraction = fraction * 2; exponent--; }
	}
	return sign | (((exponent + 112) as uint32) << 23) | (((fraction & FRACTION) as uint32) << 13);
}

// A half read from a file, by the rule of halfOf.
@inline
export function finite(half: uint16): uint16 {
	const bits = half as int32;
	if ((bits & EXPONENT) != EXPONENT) { return half; }
	return (bits & FRACTION) != 0 ? 0 : ((bits & SIGN) | LARGEST) as uint16;
}

function encoded(linear: float32): float32 {
	return linear <= 0.0031308
		? linear * (12.92 as float32)
		: (1.055 * Math.pow(linear as float64, 1.0 / 2.4) - 0.055) as float32;
}

// `halves` as Void's shaders take a colour texel: sRGB-encoded and not multiplied by its alpha, which is how
// an 8-bit image is stored. The curve goes on past 1, as linearToSrgb and srgbToLinear do
// (void3d/shader3d.ms), so light brighter than white survives. A file holds linear light, and an EXR's
// colour is multiplied by its alpha (OpenEXR, "Technical Introduction", premultiplied channels).
export function encodedHalves(halves: Readonly<Span<uint16>>): uint16[] {
	const curve: uint16[] = new Array<uint16>(65536);
	for (let i: int32 = 0; i < 65536; i++) { curve[i] = halfOf(encoded(floatOf(i as uint16))); }
	const out: uint16[] = new Array<uint16>(halves.length);
	for (let i: int32 = 0; i + 3 < halves.length; i += 4) {
		const alpha: float32 = floatOf(halves[i + 3]);
		const clear = alpha > 0.0 && alpha < 1.0;
		for (let k: int32 = i; k < i + 3; k++) {
			out[k] = clear ? halfOf(encoded(floatOf(halves[k]) / alpha)) : curve[halves[k] as int32];
		}
		out[i + 3] = halves[i + 3];
	}
	return out;
}
