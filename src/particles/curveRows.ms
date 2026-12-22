// The arithmetic of one curve segment and of one gradient key pair, as vec4 rows in the shader
// vocabulary, so T0's curves (curve.ms) and the GPU target's kernels (gpuExecutor.ms) evaluate
// them from one source (ledger ~/metascript/.wt/traces/void-particles/gpu-executor.md R6: curves
// as their exact segment table on the GPU, not Unity's baked texture, so the two targets agree).

import { Vec3f, Vec4f, abs, max, pow, sign, vec3f } from "../shader/std";

// A segment's kind, in row A's z.
export const SEGMENT_CUBIC: float32 = 0.0;
export const SEGMENT_STEP: float32 = 1.0;
export const SEGMENT_BEZIER: float32 = 2.0;
export const BEZIER_STEPS: int32 = 24;

// GradientMode and ParticleColorSpace (curve.ms) as table numbers.
export const GRADIENT_BLEND: float32 = 0.0;
export const GRADIENT_FIXED: float32 = 1.0;
export const GRADIENT_PERCEPTUAL: float32 = 2.0;
export const SPACE_LINEAR: float32 = 1.0;

function bezier1(p0: float32, p1: float32, p2: float32, p3: float32, u: float32): float32 {
	const v: float32 = 1.0 - u;
	return v * v * v * p0 + 3.0 * v * v * u * p1 + 3.0 * v * u * u * p2 + u * u * u * p3;
}

export function cubicValue(b: Vec4f, s: float32): float32 {
	return ((b.x * s + b.y) * s + b.z) * s + b.w;
}

// The segment holding `t`, from its rows: A (t0, invSpan, kind, x1), B the cubic in the local s
// (a, b, c, d), C the weighted Bezier's (x2, y1, y2, y3) whose x is solved for s by bisection (x
// is monotonic for weights in 0..1). A step holds d.
export function segmentValue(a: Vec4f, b: Vec4f, c: Vec4f, t: float32): float32 {
	const s: float32 = (t - a.x) * a.y;
	if (a.z == SEGMENT_STEP) { return b.w; }
	if (a.z == SEGMENT_BEZIER) {
		let low: float32 = 0.0;
		let high: float32 = 1.0;
		for (let i = 0; i < BEZIER_STEPS; i++) {
			const mid: float32 = (low + high) * 0.5;
			if (bezier1(0.0, a.w, c.x, 1.0, mid) < s) { low = mid; } else { high = mid; }
		}
		return bezier1(b.w, c.y, c.z, c.w, (low + high) * 0.5);
	}
	return cubicValue(b, s);
}

// The sRGB transfer of one channel (math3d.ms srgbToLinear and linearToSrgb); the pow operand is
// clamped at 0 only so a branch the select discards stays defined.
export function channelToLinear(v: float32): float32 {
	return v <= 0.04045 ? v * 0.0773993808 : pow(max(v * 0.9478672986 + 0.0521327014, 0.0), 2.4);
}

export function channelToSrgb(v: float32): float32 {
	return v <= 0.0031308 ? v * 12.92 : 1.055 * pow(max(v, 0.0), 0.41666) - 0.055;
}

function toLinear(c: Vec3f): Vec3f {
	return vec3f(channelToLinear(c.x), channelToLinear(c.y), channelToLinear(c.z));
}

function cubeRoot(v: float32): float32 {
	return sign(v) * pow(abs(v), 0.333333343);
}

function unit(v: float32): float32 {
	return v < 0.0 ? 0.0 : v > 1.0 ? 1.0 : v;
}

// Oklab mix of two sRGB colours, Unity's PerceptualBlend.
function oklabMix(x: Vec3f, y: Vec3f, u: float32): Vec3f {
	const a = toLinear(x);
	const b = toLinear(y);
	const ra: float32 = cubeRoot(0.4122214708 * a.x + 0.5363325363 * a.y + 0.0514459929 * a.z);
	const rm: float32 = cubeRoot(0.2119034982 * a.x + 0.6806995451 * a.y + 0.1073969566 * a.z);
	const rs: float32 = cubeRoot(0.0883024619 * a.x + 0.2817188376 * a.y + 0.6299787005 * a.z);
	const qa: float32 = cubeRoot(0.4122214708 * b.x + 0.5363325363 * b.y + 0.0514459929 * b.z);
	const qm: float32 = cubeRoot(0.2119034982 * b.x + 0.6806995451 * b.y + 0.1073969566 * b.z);
	const qs: float32 = cubeRoot(0.0883024619 * b.x + 0.2817188376 * b.y + 0.6299787005 * b.z);
	const lx: float32 = 0.2104542553 * ra + 0.7936177850 * rm - 0.0040720468 * rs;
	const ly: float32 = 1.9779984951 * ra - 2.4285922050 * rm + 0.4505937099 * rs;
	const lz: float32 = 0.0259040371 * ra + 0.7827717662 * rm - 0.8086757660 * rs;
	const mx: float32 = 0.2104542553 * qa + 0.7936177850 * qm - 0.0040720468 * qs;
	const my: float32 = 1.9779984951 * qa - 2.4285922050 * qm + 0.4505937099 * qs;
	const mz: float32 = 0.0259040371 * qa + 0.7827717662 * qm - 0.8086757660 * qs;
	const L: float32 = lx + (mx - lx) * u;
	const A: float32 = ly + (my - ly) * u;
	const B: float32 = lz + (mz - lz) * u;
	const l0: float32 = L + 0.3963377774 * A + 0.2158037573 * B;
	const m0: float32 = L - 0.1055613458 * A - 0.0638541728 * B;
	const s0: float32 = L - 0.0894841775 * A - 1.2914855480 * B;
	const l: float32 = l0 * l0 * l0;
	const m: float32 = m0 * m0 * m0;
	const s: float32 = s0 * s0 * s0;
	return vec3f(
		unit(channelToSrgb(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s)),
		unit(channelToSrgb(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s)),
		unit(channelToSrgb(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s)),
	);
}

// Two colour keys mixed `u` of the way, by the gradient's mode (Blend or PerceptualBlend) and
// colour space; Fixed never mixes, its caller takes the right key.
export function keyColorMix(x: Vec3f, y: Vec3f, u: float32, mode: float32, space: float32): Vec3f {
	if (mode == GRADIENT_PERCEPTUAL) { return oklabMix(x, y, u); }
	if (space != SPACE_LINEAR) {
		return vec3f(x.x + (y.x - x.x) * u, x.y + (y.y - x.y) * u, x.z + (y.z - x.z) * u);
	}
	const a = toLinear(x);
	const b = toLinear(y);
	return vec3f(
		channelToSrgb(a.x + (b.x - a.x) * u), channelToSrgb(a.y + (b.y - a.y) * u),
		channelToSrgb(a.z + (b.z - a.z) * u),
	);
}
