import { Vec2, vec2 } from "../types";
import { FillRule, isIn } from "./rule";
import {
	fmax, fmin, fabs, slope, samePoint, isAfter, comparePositions, isNear, solveTForY,
	remapTInRange, nextUp, Segment64, segment64, IntersectionT, NO_INTERSECTION, intersectionT,
	sample32,
} from "./geometry";
import { NO_ID, EdgeData, EventQueue } from "./eventQueue";
import { Side, MonotoneTessellator } from "./monotone";
import {
	WindingState, WINDING_START, update, ActiveEdge, minX, maxX, solveX, PendingEdge,
	ActiveEdgeScan,
} from "./activeEdge";

const FILL_TOLERANCE: float32 = 0.1;
const COINCIDENT_SLOPE: float32 = 0.00005;

enum SweepFault {
	EdgeOrderLeftOfPoint,
	EdgeOrderEndsAtPoint,
	EdgeOrderCrossesPoint,
	EdgeOrderAboveConnection,
	EdgeOrderBeforeConnection,
	InsufficientNumberOfSpans,
	MergeVertexOutside,
}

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

export function refuse(message: string): never {
	console.log(`void2d: fill tessellation ${message}`);
	unreachable;
}

export struct FillTessellation {
	positions: Vec2[];
	endpoints: int32[];
	triangles: int32[];
}

function removeAt<T>(items: T[], at: int32): void {
	const n: int32 = items.length as int32;
	for (let i: int32 = at; i + 1 < n; i++) { items[i] = items[i + 1]; }
	items.pop();
}

function insertAt<T>(items: T[], at: int32, item: T): void {
	items.push(item);
	for (let i: int32 = (items.length as int32) - 1; i > at; i--) { items[i] = items[i - 1]; }
	items[at] = item;
}

export class FillTessellator {
	rule: FillRule;
	tolerance: float32 = FILL_TOLERANCE * 0.5;
	currentPosition: Vec2 = vec2(0.0, 0.0);
	currentVertex: int32 = NO_ID;
	currentEventId: int32 = NO_ID;
	active: ActiveEdge[] = [];
	edgesBelow: PendingEdge[] = [];
	spans: MonotoneTessellator[] = [];
	live: boolean[] = [];
	scan: ActiveEdgeScan = new ActiveEdgeScan();
	events: EventQueue = new EventQueue();
	positions: Vec2[] = [];
	endpoints: int32[] = [];
	triangles: int32[] = [];

	constructor(rule: FillRule) { this.rule = rule; }

	beginSpan(spanIdx: int32, position: Vec2, vertex: int32): void {
		const tess: MonotoneTessellator = new MonotoneTessellator();
		tess.begin(position, vertex);
		insertAt(this.spans, spanIdx, tess);
		insertAt(this.live, spanIdx, true);
	}

	span(spanIdx: int32): MonotoneTessellator {
		if (!this.live[spanIdx]) { refuse(`reached span ${spanIdx} after it ended`); }
		return this.spans[spanIdx];
	}

	endSpan(spanIdx: int32, position: Vec2, id: int32): void {
		const tess: MonotoneTessellator = this.span(spanIdx);
		tess.end(position, id);
		tess.tess.flush(this.triangles);
		this.live[spanIdx] = false;
	}

	cleanupSpans(): void {
		const spans: MonotoneTessellator[] = [];
		const live: boolean[] = [];
		for (let i: int32 = 0; i < (this.spans.length as int32); i++) {
			if (!this.live[i]) { continue; }
			spans.push(this.spans[i]);
			live.push(true);
		}
		this.spans = spans;
		this.live = live;
	}

	run(): void {
		this.currentEventId = this.events.first;
		while (this.currentEventId != NO_ID) {
			this.initializeEvents();
			const first: Result<void, SweepFault> = this.processEvents();
			if (!first.ok) {
				this.recoverFromError();
				const second: Result<void, SweepFault> = this.processEvents();
				if (!second.ok) {
					const at: Vec2 = this.currentPosition;
					refuse(`failed at (${at.x}, ${at.y}): ${faultName(second.error)}`);
				}
			}
			this.currentEventId = this.events.events[this.currentEventId].nextEvent;
		}
		if ((this.active.length as int32) != 0 || (this.spans.length as int32) != 0) {
			refuse(`ended with ${this.active.length} active edges and ${this.spans.length} open spans`);
		}
	}

