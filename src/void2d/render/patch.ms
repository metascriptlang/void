import { refinePicture } from "../picture";
import { Scene2D, DrawKind, Changed, NO_SLOT } from "../node";
import {
	PaintIndex, PaintState, paintStateOf, paintStartOf, paintEndOf, saveRange, noteRange,
	limitWrites, unlimitWrites, NO_EFFECT, NO_SHADER, NO_MASK, NO_SCOPE, writesRefused,
	beginSegments, endSegments,
} from "../displayList";
import { rewriteSprite, paintIndex, resumePaint } from "../draw";
import { NO_LABEL_TEXT, labelTexts } from "../labelText";
import { Vec2, Color, Tile, Transform2D, Bounds2D, vec2, rgba, STALE_VIEW } from "../types";
import { NO_IMAGE_STYLE } from "../imageStyle";
import { fmin4, fmax4 } from "./corners";
import { drawnEnd, retileRow } from "./tiles";
import { localBounds } from "./extents";
import { rowUnseen } from "./unseen";
import { drawOwn, seenInPass, panOrder } from "./row";
import { shapeIfChanged, meshBounds } from "./sync";

function retilable(s: Scene2D, i: int32, redrawn: boolean): boolean {
	if (s.kinds[i] !== DrawKind.TileGroup || redrawn) { return false; }
	if (s.changed[i] != (0 as BitSet<Changed>).incl(Changed.Content)) { return false; }
	const p: int32 = s.payloads[i];
	if (s.tileGroups[p].reshaped) { return false; }
	const start: PaintIndex = paintStartOf(i);
	const end: PaintIndex = paintEndOf(i);
	if (end.vertices != start.vertices || end.uiInstances != start.uiInstances) { return false; }
	const drawn: int32 = Math.max(0, drawnEnd(s, p) - s.tileGroups[p].first);
	return end.spriteInstances - start.spriteInstances == drawn;
}

function queueRetile(s: Scene2D, i: int32): void {
	const p: int32 = s.payloads[i];
	if (s.tileGroups[p].retileSerial == s.patchSerial) { return; }
	s.tileGroups[p].retileSerial = s.patchSerial;
	s.retile.push(i);
}

// A plain sprite whose only change is where it sits: its record is one sprite instance and
// nothing else, outside every clip and scope, and it stays on screen. Anything else goes through
// drawOwn, which also decides what a sprite that leaves or enters the cull rect records.
function restampable(s: Scene2D, i: int32, vw: float32, vh: float32): boolean {
	if (s.kinds[i] !== DrawKind.Sprite || rowUnseen(s, i, s.alphas[i])) { return false; }
	const bits: BitSet<Changed> = s.changed[i];
	if (!bits.isEmpty() && bits != (0 as BitSet<Changed>).incl(Changed.Local)) { return false; }
	if (s.imageStyleOf(i) != NO_IMAGE_STYLE ||
		s.contents[i].tile.source.currentView() == STALE_VIEW) {
		return false;
	}
	const start: PaintIndex = paintStartOf(i);
	const end: PaintIndex = paintEndOf(i);
	if (end.spriteInstances - start.spriteInstances != 1 || end.vertices != start.vertices ||
		end.uiInstances != start.uiInstances || end.effects != start.effects ||
		start.effect != NO_EFFECT || end.effect != NO_EFFECT || start.mask != NO_MASK ||
		end.blocks != start.blocks || start.shader != NO_SHADER || end.shader != NO_SHADER ||
		(start.scope != NO_SCOPE && start.scope != s.view.context.cameraScope)) { return false; }
	const world: Transform2D = s.worlds[i];
	const lb: Bounds2D = localBounds(s, i, false);
	const tl: Vec2 = vec2(lb.xMin, lb.yMin) * world;
	const tr: Vec2 = vec2(lb.xMax, lb.yMin) * world;
	const br: Vec2 = vec2(lb.xMax, lb.yMax) * world;
	const bl: Vec2 = vec2(lb.xMin, lb.yMax) * world;
	const reach: Bounds2D = {
		xMin: fmin4(tl.x, tr.x, br.x, bl.x), yMin: fmin4(tl.y, tr.y, br.y, bl.y),
		xMax: fmax4(tl.x, tr.x, br.x, bl.x), yMax: fmax4(tl.y, tr.y, br.y, bl.y),
	};
	if (!seenInPass(s, reach, vw, vh)) { return false; }
	s.culls[i] = reach;
	return true;
}

// The record is rewritten without the saveRange/noteRange byte comparison retileRow does: a row
// reaches here because its world moved, so its bytes differ, and the sprite buffer goes up whole
// either way (dirtySprites is one flag). A moved-and-moved-back row uploads the buffer for nothing.
function restampRow(s: Scene2D, i: int32): void {
	const at: int32 = paintStartOf(i).spriteInstances;
	const world: Transform2D = s.worlds[i];
	const color: Color = s.paints[i].color;
	const lb: Bounds2D = localBounds(s, i, false);
	const t: Tile = s.contents[i].tile;
	const origin: Vec2 = vec2(lb.xMin, lb.yMin) * world;
	rewriteSprite(
		at, world, origin.x, origin.y, lb.xMax - lb.xMin, lb.yMax - lb.yMin,
		t.u0, t.v0, t.u1, t.v1, rgba(color.r, color.g, color.b, color.a * s.alphas[i]));
	s.view.context.dirtySprites = true;
}

