import {
	Vec2f,
	Vec4f,
	builtin,
	discard,
	dot,
	dpdx,
	dpdy,
	hook,
	min,
	vec2f,
	vec4f,
} from "../../shader/std";
import { roundClipCoverage } from "./clip";
import { PixelColor } from "./pixelColor";
import { BatchVertexBindings, BatchAttributes } from "./batchVertex";
import { BatchBindings, batchColor } from "./batchColor";

// The batch program through a plane homography (render.ms drawProjected): model0, model1.xy and
// projective.xyz are its rows, so uv interpolates perspective-correct and the GPU clips w <= 0
// away. Clip, rounded clip and pixel are screen-space, so they leave multiplied by w and are
// divided by the interpolated w per fragment, because GLSL ES 3.00 has no noperspective.
export struct BatchProjectiveVaryings {
	uv: Vec2f;
	color: Vec4f;
	srcPremult: float32;
	coverageTexture: float32;
	clipDistance: Vec4f;
	clipRound: Vec4f;
	clipCorners: Vec4f;
	pixel: Vec2f;
	planeW: float32;
	@builtin(position) clip: Vec4f;
}

export struct BatchProjectiveInput {
	uv: Vec2f;
	color: Vec4f;
	srcPremult: float32;
	coverageTexture: float32;
	clipDistance: Vec4f;
	clipRound: Vec4f;
	clipCorners: Vec4f;
	pixel: Vec2f;
	planeW: float32;
}

export function projectiveVs(
	input: BatchAttributes, b: BatchVertexBindings,
): BatchProjectiveVaryings {
	const model0 = b.void2d_params.model0;
	const model1 = b.void2d_params.model1;
	const row = b.void2d_params.projective;
	const viewport = b.void2d_params.viewport;
	const w = row.x * input.pos.x + row.y * input.pos.y + row.z;
	const world = vec2f(
		model0.x * input.pos.x + model0.z * input.pos.y + model1.x,
		model0.y * input.pos.x + model0.w * input.pos.y + model1.y,
	);
	const moved = world + b.void2d_params.shift.xy * w;
	const clipU = b.void2d_params.clipU;
	const clipV = b.void2d_params.clipV;
	let clipDistance = vec4f(w);
	if (clipU.w > clipU.z) {
		const cu = dot(world, clipU.xy);
		const cv = dot(world, clipV.xy);
		clipDistance = vec4f(
			cu - clipU.z * w, clipU.w * w - cu, cv - clipV.z * w, clipV.w * w - cv);
	}
	const clipRadii = b.void2d_params.clipRadii;
	const roundU = b.void2d_params.clipRoundU;
	const roundV = b.void2d_params.clipRoundV;
	let clipRound = vec4f(0.0);
	if (dot(clipRadii, vec4f(1.0)) > 0.0) {
		clipRound = vec4f(
			dot(world, roundU.xy) - roundU.z * w,
			dot(world, roundV.xy) - roundV.z * w,
			roundU.w * w,
			roundV.w * w,
		);
	}
	return {
		uv: viewport.z > 0.5 ? vec2f(input.uv0.x, 1.0 - input.uv0.y) : input.uv0,
		color: input.color0 * b.void2d_params.globalColor,
		srcPremult: viewport.w,
		coverageTexture: model1.z,
		clipDistance: clipDistance,
		clipRound: clipRound,
		clipCorners: clipRadii,
		pixel: moved * model1.w,
		planeW: w,
		clip: vec4f(moved.x / viewport.x * 2.0 - w, w - moved.y / viewport.y * 2.0, 0.0, w),
	};
}

export function projectiveFs(input: BatchProjectiveInput, b: BatchBindings): Vec4f {
	const uvDx = dpdx(input.uv);
	const uvDy = dpdy(input.uv);
	const d = input.clipDistance / input.planeW;
	if (min(min(d.x, d.y), min(d.z, d.w)) < 0.0) {
		discard();
	}
	const clipRound = input.clipRound / input.planeW;
	const clipCoverage = roundClipCoverage(clipRound, input.clipCorners);
	if (clipCoverage <= 0.0) {
		discard();
	}
	const shaded: PixelColor = { color: batchColor({
		uv: input.uv,
		color: input.color,
		srcPremult: input.srcPremult,
		coverageTexture: input.coverageTexture,
		clipDistance: d,
		clipRound: clipRound,
		clipCorners: input.clipCorners,
		pixel: input.pixel / input.planeW,
	}, b, uvDx, uvDy), uv: input.uv };
	return hook(shaded).color * clipCoverage;
}
