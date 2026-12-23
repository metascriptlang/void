import { Vec2 } from "../types";
import { NO_ID, EdgeData } from "./eventQueue";
import { WindingState, update, ActiveEdge, ActiveEdgeScan } from "./activeEdge";
import { SweepFault, refuse, FillTessellator } from "./state";
import { scanActiveEdges } from "./activeScan";
import { sortEdgesBelow, handleCoincidentEdgesBelow } from "./edgesBelow";
import { splitEvent, handleIntersections } from "./intersections";
import { recoverFromError } from "./activeSort";

function faultName(fault: SweepFault): string {
	return match (fault) {
		SweepFault.EdgeOrderLeftOfPoint => "incorrect active edge order (1)",
		SweepFault.EdgeOrderEndsAtPoint => "incorrect active edge order (2)",
		SweepFault.EdgeOrderCrossesPoint => "incorrect active edge order (3)",
		SweepFault.EdgeOrderAboveConnection => "incorrect active edge order (4)",
		SweepFault.EdgeOrderBeforeConnection => "incorrect active edge order (5)",
		SweepFault.InsufficientNumberOfSpans => "insufficient number of spans",
		SweepFault.MergeVertexOutside => "merge vertex outside",
	};
}

export function run(this sweep: FillTessellator): void {
	sweep.currentEventId = sweep.events.first;
	while (sweep.currentEventId != NO_ID) {
		sweep.initializeEvents();
		const first: Result<void, SweepFault> = sweep.processEvents();
		if (!first.ok) {
			sweep.recoverFromError();
			const second: Result<void, SweepFault> = sweep.processEvents();
			if (!second.ok) {
				const at: Vec2 = sweep.currentPosition;
				refuse(`failed at (${at.x}, ${at.y}): ${faultName(second.error)}`);
			}
		}
		sweep.currentEventId = sweep.events.events[sweep.currentEventId].nextEvent;
	}
	if ((sweep.active.length as int32) != 0 || (sweep.spans.length as int32) != 0) {
		refuse(
			`ended with ${sweep.active.length} active edges and ${sweep.spans.length} open spans`,
		);
	}
}

function initializeEvents(this sweep: FillTessellator): void {
	const currentEvent: int32 = sweep.currentEventId;
	sweep.currentPosition = sweep.events.events[currentEvent].position;
	sweep.currentVertex = sweep.positions.length as int32;
	sweep.positions.push(sweep.currentPosition);
	sweep.endpoints.push(sweep.endpointOf(currentEvent));
	let sibling: int32 = currentEvent;
	while (sibling != NO_ID) {
		const edge: EdgeData = sweep.events.edgeData[sibling];
		if (edge.isEdge) {
			sweep.edgesBelow.push({
				to: edge.to, sortKey: 0.0, srcEdge: sibling, winding: edge.winding,
				rangeEnd: edge.rangeEnd,
			});
		}
		sibling = sweep.events.events[sibling].nextSibling;
	}
}

function processEvents(this sweep: FillTessellator): Result<void, SweepFault> {
	try sweep.scanActiveEdges();
	sweep.processEdgesAbove();
	sweep.processEdgesBelow();
	sweep.updateActiveEdges();
	return Result.ok(null);
}

function processEdgesAbove(this sweep: FillTessellator): void {
	const scan: ActiveEdgeScan = sweep.scan;
	for (const event of scan.vertexEvents) {
		sweep.span(event.span).vertex(sweep.currentPosition, sweep.currentVertex, event.side);
	}
	for (const spanIdx of scan.spansToEnd) {
		sweep.endSpan(spanIdx, sweep.currentPosition, sweep.currentVertex);
	}
	if ((scan.spansToEnd.length as int32) > 0) { sweep.cleanupSpans(); }
	for (const edgeIdx of scan.edgesToSplit) {
		const edge: ActiveEdge = sweep.active[edgeIdx];
		sweep.edgesBelow.push({
			to: edge.to, sortKey: 0.0, srcEdge: edge.srcEdge, winding: edge.winding,
			rangeEnd: edge.rangeEnd,
		});
		sweep.active[edgeIdx].to = sweep.currentPosition;
	}
	if (scan.mergeEvent) {
		const at: int32 = scan.aboveStart;
		sweep.active[at].isMerge = true;
		sweep.active[at].from = sweep.active[at].to;
		sweep.active[at].winding = 0;
		sweep.active[at].fromId = sweep.currentVertex;
		scan.aboveStart = scan.aboveStart + 1;
	}
}

function processEdgesBelow(this sweep: FillTessellator): void {
	const scan: ActiveEdgeScan = sweep.scan;
	let winding: WindingState = scan.windingBeforePoint;
	sweep.sortEdgesBelow();
	sweep.handleCoincidentEdgesBelow();
	if (scan.splitEvent) { sweep.splitEvent(scan.aboveStart - 1, winding.spanIndex); }
	let firstPendingEdge: boolean = true;
	for (const pending of sweep.edgesBelow) {
		if (!firstPendingEdge && winding.isIn) {
			sweep.beginSpan(winding.spanIndex, sweep.currentPosition, sweep.currentVertex);
		}
		winding.update(sweep.rule, pending.winding);
		firstPendingEdge = false;
	}
}

function updateActiveEdges(this sweep: FillTessellator): void {
	const start: int32 = sweep.scan.aboveStart;
	const end: int32 = sweep.scan.aboveEnd;
	sweep.handleIntersections(start, end);
	const next: ActiveEdge[] = [];
	for (let i: int32 = 0; i < start; i++) { next.push(sweep.active[i]); }
	for (const edge of sweep.edgesBelow) {
		next.push({
			from: sweep.currentPosition, to: edge.to, winding: edge.winding, isMerge: false,
			fromId: sweep.currentVertex, srcEdge: edge.srcEdge, rangeEnd: edge.rangeEnd,
		});
	}
	for (let i: int32 = end; i < (sweep.active.length as int32); i++) {
		next.push(sweep.active[i]);
	}
	sweep.active = next;
	sweep.edgesBelow = [];
}
