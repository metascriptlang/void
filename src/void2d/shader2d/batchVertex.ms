import { Vec2f, Vec4f, binding, builtin, vec2f, vec4f } from "../../shader/std";
import { clipEdgeDistance, roundClipPoint } from "./clip";

// viewport.xy the framebuffer size in pixels, .z flipV (1 when sampling a GL render target), .w
// a premultiplied source with no effect; model0 the 2D affine's linear part (a,b,c,d), model1.xy
// its translation, .z an R8 glyph-coverage texture, .w device pixels per unit; globalColor
// multiplies the per-vertex tint.
export struct BatchParams {
	viewport: Vec4f;
	model0: Vec4f;
	model1: Vec4f;
	globalColor: Vec4f;
	clipU: Vec4f;
	clipV: Vec4f;
	clipRoundU: Vec4f;
	clipRoundV: Vec4f;
	clipRadii: Vec4f;
	shift: Vec4f;
	projective: Vec4f;
}

export struct BatchVertexBindings {
	@binding(0) void2d_params: BatchParams;
}

export struct BatchAttributes {
	pos: Vec2f;
	uv0: Vec2f;
	color0: Vec4f;
}

export struct BatchVaryings {
	uv: Vec2f;
	color: Vec4f;
	srcPremult: float32;
	coverageTexture: float32;
	clipDistance: Vec4f;
	clipRound: Vec4f;
	clipCorners: Vec4f;
	pixel: Vec2f;
	@builtin(position) clip: Vec4f;
}

// The batcher's vertex: pos through the 2D affine to pixels, then NDC; the per-vertex colour
// times globalColor. The dynamic batch passes the identity and white (its vertices are already in
// pixels); a static buffer of local-space geometry passes its object matrix and alpha here.
export function vs(input: BatchAttributes, b: BatchVertexBindings): BatchVaryings {
	const model0 = b.void2d_params.model0;
	const model1 = b.void2d_params.model1;
	const viewport = b.void2d_params.viewport;
	const world = vec2f(
		model0.x * input.pos.x + model0.z * input.pos.y + model1.x,
		model0.y * input.pos.x + model0.w * input.pos.y + model1.y,
	);
	const moved = world + b.void2d_params.shift.xy;
	const clipDistance = clipEdgeDistance(world, b.void2d_params.clipU, b.void2d_params.clipV);
	const clipRadii = b.void2d_params.clipRadii;
	const clipRound = roundClipPoint(
		world, b.void2d_params.clipRoundU, b.void2d_params.clipRoundV, clipRadii);
	const ndc = vec2f(moved.x / viewport.x * 2.0 - 1.0, 1.0 - moved.y / viewport.y * 2.0);
	return {
		uv: viewport.z > 0.5 ? vec2f(input.uv0.x, 1.0 - input.uv0.y) : input.uv0,
		color: input.color0 * b.void2d_params.globalColor,
		srcPremult: viewport.w,
		coverageTexture: model1.z,
		clipDistance: clipDistance,
		clipRound: clipRound,
		clipCorners: clipRadii,
		pixel: moved * model1.w,
		clip: vec4f(ndc, 0.0, 1.0),
	};
}
