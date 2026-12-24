import { Scene2D } from "../node";
import { sinf, cosf } from "../../math/mat4";
import { AppTexture } from "../displayList";
import {
	imageQuad, setEffect, setSampler, setShader, clearShader, beginTarget, endTarget, blurPass,
} from "../draw";
import { Color, Tile, FilterKind, Smooth, vec2, rgba, premultipliedTargetTile } from "../types";
import { BlendMode } from "../../gpu/state";
import { FilterPlan } from "../filterPlan";
import { RenderTarget } from "../../gpu/target";
import { colorMatrixAlphaOnly, colorMatrixAlphaMask, NO_COLOR_MATRIX } from "../effect";
import { transparent } from "./colours";
import { acquireTarget } from "./targetPool";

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
		const dst: RenderTarget = acquireTarget(dw, dh);
		beginTarget(dst, dw as float32, dh as float32, 1.0, 0.0, 0.0, transparent);
		blitTarget(src, dw as float32, dh as float32);
		endTarget();
		src = dst;
		sw = dw;
		sh = dh;
		r = r * 0.5;
	}
	const tmp: RenderTarget = acquireTarget(sw, sh);
	beginTarget(tmp, sw as float32, sh as float32, 1.0, 0.0, 0.0, transparent);
	blurPass(src.asTexture(), 1.0 / (sw as float32), 0.0);
	endTarget();
	const out: RenderTarget = acquireTarget(sw, sh);
	beginTarget(out, sw as float32, sh as float32, 1.0, 0.0, 0.0, transparent);
	blurPass(tmp.asTexture(), 0.0, 1.0 / (sh as float32));
	endTarget();
	return out;
}

// One half-scale copy. `BlendMode.None` writes the source through instead of compositing it
// over the target's transparent black, which would otherwise darken every edge texel.
function blitTarget(src: RenderTarget, w: float32, h: float32): void {
	// The target starts with no colour effect, but its sampler inherits the scene default.
	// State both requirements explicitly: downsampling is linear-clamp and effect-free.
	setEffect(NO_COLOR_MATRIX, rgba(0.0, 0.0, 0.0, 0.0), rgba(0.0, 0.0, 0.0, 0.0));
	setSampler(Smooth.On, false);
	imageQuad(
		premultipliedTargetTile(src, w, h),
		vec2(0.0, 0.0), vec2(w, 0.0), vec2(w, h), vec2(0.0, h),
		rgba(1.0, 1.0, 1.0, 1.0), BlendMode.None);
}

