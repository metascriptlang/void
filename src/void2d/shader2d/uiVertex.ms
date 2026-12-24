import {
	Vec2f,
	Vec3f,
	Vec4f,
	abs,
	binding,
	builtin,
	clamp,
	length,
	max,
	min,
	mix,
	sqrt,
	vec2f,
	vec3f,
	vec4f,
} from "../../shader/std";
import { clipEdgeDistance, roundClipPoint } from "./clip";
import { floorMod } from "./pattern";
import { srgbToLinear, linearToOklab } from "./colour";
import { cardBlur, cardBlurShare } from "./shadow";

// viewport.xy the logical size, .w physical pixels per logical pixel.
export struct UiParams {
	viewport: Vec4f;
	clipU: Vec4f;
	clipV: Vec4f;
	clipRoundU: Vec4f;
	clipRoundV: Vec4f;
	clipRadii: Vec4f;
	shift: Vec4f;
}

export struct UiVertexBindings {
	@binding(0) ui_params: UiParams;
}

// Per instance: iAffine a,b,c,d; iOriginSize tx,ty,w,h; iUvRadii an image's u0,v0,u1,v1 or a box's
// four corner radii TL TR BR BL; iBorders the side widths L T R B, or an image's corner radii;
// iParams0.x the mode, then per-mode parameters; iParams1 gradient stops or a shadow's offset and
// spread. An image's tile is u0,v0,u1 in iParams0.yzw and v1 in iParams1.z, after its grayscale and
// premultiplied flags. iClipRect the scissor's x0,y0,x1,y1, read when the draw's clipU is off.
export struct UiAttributes {
	corner: Vec2f;
	iAffine: Vec4f;
	iOriginSize: Vec4f;
	iUvRadii: Vec4f;
	iBorders: Vec4f;
	iParams0: Vec4f;
	iParams1: Vec4f;
	iClipRect: Vec4f;
	iColorFill: Vec4f;
	iColorBorder: Vec4f;
	iColorExtra: Vec4f;
}

// vLocalHalf.xy the point relative to the rect centre, .zw the half extents; vUvAa.xy the uv of an
// image or a glyph and else 0 to 1 over the rect, .z one device pixel in local units, .w the mode.
export struct UiVaryings {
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
	clipRound: Vec4f;
	clipCorners: Vec4f;
	vPixel: Vec2f;
	@builtin(position) clip: Vec4f;
}

function dilateStroke(width: float32, pixelsPerLocal: float32): float32 {
	if (width <= 0.0 || pixelsPerLocal <= 0.0) {
		return 0.0;
	}
	return max(width, 1.0 / pixelsPerLocal);
}

// The shape an instance's shadow blurs: xy its size, z its corner radius, w sigma; all zero for an
// instance without one, or with corners of several radii, which only the integral draws.
function castShape(input: UiAttributes): Vec4f {
	const mode = input.iParams0.x;
	const radii = input.iUvRadii;
	const borders = input.iBorders;
	const shadow = input.iParams1;
	const carded = mode == 0.0 && input.iParams0.z < 0.5 && input.iColorExtra.w > 0.0;
	const even = radii.x == radii.y && radii.y == radii.z && radii.z == radii.w;
	if (!even || (!carded && mode != 1.0)) {
		return vec4f(0.0);
	}
	const inset = (carded ? shadow.w : borders.w) > 0.5;
	let size = 2.0 * borders.xy;
	let radius: float32 = radii.x;
	let sigma: float32 = borders.z;
	if (carded) {
		sigma = shadow.z;
		size = input.iOriginSize.zw;
		if (!inset) {
			size = size - 2.0 * (vec2f(3.0 * sigma) + abs(shadow.xy));
		}
	} else {
		const grown: float32 = inset ? -shadow.z : shadow.z;
		size = size + vec2f(2.0 * grown);
		radius = inset ? radius + grown : radius;
	}
	size = max(size, vec2f(0.0));
	return vec4f(size, clamp(radius, 0.0, min(size.x, size.y) * 0.5), sigma);
}

