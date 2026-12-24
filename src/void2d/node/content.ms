import { Color, Tile } from "../types";
import { IconId, allocateIconPlacement, retargetIconPlacement } from "../icon";
import { DrawKind, Changed, Content2D } from "./records";
import { NO_PAYLOAD, Scene2D } from "./store";
import { NodeRef, refOf, liveRow, markChanged, requireKind } from "./nodeRef";
import { newRow, sized } from "./rows";
import { stop } from "../stop";

export function content(this n: NodeRef): Content2D {
	return n.scene.contents[n.liveRow("content")];
}

export function putContent(this s: Scene2D, i: int32, c: Content2D): void {
	if (s.contents[i] == c) { return; }
	s.contents[i] = c;
	s.markChanged(i, Changed.Content);
}

export function setContent(this n: NodeRef, c: Content2D): NodeRef {
	n.scene.putContent(n.liveRow("setContent"), c);
	return n;
}

export function setSize(this n: NodeRef, w: float32, h: float32): NodeRef {
	const i: int32 = n.liveRow("setSize");
	n.scene.putContent(i, { ...n.scene.contents[i], w: w, h: h });
	return n;
}

function stopOnBadIconSize(w: float32, h: float32): void {
	stop(`icon asked for a ${w}x${h} box; both sides must be zero or more`);
}

export function icon(this s: Scene2D, id: IconId, w: float32, h: float32, color: Color): NodeRef {
	if (!(w >= 0.0) || !(h >= 0.0)) { stopOnBadIconSize(w, h); }
	const i: int32 = s.sized(DrawKind.Icon, allocateIconPlacement(id), w, h);
	s.paints[i] = { ...s.paints[i], color: color };
	return s.refOf(i);
}

export function setIcon(this n: NodeRef, id: IconId): NodeRef {
	const i: int32 = n.liveRow("setIcon");
	requireKind(n, i, DrawKind.Icon, "setIcon", "an icon");
	if (retargetIconPlacement(n.scene.payloads[i], id)) { n.scene.markChanged(i, Changed.Content); }
	return n;
}

export const GRID_REPEATS_BORDERS: int32 = 1;
export const GRID_REPEATS_CENTER: int32 = 2;

export function scaleGrid(
	this s: Scene2D,
	t: Tile,
	borderL: float32,
	borderT: float32,
	borderR: float32,
	borderB: float32,
): NodeRef {
	const i: int32 = s.newRow(DrawKind.ScaleGrid, 0);
	s.contents[i] = {
		w: t.w, h: t.h, tile: t, borderL: borderL, borderT: borderT, borderR: borderR,
		borderB: borderB,
	};
	return s.refOf(i);
}

// h2d.ScaleGrid.tileBorders and tileCenter: the edges, and the middle, repeat at the picture's own
// size and are cut at the end, instead of stretching.
export function setGridRepeat(this n: NodeRef, borders: boolean, center: boolean): NodeRef {
	const i: int32 = n.liveRow("setGridRepeat");
	requireKind(n, i, DrawKind.ScaleGrid, "setGridRepeat", "a border that repeats");
	const repeats: int32 = (borders ? GRID_REPEATS_BORDERS : 0) |
		(center ? GRID_REPEATS_CENTER : 0);
	if (n.scene.payloads[i] == repeats) { return n; }
	n.scene.payloads[i] = repeats;
	n.scene.markChanged(i, Changed.Content);
	return n;
}

export function underline(
	this s: Scene2D,
	w: float32,
	thickness: float32,
	color: Color,
	wavy: boolean,
): NodeRef {
	const i: int32 = s.newRow(DrawKind.Underline, NO_PAYLOAD);
	const h: float32 = wavy ? thickness * 3.0 : thickness;
	s.contents[i] = {
		...s.contents[i],
		w: w,
		h: h,
		borderL: thickness,
		borderT: wavy ? 1.0 : 0.0,
	};
	s.paints[i] = { ...s.paints[i], color: color };
	return s.refOf(i);
}

export function selection(
	this s: Scene2D,
	w: float32,
	h: float32,
	color: Color,
	prevOffsetX: float32,
	prevWidth: float32,
	nextOffsetX: float32,
	nextWidth: float32,
): NodeRef {
	const i: int32 = s.newRow(DrawKind.Selection, NO_PAYLOAD);
	s.contents[i] = {
		...s.contents[i],
		w: w,
		h: h,
		borderL: prevOffsetX,
		borderT: prevWidth,
		borderR: nextOffsetX,
		borderB: nextWidth,
	};
	s.paints[i] = { ...s.paints[i], color: color };
	return s.refOf(i);
}