	endpointOf(event: int32): int32 {
		let current: int32 = event;
		while (current != NO_ID) {
			const edge: EdgeData = this.events.edgeData[current];
			if (edge.rangeStart == 0.0) { return edge.fromId; }
			if (edge.rangeStart == 1.0) { return edge.toId; }
			current = this.events.events[current].nextSibling;
		}
		return NO_ID;
	}

	initializeEvents(): void {
		const currentEvent: int32 = this.currentEventId;
		this.currentPosition = this.events.events[currentEvent].position;
		this.currentVertex = this.positions.length as int32;
		this.positions.push(this.currentPosition);
		this.endpoints.push(this.endpointOf(currentEvent));
		let sibling: int32 = currentEvent;
		while (sibling != NO_ID) {
			const edge: EdgeData = this.events.edgeData[sibling];
			if (edge.isEdge) {
				this.edgesBelow.push({
					to: edge.to, sortKey: 0.0, srcEdge: sibling, winding: edge.winding,
					rangeEnd: edge.rangeEnd,
				});
			}
			sibling = this.events.events[sibling].nextSibling;
		}
	}

	processEvents(): Result<void, SweepFault> {
		try this.scanActiveEdges();
		this.processEdgesAbove();
		this.processEdgesBelow();
		this.updateActiveEdges();
		return Result.ok(null);
	}

	scanActiveEdges(): Result<void, SweepFault> {
		const scan: ActiveEdgeScan = this.scan;
		scan.reset();
		const position: Vec2 = this.currentPosition;
		const currentX: float32 = position.x;
		const count: int32 = this.active.length as int32;
		let connectingEdges: boolean = false;
		let idx: int32 = 0;
		let winding: WindingState = WINDING_START;
		let previousWasMerge: boolean = false;
		while (idx < count) {
			const edge: ActiveEdge = this.active[idx];
			if (edge.isMerge) {
				winding.spanIndex = winding.spanIndex + 1;
				idx++;
				previousWasMerge = true;
				continue;
			}
			let before: boolean = true;
			if (edge.maxX() < currentX) {
				before = true;
			} else if (samePoint(position, edge.to)) {
				connectingEdges = true;
				before = false;
			} else if (edge.minX() > currentX) {
				before = false;
			} else if (edge.from.y == edge.to.y) {
				connectingEdges = true;
				before = false;
			} else {
				const ex: float32 = edge.solveX(position.y);
				if (fabs(ex - currentX) <= this.tolerance) {
					connectingEdges = true;
					before = false;
				} else {
					before = !(ex > currentX);
				}
			}
			if (!before) { break; }
			winding.update(this.rule, edge.winding);
			previousWasMerge = false;
			idx++;
		}
		scan.aboveStart = idx;
		scan.windingBeforePoint = winding;
		if (previousWasMerge) {
			scan.windingBeforePoint.spanIndex = scan.windingBeforePoint.spanIndex - 1;
			scan.aboveStart = scan.aboveStart - 1;
			if (!connectingEdges) {
				scan.vertexEvents.push({ span: winding.spanIndex - 1, side: Side.Right });
				scan.vertexEvents.push({ span: winding.spanIndex, side: Side.Left });
				scan.mergeSplitEvent = true;
			}
		}
		scan.splitEvent = !connectingEdges && winding.isIn && !scan.mergeSplitEvent;
		if (connectingEdges) {
			const inBeforeVertex: boolean = winding.isIn;
			let firstConnectingEdge: boolean = !previousWasMerge;
			while (idx < count) {
				const edge: ActiveEdge = this.active[idx];
				if (edge.isMerge) {
					if (!winding.isIn) { return Result.err(SweepFault.MergeVertexOutside); }
					scan.spansToEnd.push(winding.spanIndex);
					winding.spanIndex = winding.spanIndex + 1;
					idx++;
					firstConnectingEdge = false;
					continue;
				}
				const connects: boolean = try this.isEdgeConnecting(edge, idx);
				if (!connects) { break; }
				if (!firstConnectingEdge && winding.isIn) { scan.spansToEnd.push(winding.spanIndex); }
				winding.update(this.rule, edge.winding);
				if (winding.isIn && winding.spanIndex >= (this.spans.length as int32)) {
					return Result.err(SweepFault.InsufficientNumberOfSpans);
				}
				idx++;
				firstConnectingEdge = false;
			}
			const inAfterVertex: boolean = winding.isIn;
			if (
				inBeforeVertex && inAfterVertex && (this.edgesBelow.length as int32) == 0 &&
				(scan.edgesToSplit.length as int32) == 0
			) {
				scan.mergeEvent = true;
			}
			if (inBeforeVertex) {
				scan.vertexEvents.push({ span: scan.windingBeforePoint.spanIndex, side: Side.Right });
			}
			if (inAfterVertex) {
				scan.vertexEvents.push({ span: winding.spanIndex, side: Side.Left });
			}
		}
		scan.aboveEnd = idx;
		return this.checkRemainingEdges(idx, currentX);
	}

