import {
	Vec2f, Vec4f, abs, clamp, exp, max, min, pow, sign, sqrt, vec2f, vec4f,
} from "../../shader/std";
import { roundedRectDistance, cornerRadius, coverageFromDistance } from "./shapes";

// GPUI's error function (shaders.wgsl:325), rational form; its polynomial error is orders below
// one 8-bit level. Mirrored in sdf.ms as erfApprox, where the coverage oracle judges the integral.
export function erfApprox(x: float32): float32 {
	const s = sign(x);
	const a = abs(x);
	const r1 = 1.0 + (0.278393 + (0.230389 + (0.000972 + 0.078108 * a) * a) * a) * a;
	const r2 = r1 * r1;
	return s - s / (r2 * r2);
}

// The Gaussian pdf, GPUI's gaussian.
export function gaussianPdf(x: float32, sigma: float32): float32 {
	return exp(-(x * x) / (2.0 * sigma * sigma)) / (sqrt(6.283185307179586) * sigma);
}

// One side's half-extent at |y|: the core width plus the chord the corner circle still covers at
// that height, GPUI's curved per side, where GPUI symmetrises to the point's quadrant.
export function scanlineHalf(hx: float32, hy: float32, ay: float32, r: float32): float32 {
	const dy = ay - (hy - r);
	const under = r * r - dy * dy;
	const chord = dy > 0.0 && under > 0.0 ? sqrt(under) : r;
	return hx - r + chord;
}

// The Gaussian-blurred rounded rect, GPUI's fs_shadow integral: a closed-form CDF difference
// along x (erfApprox) and four midpoint samples along y over the kernel's 3-sigma window clamped
// to the box. Judged against the kernel-integral oracle within 0.02 (worst measured 0.0078).
export function blurredCoverage(c: Vec2f, half: Vec2f, rr: Vec4f, sigma: float32): float32 {
	const low = c.y - half.y;
	const high = c.y + half.y;
	const start = clamp(-3.0 * sigma, low, high);
	const end = clamp(3.0 * sigma, low, high);
	const stepY = (end - start) / 4.0;
	const k = sqrt(0.5) / sigma;
	let acc: float32 = 0.0;
	let y = start + stepY * 0.5;
	for (let i = 0; i < 4; i++) {
		const scanY = c.y - y;
		const ay = abs(scanY);
		const wL = scanlineHalf(half.x, half.y, ay, scanY < 0.0 ? rr.x : rr.w);
		const wR = scanlineHalf(half.x, half.y, ay, scanY < 0.0 ? rr.y : rr.z);
		const hi = 0.5 + 0.5 * erfApprox((c.x + wL) * k);
		const lo = 0.5 + 0.5 * erfApprox((c.x - wR) * k);
		acc += (hi - lo) * gaussianPdf(y, sigma) * stepY;
		y += stepY;
	}
	return acc;
}

// The blur is applied by evaluating at p - offset, GPUI's CPU-side bounds offset as one
// subtraction; sigma <= 0 is the hard shadow.
export function shadowCoverage(
	p: Vec2f,
	half: Vec2f,
	radii: Vec4f,
	offset: Vec2f,
	sigma: float32,
	aa: float32,
): float32 {
	const rr = clamp(radii, vec4f(0.0), vec4f(min(half.x, half.y)));
	const c = p - offset;
	let coverage: float32 = 0.0;
	if (sigma <= 0.0) {
		coverage = coverageFromDistance(roundedRectDistance(c, half, cornerRadius(c, rr)), aa);
	} else {
		coverage = blurredCoverage(c, half, rr, sigma);
	}
	return coverage;
}

// Raph Levien's closed form for a blurred rounded rect, GPUI's prepare_blurred_rounded_rect
// (shaders.wgsl:1068 @a923622), set up once a vertex: x the corner radius the blur leaves, y the
// superellipse's exponent, z half the peak, w what the ends draw in, off the width when negative
// and off the height when positive.
export function cardBlur(size: Vec2f, radius: float32, sigma: float32): Vec4f {
	const s = sigma * 1.4142135623730951;
	const most = min(size.x, size.y) * 0.5;
	const inner = min(sqrt(radius * radius + 1.3225 * s * s), most);
	const outer = min(sqrt(radius * radius + 4.0 * s * s), most);
	const reach = size * (0.5 / s);
	const ends = 1.25 * s * (exp(-(reach.x * reach.x)) - exp(-(reach.y * reach.y)));
	const longest = max(size.x + min(ends, 0.0), size.y - max(ends, 0.0));
	const peak = 0.5 * erfApprox((longest - 0.5 * radius) * 0.5 / s);
	return vec4f(outer, 2.0 * outer / inner, peak, ends);
}

// The share of the closed form in a shadow: 1 where it stays within 0.02 of the exact blur, 0 for a
// pill, a circle or a wide blur, where it is up to 0.085 off and the four samples are nearer. The
// share fades between them, so a radius or a blur that animates across moves no pixel at once.
export function cardBlurShare(size: Vec2f, radius: float32, sigma: float32): float32 {
	if (sigma <= 0.0) {
		return 0.0;
	}
	const short = min(size.x, size.y);
	return clamp(short / sigma - 4.0, 0.0, 1.0) *
		clamp((short * 0.5 - radius) / sigma, 0.0, 1.0);
}

// GPUI's blurred_rounded_rect over what cardBlur set up.
export function cardBlurCoverage(c: Vec2f, size: Vec2f, blur: Vec4f, sigma: float32): float32 {
	const k = 0.7071067811865476 / sigma;
	const drawn = vec2f(size.x + min(blur.w, 0.0), size.y - max(blur.w, 0.0));
	const q = abs(c) - (drawn * 0.5 - vec2f(blur.x));
	const past = max(q, vec2f(0.0));
	let far = past.x + past.y;
	if (past.x > 0.0 && past.y > 0.0) {
		far = pow(pow(past.x, blur.y) + pow(past.y, blur.y), 1.0 / blur.y);
	}
	const d = far + min(max(q.x, q.y), 0.0) - blur.x;
	return blur.z * (erfApprox(k * (min(size.x, size.y) + d)) - erfApprox(k * d));
}
