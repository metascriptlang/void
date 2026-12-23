import { Vec3 } from "../../math/math3d";
import { Vec4f, vec2i, vec2u, vec4f } from "../../shader/std";

export const PRIME_X: uint32 = 501125321;
export const PRIME_Y: uint32 = 1136930381;
export const PRIME_Z: uint32 = 1720413743;
export const PRIME_W: uint32 = 1066037191;
export const SHEET_SALT_1: uint32 = 0x68E31DA4;
export const SHEET_SALT_2: uint32 = 0xB5297A4D;
// A lattice coordinate is hashed modulo 2^16, so a drift's whole cells fit a float exactly.
export const LATTICE_MASK: uint32 = 0xFFFF;
const LATTICE_PERIOD: float64 = 65536.0;
// A hash byte to [-1, 1].
export const BYTE_UNIT: float32 = 0.00784313725490196;

// The offset of a drifting field in the skewed lattice: its whole cells modulo 2^16 and the rest
// in [0, 1). Built on the CPU by noiseDrift, the same for every sample of a step.
export struct NoiseDrift {
	cell: Vec4f;
	fraction: Vec4f;
}

@inline export function fade(d: float32): float32 {
	const inner: float32 = d * 6.0 - 15.0;
	const middle: float32 = d * inner + 10.0;
	return d * d * d * middle;
}

@inline export function bitsOf(v: float32): uint32 {
	return vec2u(vec2i(v as int32, 0)).x;
}

// The drift of a field moved by (x, y, z, w) input units, skewed and split in float64.
export function noiseDrift(x: float64, y: float64, z: float64, w: float64): NoiseDrift {
	const skew: float64 = (x + y + z) * -0.1666667 + w * -0.5;
	const s: float64[4] = [x + skew, y + skew, z + skew, (x + y + z + w) * 0.5];
	let cell: float32[4] = [0.0, 0.0, 0.0, 0.0];
	let fraction: float32[4] = [0.0, 0.0, 0.0, 0.0];
	for (let k = 0; k < 4; k++) {
		const whole: float64 = Math.floor(s[k]);
		fraction[k] = Math.min(s[k] - whole, 0.99999994) as float32;
		cell[k] = (whole - Math.floor(whole / LATTICE_PERIOD) * LATTICE_PERIOD) as float32;
	}
	return {
		cell: vec4f(cell[0], cell[1], cell[2], cell[3]),
		fraction: vec4f(fraction[0], fraction[1], fraction[2], fraction[3]),
	};
}

// Godot's TIME * noise_speed (xyz) and TIME * noise_speed_random (w) as the drift of a step, in
// float64 so it keeps its bits however long the system runs.
export function turbulenceDrift(time: float64, speed: Vec3, speedRandom: float32): NoiseDrift {
	return noiseDrift(time * speed.x, time * speed.y, time * speed.z, time * speedRandom);
}