	checkRemainingEdges(from: int32, currentX: float32): Result<void, SweepFault> {
		for (let i: int32 = from; i < (this.active.length as int32); i++) {
			const edge: ActiveEdge = this.active[i];
			if (edge.isMerge) { continue; }
			const lowX: float32 = edge.minX();
			if (lowX > currentX) { continue; }
			if (edge.maxX() < currentX) { return Result.err(SweepFault.EdgeOrderLeftOfPoint); }
			if (samePoint(this.currentPosition, edge.to)) {
				return Result.err(SweepFault.EdgeOrderEndsAtPoint);
			}
			if (lowX < currentX && edge.solveX(this.currentPosition.y) < currentX) {
				return Result.err(SweepFault.EdgeOrderCrossesPoint);
			}
		}
		return Result.ok(null);
	}

	isEdgeConnecting(edge: ActiveEdge, idx: int32): Result<boolean, SweepFault> {
		const currentX: float32 = this.currentPosition.x;
		const threshold: float32 = this.tolerance;
		const lowX: float32 = edge.minX();
		const highX: float32 = edge.maxX();
		if (highX + threshold < currentX || edge.to.y < this.currentPosition.y) {
			return Result.err(SweepFault.EdgeOrderAboveConnection);
		}
		if (lowX > currentX) { return Result.ok(false); }
		if (samePoint(this.currentPosition, edge.to)) { return Result.ok(true); }
		let ex: float32 = edge.to.x;
		if (edge.from.y != edge.to.y) {
			ex = edge.solveX(this.currentPosition.y);
		} else if (highX >= currentX && lowX <= currentX) {
			ex = currentX;
		}
		if (fabs(ex - currentX) <= threshold) {
			this.scan.edgesToSplit.push(idx);
			return Result.ok(true);
		}
		if (ex < currentX) { return Result.err(SweepFault.EdgeOrderBeforeConnection); }
		return Result.ok(false);
	}

	processEdgesAbove(): void {
		const scan: ActiveEdgeScan = this.scan;
		for (const event of scan.vertexEvents) {
			this.span(event.span).vertex(this.currentPosition, this.currentVertex, event.side);
		}
		for (const spanIdx of scan.spansToEnd) {
			this.endSpan(spanIdx, this.currentPosition, this.currentVertex);
		}
		if ((scan.spansToEnd.length as int32) > 0) { this.cleanupSpans(); }
		for (const edgeIdx of scan.edgesToSplit) {
			const edge: ActiveEdge = this.active[edgeIdx];
			this.edgesBelow.push({
				to: edge.to, sortKey: 0.0, srcEdge: edge.srcEdge, winding: edge.winding,
				rangeEnd: edge.rangeEnd,
			});
			this.active[edgeIdx].to = this.currentPosition;
		}
		if (scan.mergeEvent) {
			const at: int32 = scan.aboveStart;
			this.active[at].isMerge = true;
			this.active[at].from = this.active[at].to;
			this.active[at].winding = 0;
			this.active[at].fromId = this.currentVertex;
			scan.aboveStart = scan.aboveStart + 1;
		}
	}

	processEdgesBelow(): void {
		const scan: ActiveEdgeScan = this.scan;
		let winding: WindingState = scan.windingBeforePoint;
		this.sortEdgesBelow();
		this.handleCoincidentEdgesBelow();
		if (scan.splitEvent) { this.splitEvent(scan.aboveStart - 1, winding.spanIndex); }
		let firstPendingEdge: boolean = true;
		for (const pending of this.edgesBelow) {
			if (!firstPendingEdge && winding.isIn) {
				this.beginSpan(winding.spanIndex, this.currentPosition, this.currentVertex);
			}
			winding.update(this.rule, pending.winding);
			firstPendingEdge = false;
		}
	}

