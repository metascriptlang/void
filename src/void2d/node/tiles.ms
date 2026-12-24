import { Tile } from "../types";
import { DrawKind, Changed, ALL_TILES, TileCell, TileGroupRow } from "./records";
import { Scene2D } from "./store";
import { NodeRef, refOf, liveRow, markChanged, requireKind } from "./nodeRef";
import { newRow } from "./rows";
import { putContent } from "./content";

export function tileGroup(this s: Scene2D): NodeRef {
	const row: TileGroupRow = {
		first: 0, count: ALL_TILES, boundsStale: false, reshaped: true, retileSerial: -1,
	};
	let payload: int32 = s.tileGroups.length as int32;
	if ((s.freeTileGroups.length as int32) > 0) {
		payload = s.freeTileGroups.pop();
		s.tileGroups[payload] = row;
	} else {
		s.tileGroups.push(row);
		s.tileCells.push(new Array(0));
		s.tileEdits.push(new Array(0));
	}
	return s.refOf(s.newRow(DrawKind.TileGroup, payload));
}

function tileGroupRow(this n: NodeRef, call: string): int32 {
	const i: int32 = n.liveRow(call);
	requireKind(n, i, DrawKind.TileGroup, call, "tiles");
	return i;
}

export function reshape(this s: Scene2D, i: int32): void {
	const p: int32 = s.payloads[i];
	s.tileGroups[p].boundsStale = true;
	s.tileGroups[p].reshaped = true;
	s.markChanged(i, Changed.Content);
}

function putTiles(this s: Scene2D, i: int32, cells: TileCell[]): void {
	const p: int32 = s.payloads[i];
	const have: int32 = s.tileCells[p].length as int32;
	const want: int32 = cells.length as int32;
	let same: boolean = have == want;
	for (let k: int32 = 0; k < want && same; k++) { same = s.tileCells[p][k] == cells[k]; }
	if (same) { return; }
	for (let k: int32 = 0; k < want; k++) {
		if (k < have) {
			s.tileCells[p][k] = cells[k];
		} else {
			s.tileCells[p].push(cells[k]);
		}
	}
	while ((s.tileCells[p].length as int32) > want) { s.tileCells[p].pop(); }
	s.reshape(i);
}

export function setTiles(this n: NodeRef, cells: TileCell[]): NodeRef {
	n.scene.putTiles(n.tileGroupRow("setTiles"), cells);
	return n;
}

function pushTiles(this s: Scene2D, i: int32, cells: TileCell[]): void {
	if ((cells.length as int32) == 0) { return; }
	const p: int32 = s.payloads[i];
	for (let k: int32 = 0; k < (cells.length as int32); k++) { s.tileCells[p].push(cells[k]); }
	s.reshape(i);
}

export function appendTiles(this n: NodeRef, cells: TileCell[]): NodeRef {
	n.scene.pushTiles(n.tileGroupRow("appendTiles"), cells);
	return n;
}

function sameShape(a: TileCell, b: TileCell): boolean {
	return a.x == b.x && a.y == b.y && a.scaleX == b.scaleX && a.scaleY == b.scaleY &&
		a.rotation == b.rotation && a.skew == b.skew && a.tile.source.sameAs(b.tile.source) &&
		a.tile.w == b.tile.w && a.tile.h == b.tile.h && a.tile.dx == b.tile.dx &&
		a.tile.dy == b.tile.dy;
}

function putTile(this s: Scene2D, i: int32, index: int32, cell: TileCell): void {
	const p: int32 = s.payloads[i];
	const count: int32 = s.tileCells[p].length as int32;
	if (index < 0 || index >= count) {
		console.log(`void2d: setTile(${index}) on tile group ${i}, which holds ${count} tiles`);
		unreachable;
	}
	if (s.tileCells[p][index] == cell) { return; }
	const kept: boolean = sameShape(s.tileCells[p][index], cell);
	s.tileCells[p][index] = cell;
	const edits: int32 = s.tileEdits[p].length as int32;
	if (!kept || s.tileGroups[p].reshaped || edits >= Math.max(16, count / 8)) {
		s.reshape(i);
		return;
	}
	s.tileEdits[p].push(index);
	s.markChanged(i, Changed.Content);
}

export function setTile(this n: NodeRef, t: Tile): NodeRef {
	const i: int32 = n.liveRow("setTile");
	n.scene.putContent(i, { ...n.scene.contents[i], tile: t });
	return n;
}

export function setTile(this n: NodeRef, index: int32, cell: TileCell): NodeRef {
	n.scene.putTile(n.tileGroupRow("setTile"), index, cell);
	return n;
}

export function setRange(this n: NodeRef, first: int32, count: int32): NodeRef {
	const i: int32 = n.tileGroupRow("setRange");
	if (first < 0 || count < 0) {
		console.log(
			`void2d: setRange(${first}, ${count}) on tile group ${i}: a range starts at tile 0 ` +
			"or later and holds 0 tiles or more",
		);
		unreachable;
	}
	const s: Scene2D = n.scene;
	const p: int32 = s.payloads[i];
	const row: TileGroupRow = s.tileGroups[p];
	if (row.first == first && row.count == count) { return n; }
	s.tileGroups[p] = { ...row, first: first, count: count, reshaped: true };
	s.markChanged(i, Changed.Content);
	return n;
}

export function count(this n: NodeRef): int32 {
	const i: int32 = n.tileGroupRow("count");
	return n.scene.tileCells[n.scene.payloads[i]].length as int32;
}
