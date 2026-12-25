import { Scene2D } from "../node";
import { sinf, cosf } from "../../math/mat4";
import { AppTexture } from "../displayList";
import {
	imageQuad, setEffect, setSampler, setShader, clearShader, beginTarget, endTarget, blurPass,
} from "../draw";
import {
	Vec2, Color, Tile, FilterKind, Smooth, vec2, rgba, premultipliedTargetTile,
} from "../types";
import { BlendMode } from "../../gpu/state";
import { FilterPlan } from "../filterPlan";
import { RenderTarget } from "../../gpu/target";
import { colorMatrixAlphaOnly, colorMatrixAlphaMask, NO_COLOR_MATRIX } from "../effect";
import { transparent } from "./colours";
import { acquireTarget } from "./targetPool";
import { ImageViewId } from "../../gpu/handles";

const white: Color = rgba(1.0, 1.0, 1.0, 1.0);

function openTarget(w: int32, h: int32): RenderTarget {
	const target: RenderTarget = acquireTarget(w, h);
	beginTarget(target, w as float32, h as float32, 1.0, 0.0, 0.0, transparent);
	return target;
}

function clearEffect(): void { setEffect(NO_COLOR_MATRIX, transparent, transparent); }

function drawRect(
	t: Tile, x0: float32, y0: float32, x1: float32, y1: float32, tint: Color, blend: BlendMode,
): void {
	imageQuad(t, vec2(x0, y0), vec2(x1, y0), vec2(x1, y1), vec2(x0, y1), tint, blend);
}

// Guardrail 3: downsample by 2^k, then blur at a one-texel step - never widen the tap
// spacing. The shader is a five-tap linear-sampled Gaussian whose offsets (1.384615 and
// 3.230769 texels) are the classic sigma-2 kernel, so it is only a Gaussian when `dir` is one
// texel. The pre-P1 code passed `radius / size`, which put the outer taps at 3.2 * radius
// texels: at radius 12 that samples 39 texels away and the result is a comb, not a blur.
// Halving until the radius is about two texels keeps the kernel in its valid regime and makes
// a wide blur cheaper rather than more wrong.
export function blurTargetPooled(
	rt: RenderTarget,
	w: int32,
	h: int32,
	radius: float32,
): RenderTarget {
	let src: RenderTarget = rt;
	let sw: int32 = w;
	let sh: int32 = h;
	let r: float32 = radius;
	while (r > 2.0 && sw >= 8 && sh >= 8) {
		const dw: int32 = sw / 2;
		const dh: int32 = sh / 2;
		const dst: RenderTarget = openTarget(dw, dh);
		blitTarget(src, dw as float32, dh as float32);
		endTarget();
		src = dst;
		sw = dw;
		sh = dh;
		r = r * 0.5;
	}
	const tmp: RenderTarget = openTarget(sw, sh);
	blurPass(src.asTexture(), 1.0 / (sw as float32), 0.0);
	endTarget();
	const out: RenderTarget = openTarget(sw, sh);
	blurPass(tmp.asTexture(), 0.0, 1.0 / (sh as float32));
	endTarget();
	return out;
}

// One half-scale copy. `BlendMode.None` writes the source through instead of compositing it
// over the target's transparent black, which would otherwise darken every edge texel.
function blitTarget(src: RenderTarget, w: float32, h: float32): void {
	// The target starts with no colour effect, but its sampler inherits the scene default.
	// State both requirements explicitly: downsampling is linear-clamp and effect-free.
	clearEffect();
	setSampler(Smooth.On, false);
	drawRect(premultipliedTargetTile(src, w, h), 0.0, 0.0, w, h, white, BlendMode.None);
}

// One step of a chain rendered into a target of its own, in device pixels from the origin, so
// the next step reads it like it read the subtree's target. `scale` is device pixels per
// logical pixel, which turns the step's logical radius and offset into pixels.
export function filterStage(
	s: Scene2D, i: int32, k: int32, src: RenderTarget, beside: RenderTarget, w: int32, h: int32,
	scale: float32,
): RenderTarget {
	return match (s.filters[i].steps[k].kind) {
		FilterKind.Shader => shadeStep(s, i, k, src, beside, w, h),
		FilterKind.ColorMatrix => gradeStep(s, i, k, src, w, h),
		FilterKind.Mask => maskStep(s.filters[i].steps[k].smoothAlpha, src, beside, w, h),
		FilterKind.Blur => blurStep(s.filters[i].steps[k].radius, src, w, h, scale),
		FilterKind.Outline => outlineStep(s, i, k, src, w, h, scale),
		FilterKind.Glow | FilterKind.DropShadow | FilterKind.None =>
			haloStep(s, i, k, src, w, h, scale),
	};
}