	updateActiveEdges(): void {
		const start: int32 = this.scan.aboveStart;
		const end: int32 = this.scan.aboveEnd;
		this.handleIntersections(start, end);
		const next: ActiveEdge[] = [];
		for (let i: int32 = 0; i < start; i++) { next.push(this.active[i]); }
		for (const edge of this.edgesBelow) {
			next.push({
				from: this.currentPosition, to: edge.to, winding: edge.winding, isMerge: false,
				fromId: this.currentVertex, srcEdge: edge.srcEdge, rangeEnd: edge.rangeEnd,
			});
		}
		for (let i: int32 = end; i < (this.active.length as int32); i++) {
			next.push(this.active[i]);
		}
		this.active = next;
		this.edgesBelow = [];
	}

	splitEvent(leftEnclosingEdgeIdx: int32, leftSpanIdx: int32): void {
		const left: ActiveEdge = this.active[leftEnclosingEdgeIdx];
		const right: ActiveEdge = this.active[leftEnclosingEdgeIdx + 1];
		const rightSpanIdx: int32 = leftSpanIdx + 1;
		if (isAfter(left.from, right.from)) {
			this.beginSpan(leftSpanIdx, left.from, left.fromId);
		} else {
			this.beginSpan(rightSpanIdx, right.from, right.fromId);
		}
		this.span(leftSpanIdx).vertex(this.currentPosition, this.currentVertex, Side.Right);
		this.span(rightSpanIdx).vertex(this.currentPosition, this.currentVertex, Side.Left);
	}

	handleIntersections(skipStart: int32, skipEnd: int32): void {
		for (let b: int32 = 0; b < (this.edgesBelow.length as int32); b++) {
			const below: PendingEdge = this.edgesBelow[b];
			const belowMinX: float32 = fmin(this.currentPosition.x, below.to.x);
			const belowMaxX: float32 = fmax(this.currentPosition.x, below.to.x);
			const belowSegment: Segment64 = segment64(this.currentPosition, below.to);
			let tbMin: float64 = 1.0;
			let best: IntersectionT = NO_INTERSECTION;
			let bestEdge: int32 = NO_ID;
			for (let i: int32 = 0; i < (this.active.length as int32); i++) {
				if (i >= skipStart && i < skipEnd) { continue; }
				const edge: ActiveEdge = this.active[i];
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
				this.processIntersection(best.ta, best.tb, bestEdge, b, belowSegment);
			}
		}
	}

	processIntersection(
		ta: float64,
		tb: float64,
		activeIdx: int32,
		belowIdx: int32,
		belowSegment: Segment64,
	): void {
		let position: Vec2 = sample32(belowSegment, tb);
		const active: ActiveEdge = this.active[activeIdx];
		if (samePoint(this.currentPosition, position)) {
			this.active[activeIdx].from = position;
			const src: EdgeData = this.events.edgeData[active.srcEdge];
			this.events.edgeData[active.srcEdge].rangeStart =
				remapTInRange(ta as float32, src.rangeStart, active.rangeEnd);
			return;
		}
		if (!isAfter(position, this.currentPosition)) {
			position = vec2(position.x, nextUp(this.currentPosition.y));
		}
		if (!isAfter(position, this.currentPosition)) {
			const sweep: Vec2 = this.currentPosition;
			refuse(
				`placed an intersection at (${position.x}, ${position.y}), ` +
					`not after the sweep at (${sweep.x}, ${sweep.y})`,
			);
		}
		const below: PendingEdge = this.edgesBelow[belowIdx];
		if (isNear(position, below.to)) {
			position = below.to;
		} else if (isNear(position, active.to)) {
			position = active.to;
		}
		const aData: EdgeData = this.events.edgeData[active.srcEdge];
		const bData: EdgeData = this.events.edgeData[below.srcEdge];
		let insertedEvent: int32 = NO_ID;
		let flippedActive: boolean = false;
		if (!samePoint(active.to, position) && !samePoint(active.from, position)) {
			const remappedTa: float32 =
				remapTInRange(ta as float32, aData.rangeStart, active.rangeEnd);
			if (isAfter(active.to, position)) {
				insertedEvent = this.events.insertSorted(position, {
					...aData, rangeStart: remappedTa, rangeEnd: active.rangeEnd,
					winding: active.winding, to: active.to, isEdge: true,
				}, this.currentEventId);
			} else {
				flippedActive = true;
				this.events.insertSorted(active.to, {
					...aData, rangeStart: active.rangeEnd, rangeEnd: remappedTa,
					winding: -active.winding, to: position, isEdge: true,
				}, this.currentEventId);
			}
			this.active[activeIdx].to = position;
			this.active[activeIdx].rangeEnd = remappedTa;
		}
		if (!samePoint(below.to, position) && !samePoint(this.currentPosition, position)) {
			const remappedTb: float32 =
				remapTInRange(tb as float32, bData.rangeStart, below.rangeEnd);
			if (isAfter(below.to, position)) {
				const data: EdgeData = {
					...bData, rangeStart: remappedTb, rangeEnd: below.rangeEnd,
					winding: below.winding, to: below.to, isEdge: true,
				};
				if (insertedEvent != NO_ID) {
					this.events.insertSibling(insertedEvent, position, data);
				} else {
					this.events.insertSorted(position, data, this.currentEventId);
				}
			} else {
				this.events.insertSorted(below.to, {
					...bData, rangeStart: below.rangeEnd, rangeEnd: remappedTb,
					winding: -below.winding, to: position, isEdge: true,
				}, this.currentEventId);
				if (flippedActive) {
					this.events.vertexEventSorted(position, bData.toId, this.currentEventId);
				}
			}
			this.edgesBelow[belowIdx].to = position;
			this.edgesBelow[belowIdx].rangeEnd = remappedTb;
		}
	}

