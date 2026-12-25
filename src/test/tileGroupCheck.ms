import { DrawKind, Changed, NodeRef, Scene2D, TileCell, ALL_TILES } from "../void2d/node";
import "../void2d/scene";
import { sync, getBounds, cellMatrix, cellBounds } from "../void2d/render";
import { sinf, cosf } from "../math/mat4";
import { Bounds2D, Color, Tile, Transform2D, rgba, tile, identity2d, emptyBounds, trs2d, vec2 } from "../void2d/types";
import { approx, fakeTexture } from "./helpers";

const HALF_PI: float32 = 1.5707963;
const white: Color = rgba(1.0, 1.0, 1.0, 1.0);

function fresh(): Scene2D { return Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0)); }

function cell(x: float32, y: float32, t: Tile): TileCell {
	return { x: x, y: y, tile: t, color: white, scaleX: 1.0, scaleY: 1.0, rotation: 0.0, skew: 0.0 };
}

function marked(n: NodeRef, what: Changed): boolean {
	return n.scene.changed[n.id.index].has(what);
}

function settled(n: NodeRef): void {
	n.scene.refOf(n.scene.root).sync(identity2d(), true);
	n.scene.clearChanges();
}

function cellAt(n: NodeRef, k: int32): TileCell {
	return n.scene.tileCells[n.scene.payloads[n.id.index]][k];
}

function three(): TileCell[] {
	return [cell(0.0, 0.0, tile(fakeTexture(11), 8.0, 8.0)),
		cell(8.0, 0.0, tile(fakeTexture(11), 8.0, 8.0)),
		cell(16.0, 0.0, tile(fakeTexture(12), 8.0, 8.0))];
}

test "a tile group starts empty, with every tile in its range" {
	const s = fresh();
	const g = s.tileGroup();
	assert g.kind() === DrawKind.TileGroup;
	assert g.count() == 0;
	const row = s.tileGroups[s.payloads[g.id.index]];
	assert row.first == 0 && row.count == ALL_TILES;
}

test "setTiles replaces the tiles and marks the group; the same tiles again mark nothing" {
	const s = fresh();
	const g = s.add(s.tileGroup());
	settled(g);
	g.setTiles(three());
	assert g.count() == 3;
	assert cellAt(g, 2).tile.source.view() == (12 as uint32);
	assert marked(g, Changed.Content);
	settled(g);
	g.setTiles(three());
	assert !marked(g, Changed.Content);
	const two: TileCell[] =
		[cell(1.0, 2.0, tile(fakeTexture(13), 4.0, 4.0)),
			cell(3.0, 4.0, tile(fakeTexture(13), 4.0, 4.0))];
	g.setTiles(two);
	assert g.count() == 2;
	assert cellAt(g, 0).tile.source.view() == (13 as uint32) && approx(cellAt(g, 1).y, 4.0);
	assert marked(g, Changed.Content);
}

test "appendTiles grows the group and leaves the tiles already there as they were" {
	const s = fresh();
	const g = s.add(s.tileGroup());
	g.setTiles(three());
	settled(g);
	const more: TileCell[] = [cell(24.0, 0.0, tile(fakeTexture(12), 8.0, 8.0))];
	g.appendTiles(more);
	assert g.count() == 4;
	assert approx(cellAt(g, 0).x, 0.0) && approx(cellAt(g, 3).x, 24.0);
	assert marked(g, Changed.Content);
	settled(g);
	const none: TileCell[] = [];
	g.appendTiles(none);
	assert !marked(g, Changed.Content);
}

test "setTile rewrites one tile; the same tile again marks nothing" {
	const s = fresh();
	const g = s.add(s.tileGroup());
	g.setTiles(three());
	settled(g);
	const red: TileCell =
		{ ...cell(8.0, 0.0, tile(fakeTexture(11), 8.0, 8.0)), color: rgba(1.0, 0.0, 0.0, 1.0) };
	g.setTile(1, red);
	assert approx(cellAt(g, 1).color.g, 0.0);
	assert approx(cellAt(g, 0).color.g, 1.0) && approx(cellAt(g, 2).color.g, 1.0);
	assert marked(g, Changed.Content);
	settled(g);
	g.setTile(1, red);
	assert !marked(g, Changed.Content);
}

test "setRange marks the group; the same range again marks nothing" {
	const s = fresh();
	const g = s.add(s.tileGroup());
	g.setTiles(three());
	settled(g);
	g.setRange(1, 1);
	const row = s.tileGroups[s.payloads[g.id.index]];
	assert row.first == 1 && row.count == 1;
	assert marked(g, Changed.Content);
	settled(g);
	g.setRange(1, 1);
	assert !marked(g, Changed.Content);
}

