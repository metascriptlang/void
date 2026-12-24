import { Scene2D, View2D, DrawKind, NO_SLOT, NO_NODE_2D, Enclosure } from "../node";
import {
	DrawContext2D, currentContext, paintStateIn, PaintIndex, PaintState, recordPaint, copyPainted,
	setSpliceSource, commandCount, NO_DEPTH, NO_EFFECT, NO_SHADER,
} from "../displayList";
import {
	popClip, paintIndex, continuesLike, continueAfter, carried, leaveScope, inScope, splitRun,
	enterDepth, leaveDepth,
} from "../draw";
import { Filter, FilterKind } from "../types";
import { drawOwn } from "./row";
import { pushMask, enterScopeOf } from "./scopes";
import { holdTargets, releaseHold } from "./targetPool";
import { throughTarget, markRows, drawFiltered } from "./walk";
import { openLanes, closeLanes } from "./lanes";

let freshFilters: int32 = 0;

export function drawOrder(this s: Scene2D, vw: float32, vh: float32): void {
	scanOrder(s, vw, vh, null);
}

export function spliceOrder(this s: Scene2D, old: DrawContext2D, vw: float32, vh: float32): void {
	scanOrder(s, vw, vh, old);
}

// A row the recording view draws: every row but a child of the root its layers leave out.
export function layerShown(s: Scene2D, i: int32): boolean {
	const v: View2D = s.view;
	if ((v.layers.length as int32) == 0 || s.parents[i] != s.root) { return true; }
	for (let k: int32 = 0; k < (v.layers.length as int32); k++) {
		if (v.layers[k].index == i && v.layers[k].generation == s.generations[i]) { return true; }
	}
	return false;
}

function reusable(s: Scene2D, i: int32, old: DrawContext2D): boolean {
	if (paintStateIn(old, i) != PaintState.Painted) { return false; }
	if (s.queued[i] == s.patchSerial || !s.changed[i].isEmpty()) { return false; }
	return continuesLike(old, old.paintStarts[i], old.paintEnds[i]);
}

function lanesFor(s: Scene2D, i: int32): boolean {
	return s.orders[i].noOverlap && (s.children[i].length as int32) >= 2;
}

function laneParent(s: Scene2D): int32 {
	const frames: int32 = s.lanes.length as int32;
	return frames > 0 ? s.lanes[frames - 1].row : NO_NODE_2D;
}

function closeEnclosure(s: Scene2D): void {
	s.maskEnds.pop();
	match (s.maskKinds.pop()) {
		Enclosure.Clip => { popClip(); },
		Enclosure.Scope => { leaveScope(); },
		Enclosure.Depth => { leaveDepth(); },
		Enclosure.Lanes => { closeLanes(s); },
	}
}

function rowsTouched(s: Scene2D, slot: int32): boolean {
	for (let p: int32 = slot; p < s.orderEnd[slot]; p++) {
		const r: int32 = s.order[p];
		if (s.queued[r] == s.patchSerial || !s.changed[r].isEmpty()) { return true; }
	}
	return false;
}

function filterClean(s: Scene2D, i: int32, old: DrawContext2D): boolean {
	if (old.targetsPending || !old.frameLive || paintStateIn(old, i) != PaintState.InTarget) {
		return false;
	}
	if (inScope() || s.view.viewShift != s.view.culledShift || rowsTouched(s, s.slots[i])) {
		return false;
	}
	for (let k: int32 = 0; k < (s.filters[i].steps.length as int32); k++) {
		const step: Filter = s.filters[i].steps[k];
		if (step.kind !== FilterKind.Mask) { continue; }
		const m: int32 = step.mask;
		if (m < 0 || m >= (s.generations.length as int32) || s.generations[m] != step.maskGeneration
			|| s.slots[m] == NO_SLOT || rowsTouched(s, s.slots[m])) { return false; }
	}
	return true;
}