// One step of a chain rendered into a target of its own, in device pixels from the origin, so
// the next step reads it like it read the subtree's target. `scale` is device pixels per
// logical pixel, which turns the step's logical radius and offset into pixels.
export function filterStage(
	s: Scene2D, i: int32, k: int32, src: RenderTarget, beside: RenderTarget, w: int32, h: int32,
	scale: float32,
): RenderTarget {
	const kind: FilterKind = s.filters[i].steps[k].kind;
	const radius: float32 = s.filters[i].steps[k].radius;
	const color: Color = s.filters[i].steps[k].color;
	const wf: float32 = w as float32;
	const hf: float32 = h as float32;
	const none: Color = rgba(0.0, 0.0, 0.0, 0.0);
	if (kind === FilterKind.Blur && radius <= 0.0) { return src; }
	// h2d.filter.Shader renders its screen shader over the subtree's target into a target of its
	// own (`h2d/filter/Shader.hx:72-77`); here the app's segment shades that copy.
	if (kind === FilterKind.Shader) {
		const shaded: RenderTarget = acquireTarget(w, h);
		beginTarget(shaded, wf, hf, 1.0, 0.0, 0.0, transparent);
		const bound: AppTexture[] = [];
		for (let t: int32 = 0; t < (s.filters[i].steps[k].shaderViews.length as int32); t++) {
			const view: uint32 = t == s.filters[i].steps[k].shaderInput ? src.asTexture()
				: t == s.filters[i].steps[k].shaderSource ? beside.asTexture()
				: s.filters[i].steps[k].shaderViews[t];
			bound.push({ view: view, sampler: s.filters[i].steps[k].shaderSamplers[t] });
		}
		setShader(s.filters[i].steps[k].shader, s.filters[i].steps[k].shaderBlock, bound);
		blitTarget(src, wf, hf);
		clearShader();
		endTarget();
		return shaded;
	}
	if (kind === FilterKind.ColorMatrix) {
		const graded: RenderTarget = acquireTarget(w, h);
		beginTarget(graded, wf, hf, 1.0, 0.0, 0.0, transparent);
		setEffect(s.filters[i].steps[k].matrix, color, none);
		setSampler(Smooth.On, false);
		imageQuad(premultipliedTargetTile(src, wf, hf), vec2(0.0, 0.0), vec2(wf, 0.0),
			vec2(wf, hf), vec2(0.0, hf), rgba(1.0, 1.0, 1.0, 1.0), BlendMode.Alpha);
		setEffect(NO_COLOR_MATRIX, none, none);
		endTarget();
		return graded;
	}
	if (kind === FilterKind.Mask) {
		const masked: RenderTarget = acquireTarget(w, h);
		beginTarget(masked, wf, hf, 1.0, 0.0, 0.0, transparent);
		blitTarget(src, wf, hf);
		// Any alpha above zero keeps the pixel unless smoothAlpha: an 8-bit coverage of 1/255 or
		// more saturates the gain, which is Heaps' `float(k.a > 0)`.
		setEffect(colorMatrixAlphaMask(s.filters[i].steps[k].smoothAlpha ? 1.0 : 255.0), none, none);
		imageQuad(premultipliedTargetTile(beside, wf, hf), vec2(0.0, 0.0), vec2(wf, 0.0),
			vec2(wf, hf), vec2(0.0, hf), rgba(1.0, 1.0, 1.0, 1.0), BlendMode.Multiply);
		setEffect(NO_COLOR_MATRIX, none, none);
		endTarget();
		return masked;
	}
	let blurred: RenderTarget = src;
	if (kind !== FilterKind.Outline && radius > 0.0) {
		blurred = blurTargetPooled(src, w, h, radius * scale);
	}
	const out: RenderTarget = acquireTarget(w, h);
	beginTarget(out, wf, hf, 1.0, 0.0, 0.0, transparent);
	if (kind === FilterKind.Blur) {
		blitTarget(blurred, wf, hf);
		endTarget();
		return out;
	}
	setEffect(colorMatrixAlphaOnly(kind === FilterKind.Outline ? color.a : s.filters[i].steps[k].gain),
		rgba(color.r, color.g, color.b, 0.0), none);
	setSampler(Smooth.On, false);
	const stamp: Tile = premultipliedTargetTile(blurred, wf, hf);
	const white: Color = rgba(1.0, 1.0, 1.0, 1.0);
	if (kind === FilterKind.Outline) {
		const step: float32 = 6.2831855 / (s.filters[i].steps[k].samples as float32);
		for (let n: int32 = 1; n <= s.filters[i].steps[k].samples; n++) {
			const ox: float32 = radius * scale * cosf(step * (n as float32));
			const oy: float32 = radius * scale * sinf(step * (n as float32));
			imageQuad(stamp, vec2(ox, oy), vec2(wf + ox, oy), vec2(wf + ox, hf + oy), vec2(ox, hf + oy),
				white, BlendMode.Max);
		}
	} else {
		const ox: float32 = kind === FilterKind.DropShadow ? s.filters[i].steps[k].offsetX * scale : 0.0;
		const oy: float32 = kind === FilterKind.DropShadow ? s.filters[i].steps[k].offsetY * scale : 0.0;
		const shadow: BlendMode = kind === FilterKind.Glow ? BlendMode.Add : BlendMode.Alpha;
		imageQuad(stamp, vec2(ox, oy), vec2(wf + ox, oy), vec2(wf + ox, hf + oy), vec2(ox, hf + oy),
			white, shadow);
	}
	setEffect(NO_COLOR_MATRIX, none, none);
	imageQuad(premultipliedTargetTile(src, wf, hf), vec2(0.0, 0.0), vec2(wf, 0.0), vec2(wf, hf),
		vec2(0.0, hf), white, BlendMode.Alpha);
	endTarget();
	return out;
}

