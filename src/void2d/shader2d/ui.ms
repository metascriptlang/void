import { Vec2f, Vec3f, Vec4f, builtin, discard, hook, min, vec4f } from "../../shader/std";
import { roundClipCoverage } from "./clip";
import { PixelColor } from "./pixelColor";
import { UiVertexBindings, UiAttributes, uiVs } from "./uiVertex";
import { UiInput, UiBindings, uiColor } from "./uiColor";

export function uiFs(input: UiInput, b: UiBindings): Vec4f {
	const d = input.clipDistance;
	if (min(min(d.x, d.y), min(d.z, d.w)) < 0.0) {
		discard();
	}
	const clipCoverage = roundClipCoverage(input.clipRound, input.clipCorners);
	if (clipCoverage <= 0.0) {
		discard();
	}
	const shaded: PixelColor = { color: uiColor(input, b), uv: input.vUvAa.xy };
	return hook(shaded).color * clipCoverage;
}

export struct UiPlainVaryings {
	vLocalHalf: Vec4f;
	vUvAa: Vec4f;
	vRadii: Vec4f;
	vBorders: Vec4f;
	vParams0: Vec3f;
	vParams1: Vec4f;
	vFill: Vec4f;
	vBorder: Vec4f;
	vExtra: Vec4f;
	clipDistance: Vec4f;
	vPixel: Vec2f;
	@builtin(position) clip: Vec4f;
}

export struct UiPlainInput {
	vLocalHalf: Vec4f;
	vUvAa: Vec4f;
	vRadii: Vec4f;
	vBorders: Vec4f;
	vParams0: Vec3f;
	vParams1: Vec4f;
	vFill: Vec4f;
	vBorder: Vec4f;
	vExtra: Vec4f;
	clipDistance: Vec4f;
	vPixel: Vec2f;
}

export function uiPlainVs(input: UiAttributes, b: UiVertexBindings): UiPlainVaryings {
	const v = uiVs(input, b);
	return {
		vLocalHalf: v.vLocalHalf,
		vUvAa: v.vUvAa,
		vRadii: v.vRadii,
		vBorders: v.vBorders,
		vParams0: v.vParams0,
		vParams1: v.vParams1,
		vFill: v.vFill,
		vBorder: v.vBorder,
		vExtra: v.vExtra,
		clipDistance: v.clipDistance,
		vPixel: v.vPixel,
		clip: v.clip,
	};
}

export function uiPlainFs(input: UiPlainInput, b: UiBindings): Vec4f {
	const d = input.clipDistance;
	if (min(min(d.x, d.y), min(d.z, d.w)) < 0.0) {
		discard();
	}
	const shaded: PixelColor = { color: uiColor({
		vLocalHalf: input.vLocalHalf,
		vUvAa: input.vUvAa,
		vRadii: input.vRadii,
		vBorders: input.vBorders,
		vParams0: input.vParams0,
		vParams1: input.vParams1,
		vFill: input.vFill,
		vBorder: input.vBorder,
		vExtra: input.vExtra,
		clipDistance: d,
		clipRound: vec4f(0.0),
		clipCorners: vec4f(0.0),
		vPixel: input.vPixel,
	}, b), uv: input.vUvAa.xy };
	return hook(shaded).color;
}
