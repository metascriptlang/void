import {
	Mat4x4f,
	Vec3f,
	Vec4f,
	clamp,
	dot,
	max,
	min,
	mix,
	pow,
	vec3f,
	vec4f,
} from "../../shader/std";

// h3d.shader.ColorSpaces' exact pair (ColorSpaces.hx:56-76); bevy_color's gamma_function carries
// the same constants. Colour inputs and stored targets stay gamma-encoded. The pow operands clamp
// at 0 only to keep fxc's X3571 out of consumer stdout: output-neutral, the selects route every
// input a matrix can make negative to the linear branch.
export function srgbToLinear(srgb: Vec3f): Vec3f {
	const low = srgb * 0.0773993808;
	const high = pow(max(srgb * 0.9478672986 + vec3f(0.0521327014), vec3f(0.0)), vec3f(2.4));
	return vec3f(
		srgb.x <= 0.04045 ? low.x : high.x,
		srgb.y <= 0.04045 ? low.y : high.y,
		srgb.z <= 0.04045 ? low.z : high.z,
	);
}

export function linearToSrgb(rgb: Vec3f): Vec3f {
	const low = rgb * 12.92;
	const high = vec3f(1.055) * pow(max(rgb, vec3f(0.0)), vec3f(0.41666)) - vec3f(0.055);
	return vec3f(
		rgb.x <= 0.0031308 ? low.x : high.x,
		rgb.y <= 0.0031308 ? low.y : high.y,
		rgb.z <= 0.0031308 ? low.z : high.z,
	);
}

// h3d.shader.pbr.ToneMapping's `mode` switch over an exposed linear colour: 0 linear, 1 Reinhard,
// 2 Filmic at Heaps' default a..e, 3 Khronos PBR Neutral.
export function toneCurved(exposed: Vec3f, mode: float32): Vec3f {
	if (mode == 1.0) {
		return exposed / (exposed + vec3f(1.0));
	}
	if (mode == 2.0) {
		const a = exposed * (2.51 * exposed + 0.03);
		const b = exposed * (2.43 * exposed + 0.59) + 0.14;
		return clamp(a / b, vec3f(0.0), vec3f(1.0));
	}
	if (mode == 3.0) {
		const startCompression: float32 = 0.8 - 0.04;
		const desaturation: float32 = 0.15;
		const x = min(exposed.x, min(exposed.y, exposed.z));
		const offset: float32 = x < 0.08 ? x - 6.25 * x * x : 0.04;
		let color = exposed - offset;
		const peak = max(color.x, max(color.y, color.z));
		if (peak >= startCompression) {
			const d = 1.0 - startCompression;
			const newPeak = 1.0 - d * d / (peak + d - startCompression);
			color = color * (newPeak / peak);
			const g = 1.0 - 1.0 / (desaturation * (peak - newPeak) + 1.0);
			color = mix(color, vec3f(newPeak), g);
		}
		return color;
	}
	return clamp(exposed, vec3f(0.0), vec3f(1.0));
}

// h3d.shader.pbr.ToneMapping per fragment: the decoded colour times frame.y, through the curve
// frame.w names, encoded again. At exposure 0 (frame.y exactly 1) and the linear curve the colour
// is left alone. frame.z is 1 when the pass draws into an HDR target: the colour is decoded and
// left unclamped, and the preset's toneMapFs exposes and curves it after blending, as Heaps' pbr
// Renderer does.
export function toneMapped(rgb: Vec3f, tone: Vec4f): Vec3f {
	if (tone.z == 1.0) {
		return srgbToLinear(rgb);
	}
	if (tone.y == 1.0 && tone.w == 0.0) {
		return rgb;
	}
	return linearToSrgb(toneCurved(srgbToLinear(rgb) * tone.y, tone.w));
}

// h3d.Matrix.colorSaturate in scalar form; campfireGreyCpuCapture holds it to colorSaturated.
export function saturated(rgb: Vec3f, amount: float32): Vec3f {
	if (amount == 0.0) {
		return rgb;
	}
	const luma = dot(rgb, vec3f(0.212671, 0.71516, 0.072169));
	const keep = amount + 1.0;
	return rgb * keep + vec3f(luma * (1.0 - keep));
}

// Unpremultiply before srgbToLinear, never after: three d4ea9b9 RenderOutputNode.js:115-137.
export function straightTexel(texel: Vec4f): Vec4f {
	return texel.a > 0.0 ? vec4f(texel.rgb / texel.a, texel.a) : vec4f(0.0);
}

// h3d.shader.ColorMatrix (ColorMatrix.hx:8-14) then h3d.shader.ColorAdd (ColorAdd.hx:8-12) on
// the surface colour, before the lights multiply it in, where Heaps runs a pass's own shaders.
export function colorTransformed(color: Vec4f, matrix: Mat4x4f, add: Vec4f): Vec4f {
	const rgb = (matrix * vec4f(color.rgb, 1.0)).rgb + add.rgb;
	return vec4f(rgb, (matrix * color).a);
}
