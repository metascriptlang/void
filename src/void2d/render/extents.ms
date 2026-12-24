import { Scene2D, DrawKind, NO_FRAME } from "../node";
import { currentRenderScale, FRINGE_HALF_WIDTH } from "../draw";
import { NO_LABEL_TEXT, labelTexts, LabelText, NO_CURSOR } from "../labelText";
import { Vec2, Tile, Transform2D, Bounds2D, vec2 } from "../types";
import { sqrtf } from "../../math/mat4";
import { NO_BOX_STYLE, BoxShadow, boxStyles } from "../boxStyle";
import { axisAligned, snapOffset, snapBoxEdges } from "../snap";
import { tileBounds } from "./tiles";

export const SELECTION_MARGIN: float32 = 8.0;

export function animFrame(s: Scene2D, i: int32): int32 {
	if (s.kinds[i] !== DrawKind.Anim) { return NO_FRAME; }
	return s.anims[s.payloads[i]].frameIndex();
}

function placedBounds(t: Tile, w: float32, h: float32): Bounds2D {
	const dx: float32 = tileOffsetX(t, w);
	const dy: float32 = tileOffsetY(t, h);
	return { xMin: dx, yMin: dy, xMax: dx + w, yMax: dy + h };
}

function showsEditing(s: Scene2D, i: int32): boolean {
	if (s.payloads[i] == NO_LABEL_TEXT) { return false; }
	const text: LabelText = labelTexts[s.payloads[i]];
	return text.highlighted() || text.cursorIndex != NO_CURSOR;
}

export function tileOffsetX(t: Tile, width: float32): float32 {
	return t.w != 0.0 ? t.dx * width / t.w : t.dx;
}

export function tileOffsetY(t: Tile, height: float32): float32 {
	return t.h != 0.0 ? t.dy * height / t.h : t.dy;
}

when (voidTextOutline) {
	function outlineReach(s: Scene2D, i: int32): float32 {
		const payload: int32 = s.payloads[i];
		if (payload == NO_LABEL_TEXT) { return 0.0; }
		const text: LabelText = labelTexts[payload];
		if (!(text.outlineWidth > 0.0) || !(text.outlineColor.a > 0.0)) { return 0.0; }
		const world = s.worlds[i];
		const det: float32 = Math.abs(world.a * world.d - world.b * world.c) as float32;
		const linear: float32 = Math.sqrt(det) as float32;
		const devicePerLocal: float32 = linear * currentRenderScale();
		if (!(devicePerLocal > 0.0)) { return text.outlineWidth; }
		return text.outlineWidth + 1.0 / devicePerLocal;
	}
} else {
	function outlineReach(s: Scene2D, i: int32): float32 {
		return 0.0;
	}
}

export function localBounds(s: Scene2D, i: int32, query: boolean): Bounds2D {
	const own: Bounds2D = ownBounds(s, i, query);
	if (query || s.kinds[i] !== DrawKind.Label) { return own; }
	const reach: float32 = outlineReach(s, i);
	if (reach <= 0.0) { return own; }
	return {
		xMin: own.xMin - reach, yMin: own.yMin - reach,
		xMax: own.xMax + reach, yMax: own.yMax + reach,
	};
}

function ownBounds(s: Scene2D, i: int32, query: boolean): Bounds2D {
	const kind: DrawKind = s.kinds[i];
	const payload: int32 = s.payloads[i];
	const w: float32 = s.contents[i].w;
	const h: float32 = s.contents[i].h;
	if (kind === DrawKind.Label && !query && showsEditing(s, i)) {
		const lineSpacing: float32 = labelTexts[payload].style.lineSpacing;
		const leading: float32 = lineSpacing > 0.0 ? lineSpacing * 0.5 : 0.0;
		return {
			xMin: s.bounds[i].xMin - SELECTION_MARGIN, yMin: s.bounds[i].yMin - leading,
			xMax: labelTexts[payload].rowsXMax + SELECTION_MARGIN, yMax: s.bounds[i].yMax + leading,
		};
	}
	if (kind === DrawKind.Label && payload != NO_LABEL_TEXT &&
		(labelTexts[payload].runs.length as int32) > 0) {
		return {
			xMin: s.bounds[i].xMin, yMin: s.bounds[i].yMin,
			xMax: labelTexts[payload].rowsXMax, yMax: s.bounds[i].yMax,
		};
	}
	if (kind === DrawKind.TileGroup) {
		tileBounds(s, i);
		return s.bounds[i];
	}
	if (kind === DrawKind.Graphics || kind === DrawKind.Label) {
		return s.bounds[i];
	}
	if (kind === DrawKind.Selection) {
		return { xMin: -SELECTION_MARGIN, yMin: 0.0, xMax: w + SELECTION_MARGIN, yMax: h };
	}
	if (kind === DrawKind.Sprite || kind === DrawKind.Anim || kind === DrawKind.ScaleGrid) {
		const frame: int32 = animFrame(s, i);
		if (frame != NO_FRAME) { return placedBounds(s.anims[payload].frames[frame], w, h); }
		return placedBounds(s.contents[i].tile, w, h);
	}
	return { xMin: 0.0, yMin: 0.0, xMax: w, yMax: h };
}

