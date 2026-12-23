import { zeroFloats } from "../zeros";
import { Mat4x4f, Vec4f, mat4x4f, vec4f } from "../../shader/std";

const textGamma: float32[] = zeroFloats(4);
let textContrast: float32 = 1.0;

export function void2dSetTextGamma(
	r0: float32, r1: float32, r2: float32, r3: float32, contrast: float32,
): void {
	textGamma[0] = r0;
	textGamma[1] = r1;
	textGamma[2] = r2;
	textGamma[3] = r3;
	textContrast = contrast;
}

export function gammaRatios(): Vec4f { return vec4At(textGamma[0..4], 0); }

export function textParams(): Vec4f { return vec4f(textContrast, 0.0, 0.0, 0.0); }

export function flag(on: boolean): float32 {
	return on ? 1.0 : 0.0;
}

export function vec4At(values: Readonly<Span<float32>>, at: int32): Vec4f {
	return vec4f(values[at], values[at + 1], values[at + 2], values[at + 3]);
}

export const NO_RAMP_STOPS: Vec4f[4] = [vec4f(0.0), vec4f(0.0), vec4f(0.0), vec4f(0.0)];
export const NO_RAMP_COLORS: Vec4f[16] = [
	vec4f(0.0), vec4f(0.0), vec4f(0.0), vec4f(0.0), vec4f(0.0), vec4f(0.0), vec4f(0.0), vec4f(0.0),
	vec4f(0.0), vec4f(0.0), vec4f(0.0), vec4f(0.0), vec4f(0.0), vec4f(0.0), vec4f(0.0), vec4f(0.0),
];

export function rampStopsAt(values: Readonly<Span<float32>>, at: int32): Vec4f[4] {
	let out: Vec4f[4] = NO_RAMP_STOPS;
	for (let i: int32 = 0; i < 4; i++) { out[i] = vec4At(values, at + i * 4); }
	return out;
}

export function rampColorsAt(values: Readonly<Span<float32>>, at: int32): Vec4f[16] {
	let out: Vec4f[16] = NO_RAMP_COLORS;
	for (let i: int32 = 0; i < 16; i++) { out[i] = vec4At(values, at + i * 4); }
	return out;
}

export function scaledVec4At(values: Readonly<Span<float32>>, at: int32, scale: float32): Vec4f {
	return vec4f(
		values[at] * scale, values[at + 1] * scale, values[at + 2] * scale, values[at + 3] * scale,
	);
}

export function matrixAt(values: Readonly<Span<float32>>, at: int32): Mat4x4f {
	return mat4x4f(
		vec4At(values, at), vec4At(values, at + 4), vec4At(values, at + 8), vec4At(values, at + 12),
	);
}

export function shiftOf(scopes: Readonly<Span<float32>>, scope: int32): Vec4f {
	return scope >= 0 ? vec4f(scopes[scope], scopes[scope + 1], 0.0, 0.0) : vec4f(0.0);
}
