import { Vec3f, Vec4f, clamp, dot, min, mix, vec4f } from "../../shader/std";
import { linearToSrgb, srgbToLinear } from "./colour";

// h3d.shader.DistanceFade: Heaps' nearFadeEnabled and farFadeEnabled are each side's end lying
// past its start (gpu3d.ms MOVING_FADE_*).
export function distanceFade(distance: float32, range: Vec4f): float32 {
	let near: float32 = 1.0;
	let far: float32 = 1.0;
	if (range.y > range.x) {
		near = clamp((distance - range.x) / (range.y - range.x), 0.0, 1.0);
	}
	if (range.w > range.z) {
		far = 1.0 - clamp((distance - range.z) / (range.w - range.z), 0.0, 1.0);
	}
	return min(near, far);
}

// h3d.shader.ColorKey on the texture's texel; its consumer, h2d.Drawable.colorKey, keys only
// opaque colours, so a key whose alpha is 0 keys nothing (gpu3d.ms MOVING_COLOR_KEY).
export function colorKeyed(texel: Vec4f, colorKey: Vec4f): boolean {
	const difference = texel - colorKey;
	return colorKey.w > 0.0 && dot(difference, difference) < 0.00001;
}

// Heaps' AlphaMap read as KillAlpha reads its threshold: a pixel whose noise is below dissolve.x
// is discarded; above it, a band dissolve.y wide takes the edge colour, mixed by its alpha, while
// the threshold is above 0.
export function dissolveEdgeOver(
	color: Vec4f,
	noise: float32,
	dissolve: Vec4f,
	edge: Vec4f,
): Vec4f {
	const onEdge = dissolve.x > 0.0 && noise < dissolve.x + dissolve.y;
	return onEdge ? vec4f(mix(color.rgb, edge.rgb, edge.a), color.a) : color;
}

// three d4ea9b9 meshphong.glsl.js:94 and emissivemap_fragment: the emissive colour times the
// decoded map, added to the lit colour in linear light.
export function emittedOver(color: Vec4f, texel: Vec3f, emissive: Vec4f): Vec4f {
	const emitted = srgbToLinear(emissive.rgb) * srgbToLinear(texel) * emissive.a;
	return vec4f(linearToSrgb(srgbToLinear(color.rgb) + emitted), color.a);
}
