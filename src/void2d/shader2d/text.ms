import { Vec2f, Vec3f, Vec4f, clamp, dot, length, max, vec3f } from "../../shader/std";

export const SDF_EDGE: float32 = 191.0 / 255.0;
export const SDF_RADIUS: float32 = 8.0;

// GPUI's apply_contrast_and_gamma_correction (crates/gpui_windows/src/alpha_correction.hlsl),
// itself from Windows Terminal's dwrite.hlsl, MIT. src/void2d/textGamma.ms is its T0 copy.
export function applyContrastAndGamma(
	coverage: float32,
	color: Vec3f,
	contrastFactor: float32,
	ratios: Vec4f,
): float32 {
	const brightness = dot(color, vec3f(0.30, 0.59, 0.11));
	const k = contrastFactor * clamp(4.0 * (0.75 - brightness), 0.0, 1.0);
	const a = coverage * (k + 1.0) / (coverage * k + 1.0);
	const correction = (ratios.x * brightness + ratios.y) * a + (ratios.z * brightness + ratios.w);
	return a + a * (1.0 - a) * correction;
}

export function sdfCoverage(sampled: float32, texelsPerPixel: float32): float32 {
	const texels = (sampled - SDF_EDGE) * SDF_RADIUS;
	return clamp(texels / texelsPerPixel + 0.5, 0.0, 1.0);
}

export function sdfTexelsPerPixel(uvDx: Vec2f, uvDy: Vec2f, pageSize: Vec2f): float32 {
	return max(0.5 * (length(uvDx * pageSize) + length(uvDy * pageSize)), 0.0001);
}