export function compositeFilter(
	s: Scene2D, i: int32, src: RenderTarget, sharp: RenderTarget, plan: FilterPlan, xMin: float32,
	yMin: float32, na: float32, blend: BlendMode,
): void {
	const last: int32 = (s.filters[i].steps.length as int32) - 1;
	const kind: FilterKind = s.filters[i].steps[last].kind;
	const color: Color = s.filters[i].steps[last].color;
	const rtW: int32 = plan.width;
	const rtH: int32 = plan.height;
	const qx1: float32 = xMin + (rtW as float32) / plan.scale;
	const qy1: float32 = yMin + (rtH as float32) / plan.scale;
	const rtTile: Tile = premultipliedTargetTile(src, rtW as float32, rtH as float32);
	// Same reason as `blitTarget`: a composite that inherits the previous sibling's colour
	// matrix gets tinted, and one that inherits its sampler gets point-sampled. A render
	// target is always composited linear-clamp with no colour pipeline; the silhouette below
	// sets its own effect and puts this one back afterwards.
	setEffect(NO_COLOR_MATRIX, rgba(0.0, 0.0, 0.0, 0.0), rgba(0.0, 0.0, 0.0, 0.0));
	clearShader();
	setSampler(Smooth.On, false);
	if (kind === FilterKind.ColorMatrix) {
		setEffect(s.filters[i].steps[last].matrix, color, rgba(0.0, 0.0, 0.0, 0.0));
		imageQuad(rtTile, vec2(xMin, yMin), vec2(qx1, yMin), vec2(qx1, qy1), vec2(xMin, qy1),
			rgba(1.0, 1.0, 1.0, na), blend);
		setEffect(NO_COLOR_MATRIX, rgba(0.0, 0.0, 0.0, 0.0), rgba(0.0, 0.0, 0.0, 0.0));
		return;
	}
	if (kind === FilterKind.Blur || kind === FilterKind.Outline || kind === FilterKind.Mask ||
		kind === FilterKind.Shader) {
		imageQuad(rtTile, vec2(xMin, yMin), vec2(qx1, yMin), vec2(qx1, qy1), vec2(xMin, qy1),
			rgba(1.0, 1.0, 1.0, na), blend);
		return;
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
	setEffect(colorMatrixAlphaOnly(s.filters[i].steps[last].gain),
		rgba(color.r, color.g, color.b, 0.0), rgba(0.0, 0.0, 0.0, 0.0));
	const ox: float32 = kind === FilterKind.DropShadow ? s.filters[i].steps[last].offsetX : 0.0;
	const oy: float32 = kind === FilterKind.DropShadow ? s.filters[i].steps[last].offsetY : 0.0;
	const fblend: BlendMode = kind === FilterKind.Glow ? BlendMode.Add : BlendMode.Alpha;
	imageQuad(rtTile, vec2(xMin + ox, yMin + oy), vec2(qx1 + ox, yMin + oy),
		vec2(qx1 + ox, qy1 + oy), vec2(xMin + ox, qy1 + oy), rgba(1.0, 1.0, 1.0, na), fblend);
	setEffect(NO_COLOR_MATRIX, rgba(0.0, 0.0, 0.0, 0.0), rgba(0.0, 0.0, 0.0, 0.0));
	const sharpTile: Tile = premultipliedTargetTile(sharp, rtW as float32, rtH as float32);
	imageQuad(sharpTile, vec2(xMin, yMin), vec2(qx1, yMin), vec2(qx1, qy1), vec2(xMin, qy1),
		rgba(1.0, 1.0, 1.0, na), blend);
}