function fringeBounds(lb: Bounds2D, world: Transform2D): Bounds2D {
	const det: float32 = world.a * world.d - world.b * world.c;
	const scale: float32 = currentRenderScale();
	if (det == 0.0 || !(scale > 0.0)) { return lb; }
	const reach: float32 = 2.0 * FRINGE_HALF_WIDTH / (scale * (det < 0.0 ? -det : det));
	const x: float32 = reach * sqrtf(world.c * world.c + world.d * world.d);
	const y: float32 = reach * sqrtf(world.a * world.a + world.b * world.b);
	return { xMin: lb.xMin - x, yMin: lb.yMin - y, xMax: lb.xMax + x, yMax: lb.yMax + y };
}

export function boxRenderBounds(s: Scene2D, i: int32, world: Transform2D, lb: Bounds2D): Bounds2D {
	if (s.kinds[i] === DrawKind.Graphics && s.meshes[s.payloads[i]].fringed) {
		return fringeBounds(lb, world);
	}
	if (s.kinds[i] !== DrawKind.Rect) { return lb; }
	let xMin: float32 = lb.xMin;
	let yMin: float32 = lb.yMin;
	let xMax: float32 = lb.xMax;
	let yMax: float32 = lb.yMax;
	const aligned: boolean = axisAligned(world.a, world.b, world.c, world.d);
	const scale: float32 = currentRenderScale();
	let deviceAX: float32 = 0.0;
	let deviceDX: float32 = 0.0;
	if (aligned) {
		deviceAX = world.a * scale;
		deviceDX = world.d * scale;
		const snapped = snapBoxEdges(
			xMin, yMin, xMax - xMin, yMax - yMin,
			deviceAX, world.tx * scale, deviceDX, world.ty * scale,
		);
		xMin = snapped[0];
		yMin = snapped[1];
		xMax = xMin + snapped[2];
		yMax = yMin + snapped[3];
	}
	if (s.payloads[i] == NO_BOX_STYLE) {
		return { xMin: xMin, yMin: yMin, xMax: xMax, yMax: yMax };
	}
	const margin: Vec2 = dropMargin(boxStyles[s.payloads[i]].shadows, aligned, deviceAX, deviceDX);
	return {
		xMin: xMin - margin.x, yMin: yMin - margin.y, xMax: xMax + margin.x, yMax: yMax + margin.y,
	};
}

export function shadowOffset(offset: float32, aligned: boolean, device: float32): float32 {
	return aligned ? snapOffset(offset * device) / device : offset;
}

export function dropMargin(
	shadows: Readonly<Span<BoxShadow>>, aligned: boolean, deviceAX: float32, deviceDX: float32,
): Vec2 {
	let mx: float32 = 0.0;
	let my: float32 = 0.0;
	for (const shadow of shadows) {
		if (shadow.inset || !(shadow.color.a > 0.0)) { continue; }
		const grow: float32 = shadow.spread > 0.0 ? shadow.spread : 0.0;
		const reach: float32 = 3.0 * shadow.blur + grow;
		const ox: float32 = shadowOffset(shadow.offsetX, aligned, deviceAX);
		const oy: float32 = shadowOffset(shadow.offsetY, aligned, deviceDX);
		const x: float32 = reach + (ox < 0.0 ? -ox : ox);
		const y: float32 = reach + (oy < 0.0 ? -oy : oy);
		if (x > mx) { mx = x; }
		if (y > my) { my = y; }
	}
	return vec2(mx, my);
}