// h2d.filter.Shader renders its screen shader over the subtree's target into a target of its
// own (`h2d/filter/Shader.hx:72-77`); here the app's segment shades that copy.
function shadeStep(
	s: Scene2D, i: int32, k: int32, src: RenderTarget, beside: RenderTarget, w: int32, h: int32,
): RenderTarget {
	const shaded: RenderTarget = openTarget(w, h);
	const bound: AppTexture[] = [];
	for (let t: int32 = 0; t < (s.filters[i].steps[k].shaderViews.length as int32); t++) {
		const view: ImageViewId = t == s.filters[i].steps[k].shaderInput ? src.asTexture()
			: t == s.filters[i].steps[k].shaderSource ? beside.asTexture()
			: s.filters[i].steps[k].shaderViews[t];
		bound.push({ view: view, sampler: s.filters[i].steps[k].shaderSamplers[t] });
	}
	setShader(s.filters[i].steps[k].shader, s.filters[i].steps[k].shaderBlock, bound);
	blitTarget(src, w as float32, h as float32);
	clearShader();
	endTarget();
	return shaded;
}

function gradeStep(
	s: Scene2D, i: int32, k: int32, src: RenderTarget, w: int32, h: int32,
): RenderTarget {
	const wf: float32 = w as float32;
	const hf: float32 = h as float32;
	const graded: RenderTarget = openTarget(w, h);
	setEffect(s.filters[i].steps[k].matrix, s.filters[i].steps[k].color, transparent);
	setSampler(Smooth.On, false);
	drawRect(premultipliedTargetTile(src, wf, hf), 0.0, 0.0, wf, hf, white, BlendMode.Alpha);
	clearEffect();
	endTarget();
	return graded;
}

function maskStep(
	smoothAlpha: boolean, src: RenderTarget, mask: RenderTarget, w: int32, h: int32,
): RenderTarget {
	const wf: float32 = w as float32;
	const hf: float32 = h as float32;
	const masked: RenderTarget = openTarget(w, h);
	blitTarget(src, wf, hf);
	// Any alpha above zero keeps the pixel unless smoothAlpha: an 8-bit coverage of 1/255 or
	// more saturates the gain, which is Heaps' `float(k.a > 0)`.
	setEffect(colorMatrixAlphaMask(smoothAlpha ? 1.0 : 255.0), transparent, transparent);
	drawRect(premultipliedTargetTile(mask, wf, hf), 0.0, 0.0, wf, hf, white, BlendMode.Multiply);
	clearEffect();
	endTarget();
	return masked;
}

function blurStep(
	radius: float32, src: RenderTarget, w: int32, h: int32, scale: float32,
): RenderTarget {
	if (radius <= 0.0) { return src; }
	const blurred: RenderTarget = blurTargetPooled(src, w, h, radius * scale);
	const out: RenderTarget = openTarget(w, h);
	blitTarget(blurred, w as float32, h as float32);
	endTarget();
	return out;
}

function outlineStep(
	s: Scene2D, i: int32, k: int32, src: RenderTarget, w: int32, h: int32, scale: float32,
): RenderTarget {
	const wf: float32 = w as float32;
	const hf: float32 = h as float32;
	const color: Color = s.filters[i].steps[k].color;
	const radius: float32 = s.filters[i].steps[k].radius;
	const out: RenderTarget = openTarget(w, h);
	beginSilhouette(color, color.a);
	const stamp: Tile = premultipliedTargetTile(src, wf, hf);
	const turn: float32 = 6.2831855 / (s.filters[i].steps[k].samples as float32);
	for (let n: int32 = 1; n <= s.filters[i].steps[k].samples; n++) {
		const ox: float32 = radius * scale * cosf(turn * (n as float32));
		const oy: float32 = radius * scale * sinf(turn * (n as float32));
		drawRect(stamp, ox, oy, wf + ox, hf + oy, white, BlendMode.Max);
	}
	clearEffect();
	drawRect(stamp, 0.0, 0.0, wf, hf, white, BlendMode.Alpha);
	endTarget();
	return out;
}

function haloStep(
	s: Scene2D, i: int32, k: int32, src: RenderTarget, w: int32, h: int32, scale: float32,
): RenderTarget {
	const wf: float32 = w as float32;
	const hf: float32 = h as float32;
	const kind: FilterKind = s.filters[i].steps[k].kind;
	const radius: float32 = s.filters[i].steps[k].radius;
	const blurred: RenderTarget =
		radius > 0.0 ? blurTargetPooled(src, w, h, radius * scale) : src;
	const out: RenderTarget = openTarget(w, h);
	beginSilhouette(s.filters[i].steps[k].color, s.filters[i].steps[k].gain);
	const by: Vec2 = haloOffset(s, i, k);
	const ox: float32 = by.x * scale;
	const oy: float32 = by.y * scale;
	drawRect(
		premultipliedTargetTile(blurred, wf, hf), ox, oy, wf + ox, hf + oy, white, haloBlend(kind));
	clearEffect();
	drawRect(premultipliedTargetTile(src, wf, hf), 0.0, 0.0, wf, hf, white, BlendMode.Alpha);
	endTarget();
	return out;
}