test "clear empties a group and marks it; clearing an empty group marks nothing" {
	const s = fresh();
	const g = s.add(s.tileGroup());
	g.setTiles(three());
	settled(g);
	g.clear();
	assert g.count() == 0;
	assert marked(g, Changed.Content);
	settled(g);
	g.clear();
	assert !marked(g, Changed.Content);
}

test "a group's bounds hold every tile's corners, turned and scaled, whatever its range" {
	const s = fresh();
	const g = s.add(s.tileGroup()).at(100.0, 50.0);
	const centred: Tile = { ...tile(fakeTexture(11), 8.0, 4.0), dx: -4.0, dy: -2.0 };
	const cells: TileCell[] = [
		cell(0.0, 0.0, tile(fakeTexture(11), 10.0, 10.0)),
		{ ...cell(10.0, 20.0, centred), scaleX: 2.0, scaleY: 2.0, rotation: HALF_PI },
	];
	g.setTiles(cells);
	g.setRange(0, 1);
	settled(g);
	let b: Bounds2D = emptyBounds();
	g.getBounds(b);
	assert approx(b.xMin, 100.0) && approx(b.yMin, 50.0);
	assert approx(b.xMax, 114.0) && approx(b.yMax, 78.0);
}

test "a skewed cell's corners and bounds are the translated, rotated, sheared, scaled tile" {
	const t: Tile = { ...tile(fakeTexture(11), 8.0, 4.0), dx: -4.0, dy: -2.0 };
	const c: TileCell = { ...cell(10.0, 20.0, t), scaleX: 2.0, scaleY: 3.0, rotation: 0.5, skew: 0.25 };
	const m: Transform2D = cellMatrix(c);
	const co: float32 = cosf(0.5);
	const si: float32 = sinf(0.5);
	const us: float32[] = [-4.0, 4.0, 4.0, -4.0];
	const vs: float32[] = [-2.0, -2.0, 2.0, 2.0];
	let xMin: float32 = 1e30;
	let yMin: float32 = 1e30;
	let xMax: float32 = -1e30;
	let yMax: float32 = -1e30;
	for (let k = 0; k < 4; k++) {
		const sx: float32 = us[k] * 2.0;
		const sy: float32 = vs[k] * 3.0;
		const hx: float32 = sx + 0.25 * sy;
		const x: float32 = co * hx - si * sy + 10.0;
		const y: float32 = si * hx + co * sy + 20.0;
		const p = vec2(us[k], vs[k]) * m;
		assert approx(p.x, x) && approx(p.y, y);
		if (x < xMin) { xMin = x; }
		if (x > xMax) { xMax = x; }
		if (y < yMin) { yMin = y; }
		if (y > yMax) { yMax = y; }
	}
	const b: Bounds2D = cellBounds(t, m);
	assert approx(b.xMin, xMin) && approx(b.xMax, xMax) && approx(b.yMin, yMin) && approx(b.yMax, yMax);
}

test "a cell with no skew has the matrix it had before skew existed" {
	const t: Tile = tile(fakeTexture(11), 8.0, 4.0);
	const turned: Transform2D = cellMatrix({ ...cell(3.0, 5.0, t), scaleX: 2.0, scaleY: 0.5, rotation: 0.7 });
	const old: Transform2D = trs2d(3.0, 5.0, 0.7, 2.0, 0.5);
	assert turned.a == old.a && turned.b == old.b && turned.c == old.c && turned.d == old.d;
	assert turned.tx == old.tx && turned.ty == old.ty;
	const flat: Transform2D = cellMatrix({ ...cell(3.0, 5.0, t), scaleX: 2.0, scaleY: 0.5 });
	assert flat.a == 2.0 && flat.b == 0.0 && flat.c == 0.0 && flat.d == 0.5 && flat.tx == 3.0 && flat.ty == 5.0;
}

test "an empty group bounds as a point at its origin" {
	const s = fresh();
	const g = s.add(s.tileGroup()).at(7.0, 9.0);
	settled(g);
	let b: Bounds2D = emptyBounds();
	g.getBounds(b);
	assert approx(b.xMin, 7.0) && approx(b.xMax, 7.0) && approx(b.yMin, 9.0) && approx(b.yMax, 9.0);
}

test "a disposed group's row is taken again, empty" {
	const s = fresh();
	const g = s.add(s.tileGroup());
	g.setTiles(three());
	const payload: int32 = s.payloads[g.id.index];
	g.dispose();
	const again = s.add(s.tileGroup());
	assert s.payloads[again.id.index] == payload;
	assert again.count() == 0;
	const row = s.tileGroups[payload];
	assert row.first == 0 && row.count == ALL_TILES;
}
