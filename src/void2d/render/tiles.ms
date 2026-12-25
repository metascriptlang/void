import { Scene2D, TileCell } from "../node";
import { sinf, cosf } from "../../math/mat4";
import { PaintIndex, paintStartOf, saveRange, noteRange } from "../displayList";
import { beginSprites, appendSprite, rewriteSprite, imageQuad } from "../draw";
import { Color, Tile, Transform2D, Bounds2D, vec2, rgba, trs2d } from "../types";
import { BlendMode } from "../../gpu/state";
import { fmin4, fmax4 } from "./corners";
import { ImageViewId, NO_VIEW } from "../../gpu/handles";

export function cellMatrix(c: TileCell): Transform2D {
	if (c.skew != 0.0) {
		const co: float32 = cosf(c.rotation);
		const si: float32 = sinf(c.rotation);
		return {
			a: co * c.scaleX, b: si * c.scaleX,
			c: c.scaleY * (c.skew * co - si), d: c.scaleY * (c.skew * si + co),
			tx: c.x, ty: c.y,
		};
	}
	if (c.rotation == 0.0) {
		return { a: c.scaleX, b: 0.0, c: 0.0, d: c.scaleY, tx: c.x, ty: c.y };
	}
	return trs2d(c.x, c.y, c.rotation, c.scaleX, c.scaleY);
}

export function cellBounds(t: Tile, m: Transform2D): Bounds2D {
	const a = vec2(t.dx, t.dy) * m;
	const b = vec2(t.dx + t.w, t.dy) * m;
	const c = vec2(t.dx + t.w, t.dy + t.h) * m;
	const d = vec2(t.dx, t.dy + t.h) * m;
	return {
		xMin: fmin4(a.x, b.x, c.x, d.x), yMin: fmin4(a.y, b.y, c.y, d.y),
		xMax: fmax4(a.x, b.x, c.x, d.x), yMax: fmax4(a.y, b.y, c.y, d.y),
	};
}

export function tileBounds(s: Scene2D, i: int32): void {
	const p: int32 = s.payloads[i];
	if (!s.tileGroups[p].boundsStale) { return; }
	let xMin: float32 = 1e30;
	let yMin: float32 = 1e30;
	let xMax: float32 = -1e30;
	let yMax: float32 = -1e30;
	for (let k: int32 = 0; k < (s.tileCells[p].length as int32); k++) {
		const cell: Bounds2D = cellBounds(s.tileCells[p][k].tile, cellMatrix(s.tileCells[p][k]));
		if (cell.xMin < xMin) { xMin = cell.xMin; }
		if (cell.yMin < yMin) { yMin = cell.yMin; }
		if (cell.xMax > xMax) { xMax = cell.xMax; }
		if (cell.yMax > yMax) { yMax = cell.yMax; }
	}
	if (xMin > xMax) { xMin = 0.0; xMax = 0.0; yMin = 0.0; yMax = 0.0; }
	s.bounds[i] = { xMin: xMin, yMin: yMin, xMax: xMax, yMax: yMax };
	s.tileGroups[p].boundsStale = false;
}

export function drawnEnd(s: Scene2D, p: int32): int32 {
	const total: int32 = s.tileCells[p].length as int32;
	const first: int32 = s.tileGroups[p].first;
	const window: int32 = s.tileGroups[p].count;
	return window >= total - first ? total : first + window;
}

function tileTint(c: Color, col: Color): Color {
	return rgba(c.r * col.r, c.g * col.g, c.b * col.b, c.a * col.a);
}

export function emitTiles(
	s: Scene2D, i: int32, world: Transform2D, col: Color, blend: BlendMode, instanced: boolean,
): void {
	const p: int32 = s.payloads[i];
	const end: int32 = drawnEnd(s, p);
	let open: boolean = false;
	let view: ImageViewId = NO_VIEW;
	let premultiplied: boolean = false;
	for (let k: int32 = s.tileGroups[p].first; k < end; k++) {
		const m: Transform2D = world * cellMatrix(s.tileCells[p][k]);
		const tint: Color = tileTint(s.tileCells[p][k].color, col);
		if (instanced) {
			const tileView: ImageViewId = s.tileCells[p][k].tile.source.view();
			const cellPremultiplied: boolean = s.tileCells[p][k].tile.alphaPremultiplied;
			if (!open || tileView != view || cellPremultiplied != premultiplied) {
				beginSprites(tileView, cellPremultiplied, blend);
				open = true;
				view = tileView;
				premultiplied = cellPremultiplied;
			}
			appendTile(s.tileCells[p][k].tile, m, tint);
		} else {
			quadTile(s.tileCells[p][k].tile, m, tint, blend);
		}
	}
}

function appendTile(t: Tile, m: Transform2D, tint: Color): void {
	const origin = vec2(t.dx, t.dy) * m;
	appendSprite(m, origin.x, origin.y, t.w, t.h, t.u0, t.v0, t.u1, t.v1, tint);
}

function quadTile(t: Tile, m: Transform2D, tint: Color, blend: BlendMode): void {
	imageQuad(
		t, vec2(t.dx, t.dy) * m, vec2(t.dx + t.w, t.dy) * m, vec2(t.dx + t.w, t.dy + t.h) * m,
		vec2(t.dx, t.dy + t.h) * m, tint, blend,
	);
}

function rewriteTile(instance: int32, t: Tile, m: Transform2D, tint: Color): void {
	const origin = vec2(t.dx, t.dy) * m;
	rewriteSprite(instance, m, origin.x, origin.y, t.w, t.h, t.u0, t.v0, t.u1, t.v1, tint);
}

export function retileRow(s: Scene2D, i: int32): void {
	const p: int32 = s.payloads[i];
	const start: PaintIndex = paintStartOf(i);
	const world: Transform2D = s.worlds[i];
	const color: Color = s.paints[i].color;
	const col: Color = rgba(color.r, color.g, color.b, color.a * s.alphas[i]);
	const first: int32 = s.tileGroups[p].first;
	const end: int32 = drawnEnd(s, p);
	for (let e: int32 = 0; e < (s.tileEdits[p].length as int32); e++) {
		const k: int32 = s.tileEdits[p][e];
		if (k < first || k >= end) { continue; }
		const at: PaintIndex = { ...start, spriteInstances: start.spriteInstances + (k - first) };
		const past: PaintIndex = { ...at, spriteInstances: at.spriteInstances + 1 };
		const m: Transform2D = world * cellMatrix(s.tileCells[p][k]);
		saveRange(at, past);
		const tint: Color = tileTint(s.tileCells[p][k].color, col);
		rewriteTile(at.spriteInstances, s.tileCells[p][k].tile, m, tint);
		noteRange(at, past);
	}
}
