import {
	Mat4x4f,
	Sampler,
	Texture2d,
	Vec2f,
	Vec3f,
	Vec4f,
	abs,
	binding,
	clamp,
	cos,
	dot,
	dpdx,
	dpdy,
	floor,
	length,
	max,
	min,
	mix,
	sin,
	step,
	textureDimensions,
	textureSample,
	vec2f,
	vec3f,
	vec4f,
} from "../../shader/std";
import { PATTERN_TIE_BIAS, floorMod } from "./pattern";
import { applyContrastAndGamma, sdfCoverage, sdfTexelsPerPixel } from "./text";
import { linearToSrgb, oklabToLinear, ditherColor, overCoverage } from "./colour";
import {
	roundedRectDistance,
	selectionDistance,
	cornerRadius,
	coverageFromDistance,
	ellipseDistance,
} from "./shapes";
import { dashedBorderAlpha } from "./dashes";
import { cardBlurCoverage, shadowCoverage } from "./shadow";
import { underlineDistance } from "./underline";

export struct UiInput {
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
}

export struct UiEffect {
	gammaRatios: Vec4f;
	textParams: Vec4f;
	colorMatrix: Mat4x4f;
	colorAdd: Vec4f;
	colorKey: Vec4f;
	effectParams: Vec4f;
}

export struct UiBindings {
	@binding(0) uiTex: Texture2d;
	@binding(0) uiSmp: Sampler;
	@binding(1) ui_fx: UiEffect;
}

function withEffect(b: UiBindings, p: Vec4f, keyTexel: Vec3f): Vec4f {
	if (b.ui_fx.effectParams.x < 0.5 || p.w <= 0.0) {
		return p;
	}
	let s = vec4f(p.xyz / p.w, p.w);
	const key = b.ui_fx.colorKey;
	if (key.w > 0.5) {
		const d = abs(keyTexel - key.xyz);
		if (d.x + d.y + d.z < 0.08) {
			s.w = 0.0;
		}
	}
	s = b.ui_fx.colorMatrix * s + b.ui_fx.colorAdd;
	return vec4f(s.xyz * s.w, s.w);
}

// A picture cut from a sheet samples no further than the centres of its first and last texels, as GPUI's
// tiles do (shaders.wgsl:1496 @a923622), so enlarged or turned it takes nothing from the picture beside it.
// The bounds are the tile's, not the part an ObjectFit shows. An empty tile is a colour glyph, which the
// atlas keeps a clear texel around.
function insideTile(uv: Vec2f, tile: Vec4f, texels: Vec2f): Vec2f {
	if (tile.x == tile.z) {
		return uv;
	}
	const low = min(tile.xy, tile.zw);
	const high = max(tile.xy, tile.zw);
	const edge = min(vec2f(0.5) / texels, (high - low) * 0.5);
	return clamp(uv, low + edge, high - edge);
}

// GPUI's background_color (shaders.wgsl:443 @a923622) in local units: vParams0.y the fill kind
// (1 linear, 2 slash, 3 checker), vParams0.z the space plus 2 for dither, vFill and vExtra the two
// colours, already Oklab for an Oklab gradient (uiVs). Pattern edges ramp over aa, where GPUI's
// ramp is one device pixel.
function boxFillAt(input: UiInput, p: Vec2f, half: Vec2f, aa: float32): Vec4f {
	const kind = (input.vParams0.y + 0.5) as int32;
	const params = input.vParams1;
	const corner = p + half;
	if (kind == 1) {
		const angle = (floorMod(params.x, 360.0) - 90.0) * 0.017453292519943295;
		const direction = vec2f(cos(angle), sin(angle));
		const extent = max(dot(abs(direction), half * 2.0), 1e-6);
		let t = 0.5 + dot(p, direction) / extent;
		const span = params.z - params.y;
		t = span > 0.0 ? clamp((t - params.y) / span, 0.0, 1.0) : step(params.y, t);
		let c = mix(input.vFill, input.vExtra, t);
		if (floorMod(input.vParams0.z, 2.0) > 0.5) {
			c = vec4f(linearToSrgb(oklabToLinear(c.xyz)), c.w);
		}
		if (input.vParams0.z > 1.5) {
			c = ditherColor(c, input.vPixel);
		}
		return c;
	}
	if (kind == 2) {
		const height = params.x + params.y;
		const period = height * 0.7071067811865476;
		const pattern = floorMod((corner.x + corner.y) * 0.7071067811865476, period);
		const distance = min(pattern, period - pattern) - period * (params.x / height) * 0.5;
		return overCoverage(input.vFill, input.vExtra, coverageFromDistance(distance, aa));
	}
	const cell = floor((corner + vec2f(aa * PATTERN_TIE_BIAS)) / params.x);
	return floorMod(cell.x + cell.y, 2.0) > 0.5 ? input.vFill : input.vExtra;
}