	sortActiveEdges(): void {
		const y: float32 = this.currentPosition.y;
		const count: int32 = this.active.length as int32;
		const keys: float32[] = [];
		const order: int32[] = [];
		let hasMergeVertex: boolean = false;
		let prevX: float32 = 0.0;
		for (let i: int32 = 0; i < count; i++) {
			const edge: ActiveEdge = this.active[i];
			order.push(i);
			if (edge.isMerge) {
				hasMergeVertex = true;
				keys.push(prevX);
				continue;
			}
			const eqTo: boolean = edge.to.y == y;
			const eqFrom: boolean = edge.from.y == y;
			let x: float32 = 0.0;
			if (eqTo && eqFrom) {
				const currentX: float32 = this.currentPosition.x;
				x = edge.maxX() >= currentX && edge.minX() <= currentX ? currentX : edge.minX();
			} else if (eqFrom) {
				x = edge.from.x;
			} else if (eqTo) {
				x = edge.to.x;
			} else {
				x = edge.solveX(y);
			}
			keys.push(fmax(x, edge.minX()));
			prevX = x;
		}
		order.sort((a, b) => {
			if (keys[a] < keys[b]) { return -1; }
			if (keys[a] > keys[b]) { return 1; }
			const ea: ActiveEdge = this.active[a];
			const eb: ActiveEdge = this.active[b];
			if (!ea.isMerge && !eb.isMerge) {
				const slopeA: float32 = slope(ea.to.x - ea.from.x, ea.to.y - ea.from.y);
				const slopeB: float32 = slope(eb.to.x - eb.from.x, eb.to.y - eb.from.y);
				if (slopeB < slopeA) { return -1; }
				if (slopeB > slopeA) { return 1; }
			} else if (ea.isMerge && !eb.isMerge) {
				return 1;
			} else if (!ea.isMerge && eb.isMerge) {
				return -1;
			}
			return a - b;
		});
		const sorted: ActiveEdge[] = [];
		for (const i of order) { sorted.push(this.active[i]); }
		this.active = sorted;
		if (!hasMergeVertex) { return; }
		let windingNumber: int32 = 0;
		let i: int32 = 0;
		while (i < count) {
			if (!this.active[i].isMerge) {
				windingNumber = windingNumber + this.active[i].winding;
				i++;
				continue;
			}
			if (isIn(this.rule, windingNumber)) {
				i++;
				continue;
			}
			let target: int32 = NO_ID;
			let w: int32 = windingNumber;
			for (let idx: int32 = i - 1; idx >= 1; idx--) {
				w = w - this.active[idx].winding;
				if (isIn(this.rule, w)) {
					target = idx;
					break;
				}
			}
			if (target != NO_ID) {
				const merge: ActiveEdge = this.active[i];
				for (let k: int32 = i; k > target; k--) { this.active[k] = this.active[k - 1]; }
				this.active[target] = merge;
				i++;
				continue;
			}
			w = windingNumber;
			for (let idx: int32 = i + 1; idx < count; idx++) {
				w = w + this.active[idx].winding;
				if (isIn(this.rule, w)) {
					target = idx;
					break;
				}
			}
			if (target != NO_ID) {
				const merge: ActiveEdge = this.active[i];
				for (let k: int32 = i; k < target; k++) { this.active[k] = this.active[k + 1]; }
				this.active[target] = merge;
			} else {
				i++;
			}
		}
	}