function beginSilhouette(color: Color, gain: float32): void {
	setEffect(colorMatrixAlphaOnly(gain), rgba(color.r, color.g, color.b, 0.0), transparent);
	setSampler(Smooth.On, false);
}

function haloOffset(s: Scene2D, i: int32, k: int32): Vec2 {
	if (s.filters[i].steps[k].kind !== FilterKind.DropShadow) { return vec2(0.0, 0.0); }
	return vec2(s.filters[i].steps[k].offsetX, s.filters[i].steps[k].offsetY);
}

function haloBlend(kind: FilterKind): BlendMode {
	return kind === FilterKind.Glow ? BlendMode.Add : BlendMode.Alpha;
}

// Same reason as `blitTarget`: a composite that inherits the previous sibling's colour
// matrix gets tinted, and one that inherits its sampler gets point-sampled. A render
// target is always composited linear-clamp with no colour pipeline; a silhouette sets its
// own effect and puts this one back afterwards.
function beginComposite(): void {
	clearEffect();
	clearShader();
	setSampler(Smooth.On, false);
}

export function compositePlane(
	src: RenderTarget, plan: FilterPlan, xMin: float32, yMin: float32, na: float32,
	blend: BlendMode,
): void {
	const w: float32 = plan.width as float32;
	const h: float32 = plan.height as float32;
	beginComposite();
	drawRect(premultipliedTargetTile(src, w, h), xMin, yMin, xMin + w / plan.scale,
		yMin + h / plan.scale, rgba(1.0, 1.0, 1.0, na), blend);
}

// Glow and DropShadow composite a tinted silhouette of the blur, then the sharp original
// on top, both at the accumulated alpha.
//
// Both halves used to be wrong here and a whole phase of green filter goldens missed it.
// The sharp copy was produced by `drawContent(n, na, ...)` - a SECOND walk of the subtree
// straight into the swapchain - and `drawContent` opens with `na = a * n.alpha`, so the
// alpha was applied twice and the copy drew at `a * alpha^2`. Measured on
// `filter/dropShadowAlpha` before this line changed: the subject's interior read
// (76, 68, 45), which is `0.25 * subject + 0.75 * clear` to the byte, against
// (131, 113, 60) for the once-applied value.
//
// It is composited from `rt` now, which already holds the subtree at alpha 1 - that is
// what h2d does (`h2d/filter/Glow.hx` draws the blurred pass and then the source texture,
// not a re-render) - so the group composites exactly once, the second walk is gone, and
// the "one walk, one sync" this function claims is true for these two kinds as well.
export function compositeFilter(
	s: Scene2D, i: int32, src: RenderTarget, sharp: RenderTarget, plan: FilterPlan, xMin: float32,
	yMin: float32, na: float32, blend: BlendMode,
): void {
	const last: int32 = (s.filters[i].steps.length as int32) - 1;
	const kind: FilterKind = s.filters[i].steps[last].kind;
	const color: Color = s.filters[i].steps[last].color;
	const w: float32 = plan.width as float32;
	const h: float32 = plan.height as float32;
	const xMax: float32 = xMin + w / plan.scale;
	const yMax: float32 = yMin + h / plan.scale;
	const tile: Tile = premultipliedTargetTile(src, w, h);
	const tint: Color = rgba(1.0, 1.0, 1.0, na);
	beginComposite();
	match (kind) {
		FilterKind.ColorMatrix => {
			setEffect(s.filters[i].steps[last].matrix, color, transparent);
			drawRect(tile, xMin, yMin, xMax, yMax, tint, blend);
			clearEffect();
		},
		FilterKind.Blur | FilterKind.Outline | FilterKind.Mask | FilterKind.Shader => {
			drawRect(tile, xMin, yMin, xMax, yMax, tint, blend);
		},
		FilterKind.Glow | FilterKind.DropShadow | FilterKind.None => {
			setEffect(colorMatrixAlphaOnly(s.filters[i].steps[last].gain),
				rgba(color.r, color.g, color.b, 0.0), transparent);
			const by: Vec2 = haloOffset(s, i, last);
			drawRect(tile, xMin + by.x, yMin + by.y, xMax + by.x, yMax + by.y, tint,
				haloBlend(kind));
			clearEffect();
			drawRect(premultipliedTargetTile(sharp, w, h), xMin, yMin, xMax, yMax, tint, blend);
		},
	}
}
