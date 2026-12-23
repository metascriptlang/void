import { Vec2f, Vec4f, builtin, discard, dpdx, dpdy, hook, min, vec4f } from "../../shader/std";
import { roundClipCoverage } from "./clip";
import { PixelColor } from "./pixelColor";
import { BatchVertexBindings, BatchAttributes, vs } from "./batchVertex";
import { BatchInput, BatchBindings, batchColor } from "./batchColor";

export function fs(input: BatchInput, b: BatchBindings): Vec4f {
	const uvDx = dpdx(input.uv);
	const uvDy = dpdy(input.uv);
	const d = input.clipDistance;
	if (min(min(d.x, d.y), min(d.z, d.w)) < 0.0) {
		discard();
	}
	const clipCoverage = roundClipCoverage(input.clipRound, input.clipCorners);
	if (clipCoverage <= 0.0) {
		discard();
	}
	const shaded: PixelColor = { color: batchColor(input, b, uvDx, uvDy), uv: input.uv };
	return hook(shaded).color * clipCoverage;
}

export struct BatchPlainVaryings {
	uv: Vec2f;
	color: Vec4f;
	srcPremult: float32;
	coverageTexture: float32;
	clipDistance: Vec4f;
	pixel: Vec2f;
	@builtin(position) clip: Vec4f;
}

export struct BatchPlainInput {
	uv: Vec2f;
	color: Vec4f;
	srcPremult: float32;
	coverageTexture: float32;
	clipDistance: Vec4f;
	pixel: Vec2f;
}

export function plainVs(input: BatchAttributes, b: BatchVertexBindings): BatchPlainVaryings {
	const v = vs(input, b);
	return {
		uv: v.uv,
		color: v.color,
		srcPremult: v.srcPremult,
		coverageTexture: v.coverageTexture,
		clipDistance: v.clipDistance,
		pixel: v.pixel,
		clip: v.clip,
	};
}

export function plainFs(input: BatchPlainInput, b: BatchBindings): Vec4f {
	const uvDx = dpdx(input.uv);
	const uvDy = dpdy(input.uv);
	const d = input.clipDistance;
	if (min(min(d.x, d.y), min(d.z, d.w)) < 0.0) {
		discard();
	}
	const shaded: PixelColor = { color: batchColor({
		uv: input.uv,
		color: input.color,
		srcPremult: input.srcPremult,
		coverageTexture: input.coverageTexture,
		clipDistance: d,
		clipRound: vec4f(0.0),
		clipCorners: vec4f(0.0),
		pixel: input.pixel,
	}, b, uvDx, uvDy), uv: input.uv };
	return hook(shaded).color;
}
