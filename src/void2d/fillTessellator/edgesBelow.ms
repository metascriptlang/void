import { Vec2 } from "../types";
import { fabs, slope, comparePositions, solveTForY, remapTInRange } from "./geometry";
import { EdgeData } from "./eventQueue";
import { PendingEdge } from "./activeEdge";
import { FillTessellator, removeAt } from "./state";

const COINCIDENT_SLOPE: float32 = 0.00005;

export function sortEdgesBelow(this sweep: FillTessellator): void {
	if ((sweep.edgesBelow.length as int32) < 2) { return; }
	const origin: Vec2 = sweep.currentPosition;
	for (let i: int32 = 0; i < (sweep.edgesBelow.length as int32); i++) {
		const to: Vec2 = sweep.edgesBelow[i].to;
		sweep.edgesBelow[i].sortKey = slope(to.x - origin.x, to.y - origin.y);
	}
	sweep.edgesBelow.sort((a, b) => a.sortKey < b.sortKey ? -1 : (a.sortKey > b.sortKey ? 1 : 0));
}

export function handleCoincidentEdgesBelow(this sweep: FillTessellator): void {
	const count: int32 = sweep.edgesBelow.length as int32;
	if (count < 2) { return; }
	for (let idx: int32 = count - 2; idx >= 0; idx--) {
		const aSlope: float32 = sweep.edgesBelow[idx].sortKey;
		const bSlope: float32 = sweep.edgesBelow[idx + 1].sortKey;
		const angleIsClose: boolean = fabs(aSlope) <= 1.0
			? fabs(aSlope - bSlope) < COINCIDENT_SLOPE
			: fabs(1.0 / aSlope - 1.0 / bSlope) < COINCIDENT_SLOPE;
		if (angleIsClose) { sweep.mergeCoincidentEdges(idx, idx + 1); }
	}
}

function mergeCoincidentEdges(this sweep: FillTessellator, aIdx: int32, bIdx: int32): void {
	const aTo: Vec2 = sweep.edgesBelow[aIdx].to;
	const bTo: Vec2 = sweep.edgesBelow[bIdx].to;
	const order: int32 = comparePositions(aTo, bTo);
	const lowerIdx: int32 = order < 0 ? bIdx : aIdx;
	const upperIdx: int32 = order < 0 ? aIdx : bIdx;
	const split: boolean = order != 0;
	sweep.edgesBelow[upperIdx].winding =
		sweep.edgesBelow[upperIdx].winding + sweep.edgesBelow[lowerIdx].winding;
	const splitPoint: Vec2 = sweep.edgesBelow[upperIdx].to;
	const edge: PendingEdge = sweep.edgesBelow[lowerIdx];
	removeAt(sweep.edgesBelow, lowerIdx);
	if (!split) { return; }
	const src: EdgeData = sweep.events.edgeData[edge.srcEdge];
	const t: float32 = solveTForY(sweep.currentPosition, edge.to, splitPoint.y);
	const remapped: float32 = remapTInRange(t, src.rangeStart, edge.rangeEnd);
	sweep.events.insertSorted(splitPoint, {
		...src, rangeStart: remapped, rangeEnd: edge.rangeEnd, winding: edge.winding,
		to: edge.to, isEdge: true,
	}, sweep.currentEventId);
}