// The shadow of a box of `half`, by the closed form for the share uiVs gave it.
function castCoverage(
	input: UiInput, p: Vec2f, half: Vec2f, radii: Vec4f, sigma: float32, share: float32,
): float32 {
	const offset = input.vParams1.xy;
	const aa = input.vUvAa.z;
	if (share <= 0.0) {
		return shadowCoverage(p, half, radii, offset, sigma, aa);
	}
	const blur = vec4f(input.vRadii.yzw, input.vParams0.z);
	const closed = cardBlurCoverage(p - offset, half * 2.0, blur, sigma);
	// Interpolation may bring a share of 1 back a little short of it.
	if (share > 0.99) {
		return closed;
	}
	return mix(shadowCoverage(p, half, radii, offset, sigma, aa), closed, share);
}

// A card with an even, opaque border and a solid fill over one dropped shadow in closed form.
function plainCard(input: UiInput, p: Vec2f, half: Vec2f, aa: float32): Vec4f {
	const sigma = input.vParams1.z;
	const offset = input.vParams1.xy;
	const box = half - (vec2f(3.0 * sigma) + abs(offset));
	const r = input.vRadii.x;
	const width = max(input.vBorders.x, 0.0);
	const outer = coverageFromDistance(roundedRectDistance(p, box, r), aa);
	const inner = coverageFromDistance(roundedRectDistance(
		p, max(box - vec2f(width), vec2f(0.0)), max(r - width, 0.0)), aa);
	const ring = max(outer - inner, 0.0);
	const blur = vec4f(input.vRadii.yzw, input.vParams0.z);
	const cast = cardBlurCoverage(p - offset, box * 2.0, blur, sigma) * input.vExtra.w;
	const alpha = input.vFill.w * inner + input.vBorder.w * ring;
	const rgb = input.vFill.xyz * (input.vFill.w * inner) +
		input.vBorder.xyz * (input.vBorder.w * ring);
	return vec4f(rgb + input.vExtra.xyz * cast * (1.0 - alpha), alpha + cast * (1.0 - alpha));
}

