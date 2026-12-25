import { Scene2D } from "../node";
import {
	drawUiInstance, drawUiInstancePart, instancePartsAvailable, glyphPageView, currentRenderScale,
} from "../draw";
import { InstanceMode, UiInstance, uiInstance } from "../instance";
import { boxInterior, stripsAround } from "../boxInterior";
import { firstGlyphPageHandle } from "../labelText";
import { Vec2, Color, Transform2D, Bounds2D, vec2, rgba } from "../types";
import { BlendMode } from "../../gpu/state";
import {
	NO_BOX_STYLE, BorderStyle, BorderWidths, BoxFill, BoxFillKind, BoxShadow, CornerRadii,
	boxStyles,
} from "../boxStyle";
import { GradientSpace } from "../gradient";
import { axisAligned, snapStroke } from "../snap";
import { transparent, faded } from "./colours";
import { shadowOffset, dropMargin } from "./extents";
import { rowUnseen } from "./unseen";
import { ImageViewId } from "../../gpu/handles";

export function sharedGlyphView(): ImageViewId {
	return glyphPageView(firstGlyphPageHandle());
}

function fillFlags(f: BoxFill): float32 {
	const oklab: float32 = f.space == GradientSpace.Oklab ? 1.0 : 0.0;
	const dither: float32 = f.dither ? 2.0 : 0.0;
	return oklab + dither;
}

function fillParams(f: BoxFill): [float32, float32, float32, float32] {
	match (f.kind) {
		BoxFillKind.Linear => { return [f.angle, f.fromStop, f.toStop, 0.0]; },
		BoxFillKind.Slash => { return [f.stripe, f.gap, 0.0, 0.0]; },
		BoxFillKind.Checker => { return [f.cell, 0.0, 0.0, 0.0]; },
		BoxFillKind.Solid => { return [0.0, 0.0, 0.0, 0.0]; },
	}
}

function drawBoxShadow(
	world: Transform2D, at: Vec2, w: float32, h: float32, half: Vec2,
	radii: [float32, float32, float32, float32], shadow: BoxShadow,
	aligned: boolean, deviceAX: float32, deviceDX: float32, na: float32, blend: BlendMode,
): void {
	const c: Color = shadow.color;
	const smallest: float32 = half.x < half.y ? half.x : half.y;
	const spread: float32 = !shadow.inset && shadow.spread < -smallest ? -smallest : shadow.spread;
	drawUiInstance(sharedGlyphView(), blend, {
		...uiInstance(InstanceMode.Shadow, world, at.x, at.y, w, h, transparent),
		uvRadii: radii,
		borders: [half.x, half.y, shadow.blur, shadow.inset ? 1.0 : 0.0],
		params1: [
			shadowOffset(shadow.offsetX, aligned, deviceAX),
			shadowOffset(shadow.offsetY, aligned, deviceDX),
			spread,
			0.0,
		],
		extra: rgba(c.r, c.g, c.b, c.a * na),
	});
}

// GPUI's insert_quad (window.rs:5283 @a923622) for a box with a border and no fill: the box again
// for each strip around its interior, so the interior is not shaded for nothing. A filled box stays
// whole, because without a depth pass its parts shade the same pixels.
function emitHollowBox(box: UiInstance, scale: float32, blend: BlendMode): boolean {
	const deviceX: float32 = box.affine.a * scale;
	const deviceY: float32 = box.affine.d * scale;
	const most: float32 = deviceX > deviceY ? deviceX : deviceY;
	const [tl, tr, br, bl] = box.uvRadii;
	const [left, top, right, bottom] = box.borders;
	const whole: Bounds2D = {
		xMin: box.x * scale, yMin: box.y * scale,
		xMax: box.x * scale + box.w * deviceX, yMax: box.y * scale + box.h * deviceY,
	};
	const inside = boxInterior(whole, [tl * most, tr * most, br * most, bl * most],
		[left * deviceX, top * deviceY, right * deviceX, bottom * deviceY]);
	if (inside == null) { return false; }
	for (const part of stripsAround(whole, inside)) {
		drawUiInstancePart(sharedGlyphView(), blend, box, {
			xMin: part.xMin / scale, yMin: part.yMin / scale,
			xMax: part.xMax / scale, yMax: part.yMax / scale,
		});
	}
	return true;
}

