import { CMD_CLIP_ROUND_U, CMD_CLIP_U_X, CMD_EFFECT } from "../commandFields";
import { EFFECT_FLOATS } from "../displayList";
import { zeroFloats } from "../zeros";
import { Mat4x4f, Vec4f, mat4x4f, vec4f } from "../../shader/std";
import { field, sampledTarget } from "./command";
import { device } from "./deviceResources";
import { RecordedFrame, runScope } from "./input";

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

function scaledVec4At(values: Readonly<Span<float32>>, at: int32, scale: float32): Vec4f {
	return vec4f(
		values[at] * scale, values[at + 1] * scale, values[at + 2] * scale, values[at + 3] * scale,
	);
}

export function matrixAt(values: Readonly<Span<float32>>, at: int32): Mat4x4f {
	return mat4x4f(
		vec4At(values, at), vec4At(values, at + 4), vec4At(values, at + 8), vec4At(values, at + 12),
	);
}

function shiftOf(scopes: Readonly<Span<float32>>, scope: int32): Vec4f {
	return scope >= 0 ? vec4f(scopes[scope], scopes[scope + 1], 0.0, 0.0) : vec4f(0.0);
}

// The lanes every program takes from its command: the clip, in device pixels where the shader
// rounds it, and the shift of the command's scope.
export struct ClipLanes {
	clipU: Vec4f;
	clipV: Vec4f;
	clipRoundU: Vec4f;
	clipRoundV: Vec4f;
	clipRadii: Vec4f;
	shift: Vec4f;
}

export function clipLanes(
	cmd: Readonly<Span<float32>>, scale: float32, data: RecordedFrame,
): ClipLanes {
	return {
		clipU: vec4At(cmd, CMD_CLIP_U_X),
		clipV: vec4At(cmd, CMD_CLIP_U_X + 4),
		clipRoundU: scaledVec4At(cmd, CMD_CLIP_ROUND_U, scale),
		clipRoundV: scaledVec4At(cmd, CMD_CLIP_ROUND_U + 4, scale),
		clipRadii: scaledVec4At(cmd, CMD_CLIP_ROUND_U + 8, scale),
		shift: shiftOf(data.scopes, runScope(cmd, data)),
	};
}

export function flipFlag(view: uint32): float32 {
	return flag(sampledTarget(view) && !device.originTopLeft);
}

// Where the run's effect starts in `effects`, or null when it has none.
export function runEffect(cmd: Readonly<Span<float32>>, data: RecordedFrame): int32 | null {
	const index: int32 = field(cmd, CMD_EFFECT);
	return index >= 0 && index < data.effectCount ? index * EFFECT_FLOATS : null;
}
