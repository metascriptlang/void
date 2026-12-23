import { cosf, sinf } from "../scalar";
import { Mat4, multiplyAffine, scaling } from "./mat4";

const LUMA_RED: float32 = 0.212671;
const LUMA_GREEN: float32 = 0.71516;
const LUMA_BLUE: float32 = 0.072169;

// h3d.Matrix.colorSaturate: a colour is the row vec4(rgb, 1) times the matrix.
export function colorSaturated(this m: Mat4, amount: float32): Mat4 {
	const one: float32 = 1.0;
	const keep: float32 = amount + one;
	const drop: float32 = one - keep;
	const r: float32 = drop * LUMA_RED;
	const g: float32 = drop * LUMA_GREEN;
	const b: float32 = drop * LUMA_BLUE;
	const saturation: Mat4 = {
		m11: r + keep, m12: r, m13: r, m14: 0.0,
		m21: g, m22: g + keep, m23: g, m24: 0.0,
		m31: b, m32: b, m33: b + keep, m34: 0.0,
		m41: 0.0, m42: 0.0, m43: 0.0, m44: 1.0,
	};
	return m.multiplyAffine(saturation);
}

const SQRT_ONE_THIRD: float32 = 0.57735026918962576;

export function colorHueShifted(this m: Mat4, hue: float32): Mat4 {
	if (hue == 0.0) { return m; }
	const c: float32 = cosf(-hue);
	const s: float32 = sinf(-hue) * SQRT_ONE_THIRD;
	const shared: float32 = (1.0 - c) / 3.0;
	const rotation: Mat4 = {
		m11: c + shared, m12: shared - s, m13: shared + s, m14: 0.0,
		m21: shared + s, m22: c + shared, m23: shared - s, m24: 0.0,
		m31: shared - s, m32: shared + s, m33: c + shared, m34: 0.0,
		m41: 0.0, m42: 0.0, m43: 0.0, m44: 1.0,
	};
	return m.multiplyAffine(rotation);
}

export function colorContrasted(this m: Mat4, contrast: float32): Mat4 {
	const keep: float32 = contrast + 1.0;
	const shift: float32 = -contrast * 0.5;
	const contrastMatrix: Mat4 = {
		...scaling(keep, keep, keep),
		m41: shift, m42: shift, m43: shift,
	};
	return m.multiplyAffine(contrastMatrix);
}

export function colorLightened(this m: Mat4, lightness: float32): Mat4 {
	return {
		...m,
		m41: m.m41 + lightness, m42: m.m42 + lightness, m43: m.m43 + lightness,
	};
}

function channelOf(color: uint32, shift: uint32): float32 {
	return ((color >> shift) & 0xFF) as float32 / 255.0;
}

// `color` is 0xRRGGBB; the result mixes toward it by `alpha`.
export function colorGained(this m: Mat4, color: uint32, alpha: float32): Mat4 {
	const keep: float32 = 1.0 - alpha;
	const gain: Mat4 = {
		...scaling(keep, keep, keep),
		m41: channelOf(color, 16) * alpha,
		m42: channelOf(color, 8) * alpha,
		m43: channelOf(color, 0) * alpha,
	};
	return m.multiplyAffine(gain);
}

export struct ColorGain {
	color: uint32;
	alpha: float32;
}

export struct ColorAdjust {
	hue: float32 | null;
	saturation: float32 | null;
	contrast: float32 | null;
	lightness: float32 | null;
	gain: ColorGain | null;
}

export function colorAdjusted(this m: Mat4, adjust: ColorAdjust): Mat4 {
	let out: Mat4 = m;
	if (adjust.hue !== null) { out = out.colorHueShifted(adjust.hue); }
	if (adjust.saturation !== null) {
		out = out.colorSaturated(adjust.saturation);
	}
	if (adjust.contrast !== null) { out = out.colorContrasted(adjust.contrast); }
	if (adjust.lightness !== null) {
		out = out.colorLightened(adjust.lightness);
	}
	if (adjust.gain !== null) {
		out = out.colorGained(adjust.gain.color, adjust.gain.alpha);
	}
	return out;
}
// h3d.shader.ColorSpaces' srgb2linear/linear2srgb (ColorSpaces.hx:56-76), one channel: the
// exact piecewise curve. Colours cross the void3d API gamma-encoded; only lighting is linear.
export function srgbToLinear(channel: float32): float32 {
	const low: float32 = 0.04045;
	const linearScale: float32 = 0.0773993808;
	const curveScale: float32 = 0.9478672986;
	const curveOffset: float32 = 0.0521327014;
	const exponent: float32 = 2.4;
	if (channel <= low) {
		return channel * linearScale;
	}
	return Math.pow(channel * curveScale + curveOffset, exponent) as float32;
}