export function uiColor(input: UiInput, b: UiBindings): Vec4f {
	const p = input.vLocalHalf.xy;
	const half = input.vLocalHalf.zw;
	const aa = input.vUvAa.z;
	const mode = (input.vUvAa.w + 0.5) as int32;
	if (mode == 2) {
		let coverage = textureSample(b.uiTex, b.uiSmp, input.vUvAa.xy).x;
		if (input.vParams0.x > 0.5) {
			const pageSize = vec2f(textureDimensions(b.uiTex, 0));
			coverage = sdfCoverage(coverage, sdfTexelsPerPixel(
				dpdx(input.vUvAa.xy), dpdy(input.vUvAa.xy), pageSize));
		}
		// A picture's mask (RAW_COVERAGE_FLAG) is a shape, not text: it takes the coverage its mesh
		// would, as Skia keeps its glyph mask gamma off path masks.
		if (input.vParams0.x > -0.5) {
			coverage = applyContrastAndGamma(coverage, input.vFill.xyz, b.ui_fx.textParams.x,
				b.ui_fx.gammaRatios);
		}
		const alpha = input.vFill.w * coverage;
		return withEffect(b, vec4f(input.vFill.xyz * alpha, alpha), vec3f(1.0));
	}
	const extra = input.vExtra;
	const filled = mode == 0 && input.vParams0.y > 0.5;
	const shadowed = !filled && extra.w > 0.0;
	const insetFlag: float32 = input.vParams1.w > 1.5 ? 2.0 : 0.0;
	const share: float32 = shadowed && mode < 2 ? input.vParams1.w - insetFlag : 0.0;
	// The rest of this function gives such a card the same colour, 1.4 times as slowly (GPU time of
	// 2000 cards, M1 Pro, 2026-12-25), because it passes every other mode's branches on the way.
	const edges = input.vBorders;
	if (mode == 0 && share > 0.99 && insetFlag == 0.0 && input.vParams0.x <= 0.0 &&
		edges.x == edges.y && edges.y == edges.z && edges.z == edges.w) {
		return withEffect(b, plainCard(input, p, half, aa), vec3f(1.0));
	}
	const radiiIn: Vec4f = share > 0.0 ? vec4f(input.vRadii.x) : input.vRadii;
	const borderless = max(max(input.vBorders.x, input.vBorders.y),
		max(input.vBorders.z, input.vBorders.w)) <= 0.0;
	const unrounded = max(max(radiiIn.x, radiiIn.y), max(radiiIn.z, radiiIn.w)) <= 0.0;
	if (mode == 0 && !filled && !shadowed && borderless && unrounded) {
		const alpha = input.vFill.w * coverageFromDistance(roundedRectDistance(p, half, 0.0), aa);
		return withEffect(b, vec4f(input.vFill.xyz * alpha, alpha), vec3f(1.0));
	}
	if (mode == 3) {
		const radii = clamp(input.vBorders, vec4f(0.0), vec4f(min(half.x, half.y)));
		const coverage = coverageFromDistance(
			roundedRectDistance(p, half, cornerRadius(p, radii)), aa);
		let texel = textureSample(b.uiTex, b.uiSmp,
			insideTile(input.vUvAa.xy, vec4f(input.vParams0, input.vParams1.z),
				vec2f(textureDimensions(b.uiTex, 0))));
		const keyTexel = input.vParams1.y > 0.5 && texel.w > 0.0 ? texel.xyz / texel.w : texel.xyz;
		if (input.vParams1.x > 0.5) {
			const gray = dot(texel.xyz, vec3f(0.2126, 0.7152, 0.0722));
			texel = vec4f(vec3f(gray), texel.w);
		}
		const fill = texel * input.vFill;
		const alpha = fill.w * coverage;
		const rgb = input.vParams1.y > 0.5 ? fill.xyz * (input.vFill.w * coverage) :
			fill.xyz * alpha;
		return withEffect(b, vec4f(rgb, alpha), keyTexel);
	}
	if (mode == 4) {
		const coverage = coverageFromDistance(underlineDistance(p, half, input.vBorders, aa), aa);
		const alpha = input.vFill.w * coverage;
		return withEffect(b, vec4f(input.vFill.xyz * alpha, alpha), vec3f(1.0));
	}
	if (mode == 5) {
		const reach = p.y < 0.0 ? input.vParams1.xy : input.vParams1.zw;
		const coverage = coverageFromDistance(
			selectionDistance(p, input.vBorders.xy, input.vBorders.z, reach), aa);
		const alpha = input.vFill.w * coverage;
		return withEffect(b, vec4f(input.vFill.xyz * alpha, alpha), vec3f(1.0));
	}
	if (mode == 1) {
		// A standalone drop or inset shadow. The box's half extents and blur ride in the borders
		// lane and the emitter inflates the quad (3 sigma plus offset plus spread for a drop,
		// nothing for an inset), so `half` is the quad's. vParams1 = (offsetX, offsetY, spread):
		// GPUI's drop rect dilated by the spread with the box's radii, its inset hole shrunk by
		// it with the radii shrunk alike (window.rs:4401-4445).
		const halfBox = input.vBorders.xy;
		const sigma = input.vBorders.z;
		const spread = input.vParams1.z;
		let alpha: float32 = 0.0;
		if (input.vBorders.w > 0.5) {
			const blur = castCoverage(input, p, max(halfBox - vec2f(spread), vec2f(0.0)),
				max(radiiIn - vec4f(spread), vec4f(0.0)), sigma, share);
			alpha = (1.0 - blur) * coverageFromDistance(
				roundedRectDistance(p, halfBox, cornerRadius(p, radiiIn)), aa);
		} else {
			alpha = castCoverage(input, p, halfBox + vec2f(spread), radiiIn, sigma, share);
		}
		return withEffect(b, vec4f(extra.xyz * (extra.w * alpha), extra.w * alpha), vec3f(1.0));
	}
	// A shadowed box is one instance (cardOneInstance): the quad carries the shadow's extent, so
	// the box's half is derived back from the emitter's margin, 3 sigma plus the offset per axis,
	// nothing for an inset. vParams1 = (offsetX, offsetY, sigma, 2 for an inset) while vExtra.a > 0,
	// vExtra the shadow colour; the margin is one contract with render.ms, as aaWidthForAffine is.
	let halfBox = half;
	const dropped = shadowed && insetFlag == 0.0;
	if (dropped) {
		halfBox = half - (vec2f(3.0 * input.vParams1.z) + abs(input.vParams1.xy));
	}
	const r = cornerRadius(p, radiiIn);
	const borders = max(input.vBorders, vec4f(0.0));
	if (!shadowed) {
		// GPUI's fast path for a point only the background reaches (shaders.wgsl fs_quad @a923622):
		// inside the straight borders and off the rounded corners. It takes the thicker of two
		// opposite sides, since a side past the middle also covers points of the other half.
		const deep = abs(p) - halfBox + vec2f(aa);
		const thick = vec2f(max(borders.x, borders.z), max(borders.y, borders.w));
		if (max(deep.x + thick.x, deep.y + thick.y) < 0.0 && min(deep.x, deep.y) + r < 0.0) {
			const fill = filled ? boxFillAt(input, p, halfBox, aa) : input.vFill;
			return withEffect(b, vec4f(fill.xyz * fill.w, fill.w), vec3f(1.0));
		}
	}
	const dOuter = roundedRectDistance(p, halfBox, r);
	// The border's inner edge is the outer rect inset per side, which moves its centre when two
	// opposite widths differ. CSS's inner corner keeps the outer arc's centre: a circle of what the
	// side leaves of the radius, an ellipse where its two sides differ.
	const inset = vec2f(borders.x + borders.z, borders.y + borders.w) * 0.5;
	const innerPoint = p - vec2f(borders.x - borders.z, borders.y - borders.w) * 0.5;
	const innerHalf = max(halfBox - inset, vec2f(0.0));
	const even = borders.x == borders.y && borders.y == borders.z && borders.z == borders.w;
	let dInner = roundedRectDistance(innerPoint, innerHalf, even ? max(r - borders.x, 0.0) : 0.0);
	if (!even && !unrounded) {
		const sides = vec2f(p.x < 0.0 ? borders.x : borders.z, p.y < 0.0 ? borders.y : borders.w);
		const arc = min(r, min(halfBox.x, halfBox.y));
		const q = abs(p) - (halfBox - vec2f(arc));
		const bend = vec2f(arc) - sides;
		if (min(min(q.x, q.y), min(bend.x, bend.y)) > 0.0) {
			dInner = sides.x == sides.y ? length(q) - bend.x : ellipseDistance(q, bend);
		}
	}
	// Area fractions, not a blend factor: the border covers the ring between the outer and the
	// inner edge, so a zero-width border has zero area (snap/zeroBorder: zero stays zero), and the
	// fill the inner rect plus what a dash gap or a translucent border colour lets through of the
	// ring.
	const outer = coverageFromDistance(dOuter, aa);
	const inner = coverageFromDistance(dInner, aa);
	let ring = max(outer - inner, 0.0);
	let under = inner;
	const fill = filled ? boxFillAt(input, p, halfBox, aa) : input.vFill;
	// vParams0.x is 1 minus the border colour's own alpha, before the node's fades it, plus 2 for
	// dashes. The faded alpha would show the fill under an opaque border as a card fades.
	if (input.vParams0.x > 0.0) {
		const dashed = input.vParams0.x > 1.5;
		const clear = dashed ? input.vParams0.x - 2.0 : input.vParams0.x;
		const dash = dashed ? dashedBorderAlpha(p, halfBox, radiiIn, borders, aa) : 1.0;
		ring *= dash;
		under = mix(inner, outer, 1.0 - (1.0 - clear) * dash);
	}
	const border = input.vBorder;
	let alpha = fill.w * under + border.w * ring;
	let rgb = fill.xyz * (fill.w * under) + border.xyz * (border.w * ring);
	if (shadowed && !dropped) {
		// Inset: the complement of the blurred hole, clipped to the element, over the fill and
		// under the border, GPUI's paint order (style.rs:711-740) and the multi-instance form's.
		const blurCov = castCoverage(input, p, halfBox, radiiIn, input.vParams1.z, share);
		const sAlpha = (1.0 - blurCov) * outer * extra.w;
		const fillAlpha = fill.w * inner;
		const under = extra.xyz * sAlpha + fill.xyz * fillAlpha * (1.0 - sAlpha);
		const underAlpha = sAlpha + fillAlpha * (1.0 - sAlpha);
		const ringAlpha = border.w * ring;
		rgb = border.xyz * ringAlpha + under * (1.0 - ringAlpha);
		alpha = ringAlpha + underAlpha * (1.0 - ringAlpha);
	} else if (shadowed) {
		const sAlpha = castCoverage(input, p, halfBox, radiiIn, input.vParams1.z, share) * extra.w;
		rgb = rgb + extra.xyz * sAlpha * (1.0 - alpha);
		alpha = alpha + sAlpha * (1.0 - alpha);
	}
	return withEffect(b, vec4f(rgb, alpha), vec3f(1.0));
}