function descend(s: Scene2D, d: int32, overlapping: boolean, vw: float32, vh: float32): void {
	const top: int32 = s.slots[d];
	if (top == NO_SLOT) { return; }
	const bits: BitSet<Changed> = s.changed[d];
	if (bits == (0 as BitSet<Changed>).incl(Changed.Depth)) { return; }
	if (bits == (0 as BitSet<Changed>).incl(Changed.Scroll) && s.scrollScope(d)) { return; }
	if (bits.has(Changed.Tree) || bits.has(Changed.Order) || bits.has(Changed.Filter)) {
		s.scanNeeded = true;
	}
	if (s.kinds[d] === DrawKind.Mask) { s.scanNeeded = true; }
	if (overlapping && s.propagated[d] == s.patchSerial) { return; }
	const end: int32 = s.orderEnd[top];
	let p: int32 = top;
	while (p < end) {
		s.propagationVisits = s.propagationVisits + 1;
		const i: int32 = s.order[p];
		const up: int32 = s.parents[i];
		const world: Transform2D =
			(p == 0 ? s.view.viewMat : s.childWorld(up)) * s.localMatrices[i];
		const alpha: float32 = ((p == 0 ? 1.0 : s.alphas[up]) * s.paints[i].alpha) as float32;
		const moved: boolean = world != s.worlds[i];
		if (p > top && !moved && alpha == s.alphas[i] && s.changed[i].isEmpty()) {
			p = s.orderEnd[p];
		} else {
			if (overlapping) { s.propagated[i] = s.patchSerial; }
			const state: PaintState = paintStateOf(i);
			if (state == PaintState.InTarget || state == PaintState.InLanes) {
				s.scanNeeded = true;
			}
			if (state == PaintState.InTarget) { s.queued[i] = s.patchSerial; }
			if (moved && s.kinds[i] === DrawKind.Mask) { s.scanNeeded = true; }
			const faded: boolean = alpha != s.alphas[i];
			s.worlds[i] = world;
			s.alphas[i] = alpha;
			if (s.kinds[i] === DrawKind.Label) { shapeIfChanged(s, i); }
			if (s.kinds[i] === DrawKind.Graphics) { refinePicture(s, i); meshBounds(s, i); }
			if (state == PaintState.Painted && s.queued[i] != s.patchSerial) {
				if (retilable(s, i, moved || faded)) {
					queueRetile(s, i);
				} else if (restampable(s, i, vw, vh)) {
					s.retile.push(i);
				} else {
					s.queued[i] = s.patchSerial;
					s.repaint.push(i);
				}
			}
			p = p + 1;
		}
	}
}

function emitsLines(s: Scene2D, i: int32): boolean {
	if (s.kinds[i] !== DrawKind.Label) { return false; }
	const payload: int32 = s.payloads[i];
	return payload != NO_LABEL_TEXT && labelTexts[payload].linesEmitted;
}

// The splice after a refused patch copies every row not queued, so the rows this one meant to
// rewrite in place join the queue.
function leaveToSplice(s: Scene2D): boolean {
	for (const i of s.retile) { s.queued[i] = s.patchSerial; }
	return false;
}

export function patchOrder(this s: Scene2D, vw: float32, vh: float32): boolean {
	s.patchSerial = s.patchSerial + 1;
	while ((s.repaint.length as int32) > 0) { s.repaint.pop(); }
	while ((s.retile.length as int32) > 0) { s.retile.pop(); }
	s.scanNeeded = s.structureChanged;
	let sorted: boolean = true;
	let branch: boolean = false;
	let previous: int32 = NO_SLOT;
	for (let k: int32 = 0; k < (s.dirty.length as int32); k++) {
		const slot: int32 = s.slots[s.dirty[k]];
		if (slot == NO_SLOT) { continue; }
		if (slot < previous) { sorted = false; }
		if (s.orderEnd[slot] > slot + 1) { branch = true; }
		previous = slot;
	}
	if (branch) {
		for (let k: int32 = 0; k < (s.dirty.length as int32); k++) {
			s.propagated[s.dirty[k]] = s.patchSerial ^ 1;
		}
	}
	if (sorted || !branch) {
		for (let k: int32 = 0; k < (s.dirty.length as int32); k++) {
			descend(s, s.dirty[k], branch, vw, vh);
		}
	} else {
		for (let k: int32 = 0; k < (s.dirty.length as int32); k++) {
			const slot: int32 = s.slots[s.dirty[k]];
			if (slot != NO_SLOT) { s.dirtySlots.push(slot as float64); }
		}
		s.dirtySlots.sort();
		for (let k: int32 = 0; k < (s.dirtySlots.length as int32); k++) {
			descend(s, s.order[s.dirtySlots[k] as int32], true, vw, vh);
		}
		while ((s.dirtySlots.length as int32) > 0) { s.dirtySlots.pop(); }
	}
	if (s.view.viewShift != s.view.culledShift) { panOrder(s, vw, vh); }
	if (s.scanNeeded) { return leaveToSplice(s); }
	for (let k: int32 = 0; k < (s.repaint.length as int32); k++) {
		const i: int32 = s.repaint[k];
		const start: PaintIndex = paintStartOf(i);
		const end: PaintIndex = paintEndOf(i);
		const segmented: boolean = emitsLines(s, i);
		if (segmented) { beginSegments(start); } else { saveRange(start, end); }
		limitWrites(end);
		resumePaint(start);
		drawOwn(s, i, s.alphas[i], vw, vh);
		const kept: boolean = paintIndex() == end && !writesRefused();
		unlimitWrites();
		if (segmented) { endSegments(start, end); }
		if (!kept) { return leaveToSplice(s); }
		if (!segmented) { noteRange(start, end); }
	}
	for (let k: int32 = 0; k < (s.retile.length as int32); k++) {
		const i: int32 = s.retile[k];
		if (s.queued[i] != s.patchSerial) {
			if (s.kinds[i] === DrawKind.Sprite) { restampRow(s, i); } else { retileRow(s, i); }
			s.retiled = s.retiled + 1;
		}
	}
	return true;
}