function scanOrder(s: Scene2D, vw: float32, vh: float32, old: DrawContext2D | null): void {
	setSpliceSource(old);
	s.reused = 0;
	freshFilters = 0;
	const n: int32 = s.order.length as int32;
	let p: int32 = 0;
	while (p < n) {
		while ((s.maskEnds.length as int32) > 0 &&
			s.maskEnds[(s.maskEnds.length as int32) - 1] <= p) {
			closeEnclosure(s);
		}
		const i: int32 = s.order[p];
		const end: int32 = s.orderEnd[p];
		if (s.parents[i] != NO_NODE_2D && s.parents[i] == laneParent(s)) {
			splitRun();
			s.laneMarks.push(commandCount());
		}
		const a: float32 = p == 0 ? 1.0 : s.alphas[s.parents[i]];
		if (!s.orders[i].visible || !layerShown(s, i)) {
			markRows(s, p, end, PaintState.Unpainted);
			p = end;
		} else if (throughTarget(s, i)) {
			markRows(s, p, end, PaintState.InTarget);
			const keep: boolean = old !== null && filterClean(s, i, old as DrawContext2D);
			holdTargets(i, keep ? old as DrawContext2D : null);
			if (s.depths[i] != NO_DEPTH) { enterDepth(i, s.depths[i]); }
			drawFiltered(s, i, a, vw, vh);
			if (s.depths[i] != NO_DEPTH) { leaveDepth(); }
			const adoptedAll: boolean = releaseHold();
			if (!keep || !adoptedAll) { freshFilters = freshFilters + 1; }
			p = end;
		} else {
			const na: float32 = a * s.paints[i].alpha;
			s.alphas[i] = na;
			if (s.orders[i].layerSlot) {
				if ((s.lanes.length as int32) > 0) {
					console.log(`void2d: layer slot on node ${i} inside a noOverlap subtree`);
					unreachable;
				}
				splitRun();
			}
			if (s.depths[i] != NO_DEPTH) {
				enterDepth(i, s.depths[i]);
				s.maskEnds.push(end);
				s.maskKinds.push(Enclosure.Depth);
			}
			const start: PaintIndex = paintIndex();
			let q: int32 = p + 1;
			if (old !== null && reusable(s, i, old as DrawContext2D)) {
				const source: DrawContext2D = old as DrawContext2D;
				const first: PaintIndex = source.paintStarts[i];
				let last: PaintIndex = source.paintEnds[i];
				if (s.kinds[i] !== DrawKind.Mask && !lanesFor(s, i)) {
					while (q < n && joins(s, source, q, last)) {
						last = source.paintEnds[s.order[q]];
						q = q + 1;
					}
				}
				copyPainted(source, first, last);
				continueAfter(first, last, start);
				for (let r: int32 = p; r < q; r++) {
					const j: int32 = s.order[r];
					recordPaint(
						j,
						carried(source.paintStarts[j], first, start),
						carried(source.paintEnds[j], first, start),
					);
				}
				s.reused = s.reused + (q - p);
			} else {
				drawOwn(s, i, na, vw, vh);
				recordPaint(i, start, paintIndex());
			}
			let into: boolean = q == p + 1;
			if (into && s.kinds[i] === DrawKind.Mask) {
				if (s.scrollScope(i)) {
					enterScopeOf(s, i);
					s.maskEnds.push(end);
					s.maskKinds.push(Enclosure.Scope);
				} else if (pushMask(s, i)) {
					s.maskEnds.push(end);
					s.maskKinds.push(Enclosure.Clip);
				} else {
					popClip();
					markRows(s, p + 1, end, PaintState.Unpainted);
					into = false;
					q = end;
				}
			}
			if (into && lanesFor(s, i)) { openLanes(s, i, end); }
			p = into ? p + 1 : q;
		}
	}
	while ((s.maskEnds.length as int32) > 0) { closeEnclosure(s); }
	if (old !== null && freshFilters == 0 && !(old as DrawContext2D).targetsPending
		&& (old as DrawContext2D).frameLive) {
		currentContext().targetsPending = false;
	}
	setSpliceSource(null);
}

function joins(s: Scene2D, source: DrawContext2D, q: int32, last: PaintIndex): boolean {
	const ends: int32 = s.maskEnds.length as int32;
	if (ends > 0 && s.maskEnds[ends - 1] <= q) { return false; }
	const j: int32 = s.order[q];
	if (!s.orders[j].visible || throughTarget(s, j) || s.depths[j] != NO_DEPTH) { return false; }
	if (s.kinds[j] === DrawKind.Mask || lanesFor(s, j) || s.parents[j] == laneParent(s)) {
		return false;
	}
	if (paintStateIn(source, j) != PaintState.Painted) { return false; }
	if (s.queued[j] == s.patchSerial || !s.changed[j].isEmpty()) { return false; }
	const end: PaintIndex = source.paintEnds[j];
	if (end.commands != last.commands || end.effects != last.effects || end.effect != NO_EFFECT ||
		end.blocks != last.blocks || end.shader != NO_SHADER) {
		return false;
	}
	return source.paintStarts[j] == last;
}
