import { clamp, floor, max, min, vec2f } from "../../shader/std";

export const PATTERN_TIE_BIAS: float32 = 1.0 / 64.0;

// GLSL's mod, which floors where WGSL's % truncates.
export function floorMod(x: float32, y: float32): float32 {
	return x - y * floor(x / y);
}

// The share of the pixel-wide window `aa` around t that stripes of `width` every `spacing` cover.
export function stripeCoverage(t: float32, spacing: float32, width: float32, aa: float32): float32 {
	const pixel = max(aa, 1.0e-6);
	const ends = vec2f(t - pixel * 0.5, t + pixel * 0.5);
	const periods = floor(ends / spacing);
	const painted = periods * width + min(ends - periods * spacing, vec2f(width));
	return clamp((painted.y - painted.x) / pixel, 0.0, 1.0);
}