// cardOneInstance: one visible shadow with no spread over a solid fill is ONE instance carrying
// shadow, fill and border; an inset one also needs an opaque solid border, because its shader path
// draws no fill under the ring. Anything else is GPUI's paint order as instances: drop shadows, the
// fill, inset shadows, then the border. The visible box is snapped before its quad is inflated,
// otherwise a fractional shadow margin moves the reconstructed fill edge off the device grid.
export function emitBox(
	s: Scene2D, i: int32, world: Transform2D, na: float32, col: Color, blend: BlendMode,
	quad: Bounds2D,
): void {
	const at = vec2(quad.xMin, quad.yMin) * world;
	const w: float32 = quad.xMax - quad.xMin;
	const h: float32 = quad.yMax - quad.yMin;
	const payload: int32 = s.payloads[i];
	if (payload == NO_BOX_STYLE) {
		drawUiInstance(sharedGlyphView(), blend,
			uiInstance(InstanceMode.Box, world, at.x, at.y, w, h, col));
		return;
	}
	const aligned: boolean = axisAligned(world.a, world.b, world.c, world.d);
	const scale: float32 = currentRenderScale();
	const deviceAX: float32 = aligned ? world.a * scale : 0.0;
	const deviceDX: float32 = aligned ? world.d * scale : 0.0;
	const corner: CornerRadii = boxStyles[payload].radii;
	const side: BorderWidths = boxStyles[payload].borders;
	const fill: BoxFill = boxStyles[payload].fill;
	const radii: [float32, float32, float32, float32] =
		[corner.topLeft, corner.topRight, corner.bottomRight, corner.bottomLeft];
	let borders: [float32, float32, float32, float32] =
		[side.left, side.top, side.right, side.bottom];
	if (aligned) {
		borders = [
			snapStroke(borders[0] * deviceAX) / deviceAX,
			snapStroke(borders[1] * deviceDX) / deviceDX,
			snapStroke(borders[2] * deviceAX) / deviceAX,
			snapStroke(borders[3] * deviceDX) / deviceDX,
		];
	}
	const source: Color = boxStyles[payload].borderColor;
	const edge: Color = rgba(source.r, source.g, source.b, source.a * na);
	const bordered: boolean = borders[0] + borders[1] + borders[2] + borders[3] > 0.0;
	const dashes: float32 = boxStyles[payload].borderStyle === BorderStyle.Dashed ? 2.0 : 0.0;
	const seeThrough: float32 = dashes + (bordered ? 1.0 - source.a : 0.0);
	let visible: int32 = 0;
	let insets: int32 = 0;
	let only: int32 = 0;
	for (let k: int32 = 0; k < (boxStyles[payload].shadows.length as int32); k++) {
		if (!(boxStyles[payload].shadows[k].color.a > 0.0)) { continue; }
		visible = visible + 1;
		only = k;
		if (boxStyles[payload].shadows[k].inset) { insets = insets + 1; }
	}
	const filled: boolean = fill.kind !== BoxFillKind.Solid;
	const oneCard: boolean = visible == 0 || (visible == 1 &&
		boxStyles[payload].shadows[only].spread == 0.0 && (insets == 0 || seeThrough == 0.0));
	if (!filled && oneCard) {
		let params1: [float32, float32, float32, float32] = [0.0, 0.0, 0.0, 0.0];
		let extra: Color = transparent;
		if (visible == 1) {
			const shadow: BoxShadow = boxStyles[payload].shadows[only];
			params1 = [
				shadowOffset(shadow.offsetX, aligned, deviceAX),
				shadowOffset(shadow.offsetY, aligned, deviceDX),
				shadow.blur,
				shadow.inset ? 2.0 : 0.0,
			];
			extra = rgba(shadow.color.r, shadow.color.g, shadow.color.b, shadow.color.a * na);
		}
		const box: UiInstance = {
			...uiInstance(InstanceMode.Box, world, at.x, at.y, w, h, col),
			uvRadii: radii,
			borders: borders,
			params: [seeThrough, 0.0, 0.0],
			params1: params1,
			border: edge,
			extra: extra,
		};
		const hollow: boolean = aligned && visible == 0 && col.a <= 0.0 &&
			rowUnseen(s, i, 0.0) && instancePartsAvailable();
		if (!hollow || !emitHollowBox(box, scale, blend)) {
			drawUiInstance(sharedGlyphView(), blend, box);
		}
		return;
	}
	const margin: Vec2 = dropMargin(boxStyles[payload].shadows, aligned, deviceAX, deviceDX);
	const boxAt = vec2(quad.xMin + margin.x, quad.yMin + margin.y) * world;
	const bw: float32 = w - 2.0 * margin.x;
	const bh: float32 = h - 2.0 * margin.y;
	const half: Vec2 = vec2(bw * 0.5, bh * 0.5);
	for (const shadow of boxStyles[payload].shadows) {
		if (shadow.inset || !(shadow.color.a > 0.0)) { continue; }
		drawBoxShadow(world, at, w, h, half, radii, shadow, aligned, deviceAX, deviceDX, na, blend);
	}
	const under: float32 = insets > 0 && seeThrough > 0.0 ? 1.0 : seeThrough;
	drawUiInstance(sharedGlyphView(), blend, {
		...uiInstance(InstanceMode.Box, world, boxAt.x, boxAt.y, bw, bh,
			filled ? fill.from.faded(na) : col),
		uvRadii: radii,
		borders: borders,
		params: [under, (fill.kind as int32) as float32, fillFlags(fill)],
		params1: fillParams(fill),
		border: insets > 0 ? transparent : edge,
		extra: filled ? fill.to.faded(na) : transparent,
	});
	if (insets == 0) { return; }
	for (const shadow of boxStyles[payload].shadows) {
		if (!shadow.inset || !(shadow.color.a > 0.0)) { continue; }
		drawBoxShadow(world, boxAt, bw, bh, half, radii, shadow, aligned, deviceAX, deviceDX, na,
			blend);
	}
	if (edge.a > 0.0 && bordered) {
		drawUiInstance(sharedGlyphView(), blend, {
			...uiInstance(InstanceMode.Box, world, boxAt.x, boxAt.y, bw, bh, transparent),
			uvRadii: radii,
			borders: borders,
			params: [seeThrough, 0.0, 0.0],
			border: edge,
		});
	}
}