// The unified UI pipeline (VOID2D.md "P2"): one program, one 124-byte stride and a per-instance
// mode, so a card, its label and its image batch together. The SDF is evaluated in local space
// (GPUI.md:35-39), and the quad is inflated by one device pixel on every side before the affine,
// or the coverage ramp would be clipped by the geometry it softens. One device pixel across an
// edge is the geometric mean of the two affine-axis lengths times the target's pixel scale; a
// glyph keeps aa at zero, its atlas texel already antialiased, so its quad is the bitmap's rect.
// An upright quad is cut to its clip rect here, as GPUI's clip_to_mask does (shaders.wgsl:225
// @a923622): a pixel the fragment stage discards has already been shaded.
export function uiVs(input: UiAttributes, b: UiVertexBindings): UiVaryings {
	const viewport = b.ui_params.viewport;
	const mode = input.iParams0.x;
	const sx = length(input.iAffine.xy) * viewport.w;
	const sy = length(input.iAffine.zw) * viewport.w;
	const s = sqrt(sx * sy);
	const aa: float32 = mode == 2.0 ? 0.0 : (s > 0.0 ? 1.0 / s : 0.0);
	const size = input.iOriginSize.zw;
	const inflate = mode == 5.0 ? vec2f(aa, 0.0) : vec2f(aa);
	const whole = input.corner * (size + 2.0 * inflate) - inflate;
	const placed = vec2f(
		input.iAffine.x * whole.x + input.iAffine.z * whole.y + input.iOriginSize.x,
		input.iAffine.y * whole.x + input.iAffine.w * whole.y + input.iOriginSize.y,
	);
	const box = input.iClipRect;
	const turnedClip = b.ui_params.clipU.w > b.ui_params.clipU.z;
	const upright = input.iAffine.y == 0.0 && input.iAffine.z == 0.0;
	const world = upright && !turnedClip ? clamp(placed, box.xy, box.zw) : placed;
	const local = vec2f(
		world.x == placed.x ? whole.x : (world.x - input.iOriginSize.x) / input.iAffine.x,
		world.y == placed.y ? whole.y : (world.y - input.iOriginSize.y) / input.iAffine.w,
	);
	const moved = world + b.ui_params.shift.xy;
	const clipDistance = turnedClip
		? clipEdgeDistance(world, b.ui_params.clipU, b.ui_params.clipV)
		: vec4f(world.x - box.x, box.z - world.x, world.y - box.y, box.w - world.y);
	const clipRadii = b.ui_params.clipRadii;
	const clipRound = roundClipPoint(
		world, b.ui_params.clipRoundU, b.ui_params.clipRoundV, clipRadii);
	const ndc = vec2f(moved.x / viewport.x * 2.0 - 1.0, 1.0 - moved.y / viewport.y * 2.0);
	const clip = vec4f(ndc, 0.0, 1.0);
	const over = size.x > 0.0 && size.y > 0.0 ? local / size : vec2f(0.0);
	const t = mix(input.iUvRadii.xy, input.iUvRadii.zw, over);
	const uv = mode == 2.0 || mode == 3.0 ? t : over;
	const borders = input.iBorders;
	// An Oklab box gradient's two stops convert once per vertex, not per fragment, as GPUI's
	// prepare_gradient_color does: measured 42.4 -> 30.3 ms at 4000 full-screen layers.
	const oklabFill = mode == 0.0 && input.iParams0.z > 0.5 && input.iParams0.z < 1.5 &&
		floorMod(input.iParams0.w, 2.0) > 0.5;
	const fill = input.iColorFill;
	const extra = input.iColorExtra;
	// A shadow the closed form draws carries it in the lanes three equal corner radii leave free, and
	// its share of the shadow on top of the inset flag.
	const cast = castShape(input);
	const share = cardBlurShare(cast.xy, cast.z, cast.w);
	let radii: Vec4f = mode == 2.0 ? vec4f(0.0) : input.iUvRadii;
	let params0 = input.iParams0.yzw;
	if (share > 0.0) {
		const blur = cardBlur(cast.xy, cast.z, cast.w);
		radii = vec4f(radii.x, blur.x, blur.y, blur.z);
		params0 = vec3f(params0.xy, blur.w);
	}
	return {
		vLocalHalf: vec4f(local - size * 0.5, size * 0.5),
		vUvAa: vec4f(uv, aa, mode),
		vRadii: radii,
		vBorders: mode == 0.0 ? vec4f(
			dilateStroke(borders.x, sx),
			dilateStroke(borders.y, sy),
			dilateStroke(borders.z, sx),
			dilateStroke(borders.w, sy),
		) : borders,
		vParams0: params0,
		vParams1: input.iParams1 + vec4f(0.0, 0.0, 0.0, share),
		vFill: oklabFill ? vec4f(linearToOklab(srgbToLinear(fill.xyz)), fill.w) : fill,
		vBorder: input.iColorBorder,
		vExtra: oklabFill ? vec4f(linearToOklab(srgbToLinear(extra.xyz)), extra.w) : extra,
		clipDistance: clipDistance,
		clipRound: clipRound,
		clipCorners: clipRadii,
		vPixel: moved * viewport.w,
		clip,
	};
}
