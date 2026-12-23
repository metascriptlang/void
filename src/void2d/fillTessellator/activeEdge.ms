import { Vec2 } from "../types";
import { FillRule, isIn } from "./rule";
import { fmax, fmin, solveXForY } from "./geometry";
import { Side } from "./monotone";

// ===== the sweep line (fill.rs) =====

export struct WindingState {
	spanIndex: int32;
	number: int32;
	isIn: boolean;
}

export const WINDING_START: WindingState = { spanIndex: -1, number: 0, isIn: false };

export function update(this ref w: WindingState, rule: FillRule, edgeWinding: int32): void {
	w.number = w.number + edgeWinding;
	w.isIn = isIn(rule, w.number);
	if (w.isIn) { w.spanIndex = w.spanIndex + 1; }
}

export struct ActiveEdge {
	from: Vec2;
	to: Vec2;
	winding: int32;
	isMerge: boolean;
	fromId: int32;
	srcEdge: int32;
	rangeEnd: float32;
}

export function minX(this e: ActiveEdge): float32 { return fmin(e.from.x, e.to.x); }
export function maxX(this e: ActiveEdge): float32 { return fmax(e.from.x, e.to.x); }

export function solveX(this e: ActiveEdge, y: float32): float32 {
	return fmin(fmax(solveXForY(e.from, e.to, y), e.minX()), e.maxX());
}

export struct PendingEdge {
	to: Vec2;
	sortKey: float32;
	srcEdge: int32;
	winding: int32;
	rangeEnd: float32;
}

struct VertexEvent {
	span: int32;
	side: Side;
}

export class ActiveEdgeScan {
	vertexEvents: VertexEvent[] = [];
	edgesToSplit: int32[] = [];
	spansToEnd: int32[] = [];
	mergeEvent: boolean = false;
	splitEvent: boolean = false;
	mergeSplitEvent: boolean = false;
	aboveStart: int32 = 0;
	aboveEnd: int32 = 0;
	windingBeforePoint: WindingState = WINDING_START;

	reset(): void {
		this.vertexEvents = [];
		this.edgesToSplit = [];
		this.spansToEnd = [];
		this.mergeEvent = false;
		this.splitEvent = false;
		this.mergeSplitEvent = false;
		this.aboveStart = 0;
		this.aboveEnd = 0;
		this.windingBeforePoint = WINDING_START;
	}
}
