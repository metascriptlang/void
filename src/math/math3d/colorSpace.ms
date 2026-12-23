import { PI, TAU, absf } from "../scalar";
import { Vec3, vec3 } from "./vector";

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

export function linearToSrgb(channel: float32): float32 {
	const low: float32 = 0.0031308;
	const linearScale: float32 = 12.92;
	const curveFactor: float32 = 1.055;
	const curveOffset: float32 = 0.055;
	const exponent: float32 = 0.41666;
	if (channel <= low) {
		return channel * linearScale;
	}
	const curved: float32 = Math.pow(channel, exponent) as float32;
	return curveFactor * curved - curveOffset;
}

// Hue in radians, wrapped into [0, 2π); saturation and lightness in [0, 1].
export function hslToRgb(
	hue: float32,
	saturation: float32 = 1.0,
	lightness: float32 = 0.5,
): Vec3 {
	let wrapped: float32 = hue % TAU;
	if (wrapped < 0.0) { wrapped += TAU; }
	const sextant: float32 = wrapped * 3.0 / PI;
	const chroma: float32 = (1.0 - absf(2.0 * lightness - 1.0)) * saturation;
	const middle: float32 = chroma * (1.0 - absf(sextant % 2.0 - 1.0));
	const rgb: Vec3 = match (sextant as int32) {
		0 => vec3(chroma, middle, 0.0),
		1 => vec3(middle, chroma, 0.0),
		2 => vec3(0.0, chroma, middle),
		3 => vec3(0.0, middle, chroma),
		4 => vec3(middle, 0.0, chroma),
		_ => vec3(chroma, 0.0, middle),
	};
	const floor: float32 = lightness - chroma * 0.5;
	return vec3(rgb.x + floor, rgb.y + floor, rgb.z + floor);
}

function hueOf(rgb: Vec3, max: float32, spread: float32): float32 {
	let sextant: float32 = 0.0;
	if (max == rgb.x) {
		const wrap: float32 = rgb.y < rgb.z ? 6.0 : 0.0;
		sextant = (rgb.y - rgb.z) / spread + wrap;
	} else if (max == rgb.y) {
		sextant = (rgb.z - rgb.x) / spread + 2.0;
	} else {
		sextant = (rgb.x - rgb.y) / spread + 4.0;
	}
	return sextant * PI / 3.0;
}

// (hue in radians, saturation, lightness); a grey has hue and saturation 0.
export function rgbToHsl(rgb: Vec3): Vec3 {
	const max: float32 = Math.max(Math.max(rgb.x, rgb.y), rgb.z);
	const min: float32 = Math.min(Math.min(rgb.x, rgb.y), rgb.z);
	const lightness: float32 = (max + min) * 0.5;
	if (max == min) { return vec3(0.0, 0.0, lightness); }
	const spread: float32 = max - min;
	const saturation: float32 = lightness > 0.5
		? spread / (2.0 - max - min)
		: spread / (max + min);
	return vec3(hueOf(rgb, max, spread), saturation, lightness);
}

// (hue in radians, saturation, value); a grey has hue and saturation 0.
export function rgbToHsv(rgb: Vec3): Vec3 {
	const max: float32 = Math.max(Math.max(rgb.x, rgb.y), rgb.z);
	const min: float32 = Math.min(Math.min(rgb.x, rgb.y), rgb.z);
	if (max == min) { return vec3(0.0, 0.0, max); }
	const spread: float32 = max - min;
	return vec3(hueOf(rgb, max, spread), spread / max, max);
}
