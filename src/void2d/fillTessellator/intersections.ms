import { Vec2, vec2 } from "../types";
import {
	fmax, fmin, samePoint, isAfter, isNear, remapTInRange, nextUp, Segment64, segment64,
	IntersectionT, NO_INTERSECTION, intersectionT, sample32,
} from "./geometry";
import { NO_ID, EdgeData } from "./eventQueue";
import { Side } from "./monotone";
import { ActiveEdge, minX, maxX, PendingEdge } from "./activeEdge";
import { refuse, FillTessellator } from "./state";

export function splitEvent(
	this sweep: FillTessellator, leftEnclosingEdgeIdx: int32, leftSpanIdx: int32,
): void {
	const left: ActiveEdge = sweep.active[leftEnclosingEdgeIdx];
	const right: ActiveEdge = sweep.active[leftEnclosingEdgeIdx + 1];
	const rightSpanIdx: int32 = leftSpanIdx + 1;
	if (isAfter(left.from, right.from)) {
		sweep.beginSpan(leftSpanIdx, left.from, left.fromId);
	} else {
		sweep.beginSpan(rightSpanIdx, right.from, right.fromId);
	}
	sweep.span(leftSpanIdx).vertex(sweep.currentPosition, sweep.currentVertex, Side.Right);
	sweep.span(rightSpanIdx).vertex(sweep.currentPosition, sweep.currentVertex, Side.Left);
}

export function handleIntersections(
	this sweep: FillTessellator, skipStart: int32, skipEnd: int32,
): void {
	for (let b: int32 = 0; b < (sweep.edgesBelow.length as int32); b++) {
		const below: PendingEdge = sweep.edgesBelow[b];
		const belowMinX: float32 = fmin(sweep.currentPosition.x, below.to.x);
		const belowMaxX: float32 = fmax(sweep.currentPosition.x, below.to.x);
		const belowSegment: Segment64 = segment64(sweep.currentPosition, below.to);
		let tbMin: float64 = 1.0;
		let best: IntersectionT = NO_INTERSECTION;
		let bestEdge: int32 = NO_ID;
		for (let i: int32 = 0; i < (sweep.active.length as int32); i++) {
			if (i >= skipStart && i < skipEnd) { continue; }
			const edge: ActiveEdge = sweep.active[i];
			if (edge.isMerge || belowMinX > edge.maxX()) { continue; }
			if (belowMaxX < edge.minX()) { continue; }
			const hit: IntersectionT = intersectionT(segment64(edge.from, edge.to), belowSegment);
			if (hit.found && hit.tb < tbMin && hit.tb > 0.0 && hit.ta > 0.0 && hit.ta <= 1.0) {
				tbMin = hit.tb;
				best = hit;
				bestEdge = i;
			}
		}
		if (bestEdge != NO_ID) {
			sweep.processIntersection(best.ta, best.tb, bestEdge, b, belowSegment);
		}
	}
}

function processIntersection(
	this sweep: FillTessellator,
	ta: float64,
	tb: float64,
	activeIdx: int32,
	belowIdx: int32,
	belowSegment: Segment64,
): void {
	let position: Vec2 = sample32(belowSegment, tb);
	const active: ActiveEdge = sweep.active[activeIdx];
	if (samePoint(sweep.currentPosition, position)) {
		sweep.active[activeIdx].from = position;
		const src: EdgeData = sweep.events.edgeData[active.srcEdge];
		sweep.events.edgeData[active.srcEdge].rangeStart =
			remapTInRange(ta as float32, src.rangeStart, active.rangeEnd);
		return;
	}
	if (!isAfter(position, sweep.currentPosition)) {
		position = vec2(position.x, nextUp(sweep.currentPosition.y));
	}
	if (!isAfter(position, sweep.currentPosition)) {
		const at: Vec2 = sweep.currentPosition;
		refuse(
			`placed an intersection at (${position.x}, ${position.y}), ` +
				`not after the sweep at (${at.x}, ${at.y})`,
		);
	}
	const below: PendingEdge = sweep.edgesBelow[belowIdx];
	if (isNear(position, below.to)) {
		position = below.to;
	} else if (isNear(position, active.to)) {
		position = active.to;
	}
	const aData: EdgeData = sweep.events.edgeData[active.srcEdge];
	const bData: EdgeData = sweep.events.edgeData[below.srcEdge];
	let insertedEvent: int32 = NO_ID;
	let flippedActive: boolean = false;
	if (!samePoint(active.to, position) && !samePoint(active.from, position)) {
		const remappedTa: float32 =
			remapTInRange(ta as float32, aData.rangeStart, active.rangeEnd);
		if (isAfter(active.to, position)) {
			insertedEvent = sweep.events.insertSorted(position, {
				...aData, rangeStart: remappedTa, rangeEnd: active.rangeEnd,
				winding: active.winding, to: active.to, isEdge: true,
			}, sweep.currentEventId);
		} else {
			flippedActive = true;
			sweep.events.insertSorted(active.to, {
				...aData, rangeStart: active.rangeEnd, rangeEnd: remappedTa,
				winding: -active.winding, to: position, isEdge: true,
			}, sweep.currentEventId);
		}
		sweep.active[activeIdx].to = position;
		sweep.active[activeIdx].rangeEnd = remappedTa;
	}
	if (!samePoint(below.to, position) && !samePoint(sweep.currentPosition, position)) {
		const remappedTb: float32 =
			remapTInRange(tb as float32, bData.rangeStart, below.rangeEnd);
		if (isAfter(below.to, position)) {
			const data: EdgeData = {
				...bData, rangeStart: remappedTb, rangeEnd: below.rangeEnd,
				winding: below.winding, to: below.to, isEdge: true,
			};
			if (insertedEvent != NO_ID) {
				sweep.events.insertSibling(insertedEvent, position, data);
			} else {
				sweep.events.insertSorted(position, data, sweep.currentEventId);
			}
		} else {
			sweep.events.insertSorted(below.to, {
				...bData, rangeStart: below.rangeEnd, rangeEnd: remappedTb,
				winding: -below.winding, to: position, isEdge: true,
			}, sweep.currentEventId);
			if (flippedActive) {
				sweep.events.vertexEventSorted(position, bData.toId, sweep.currentEventId);
			}
		}
		sweep.edgesBelow[belowIdx].to = position;
		sweep.edgesBelow[belowIdx].rangeEnd = remappedTb;
	}
}