	recoverFromError(): void {
		this.sortActiveEdges();
		const len: int32 = this.active.length as int32;
		if (len > 1 && this.active[len - 1].isMerge) {
			const last: ActiveEdge = this.active[len - 1];
			this.active[len - 1] = this.active[len - 2];
			this.active[len - 2] = last;
		}
		let winding: WindingState = WINDING_START;
		for (const edge of this.active) {
			if (edge.isMerge) {
				winding.spanIndex = winding.spanIndex + 1;
			} else {
				winding.update(this.rule, edge.winding);
			}
			if (winding.spanIndex >= (this.spans.length as int32)) {
				this.beginSpan(winding.spanIndex, edge.from, edge.fromId);
			}
		}
		while ((this.spans.length as int32) > winding.spanIndex + 1) {
			const last: int32 = (this.spans.length as int32) - 1;
			this.span(last).tess.flush(this.triangles);
			this.spans.pop();
			this.live.pop();
		}
	}

	sortEdgesBelow(): void {
		if ((this.edgesBelow.length as int32) < 2) { return; }
		const origin: Vec2 = this.currentPosition;
		for (let i: int32 = 0; i < (this.edgesBelow.length as int32); i++) {
			const to: Vec2 = this.edgesBelow[i].to;
			this.edgesBelow[i].sortKey = slope(to.x - origin.x, to.y - origin.y);
		}
		this.edgesBelow.sort((a, b) => a.sortKey < b.sortKey ? -1 : (a.sortKey > b.sortKey ? 1 : 0));
	}

	handleCoincidentEdgesBelow(): void {
		const count: int32 = this.edgesBelow.length as int32;
		if (count < 2) { return; }
		for (let idx: int32 = count - 2; idx >= 0; idx--) {
			const aSlope: float32 = this.edgesBelow[idx].sortKey;
			const bSlope: float32 = this.edgesBelow[idx + 1].sortKey;
			const angleIsClose: boolean = fabs(aSlope) <= 1.0
				? fabs(aSlope - bSlope) < COINCIDENT_SLOPE
				: fabs(1.0 / aSlope - 1.0 / bSlope) < COINCIDENT_SLOPE;
			if (angleIsClose) { this.mergeCoincidentEdges(idx, idx + 1); }
		}
	}

	mergeCoincidentEdges(aIdx: int32, bIdx: int32): void {
		const aTo: Vec2 = this.edgesBelow[aIdx].to;
		const bTo: Vec2 = this.edgesBelow[bIdx].to;
		const order: int32 = comparePositions(aTo, bTo);
		const lowerIdx: int32 = order < 0 ? bIdx : aIdx;
		const upperIdx: int32 = order < 0 ? aIdx : bIdx;
		const split: boolean = order != 0;
		this.edgesBelow[upperIdx].winding =
			this.edgesBelow[upperIdx].winding + this.edgesBelow[lowerIdx].winding;
		const splitPoint: Vec2 = this.edgesBelow[upperIdx].to;
		const edge: PendingEdge = this.edgesBelow[lowerIdx];
		removeAt(this.edgesBelow, lowerIdx);
		if (!split) { return; }
		const src: EdgeData = this.events.edgeData[edge.srcEdge];
		const t: float32 = solveTForY(this.currentPosition, edge.to, splitPoint.y);
		const remapped: float32 = remapTInRange(t, src.rangeStart, edge.rangeEnd);
		this.events.insertSorted(splitPoint, {
			...src, rangeStart: remapped, rangeEnd: edge.rangeEnd, winding: edge.winding,
			to: edge.to, isEdge: true,
		}, this.currentEventId);
	}
}
