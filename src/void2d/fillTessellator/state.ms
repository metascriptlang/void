import { Vec2, vec2 } from "../types";
import { FillRule } from "./rule";
import { NO_ID, EdgeData, EventQueue } from "./eventQueue";
import { MonotoneTessellator } from "./monotone";
import { ActiveEdge, PendingEdge, ActiveEdgeScan } from "./activeEdge";
import { stop } from "../stop";

const FILL_TOLERANCE: float32 = 0.1;

export enum SweepFault {
	EdgeOrderLeftOfPoint,
	EdgeOrderEndsAtPoint,
	EdgeOrderCrossesPoint,
	EdgeOrderAboveConnection,
	EdgeOrderBeforeConnection,
	InsufficientNumberOfSpans,
	MergeVertexOutside,
}

export function refuse(message: string): never {
	stop(`fill tessellation ${message}`);
}

export struct FillTessellation {
	positions: Vec2[];
	endpoints: int32[];
	triangles: int32[];
}

export function removeAt<T>(items: T[], at: int32): void {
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
}
