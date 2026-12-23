import { isIn } from "./rule";
import { fmax, slope } from "./geometry";
import { NO_ID } from "./eventQueue";
import { WindingState, WINDING_START, update, ActiveEdge, minX, maxX, solveX } from "./activeEdge";
import { FillTessellator } from "./state";

function sortActiveEdges(this sweep: FillTessellator): void {
	const y: float32 = sweep.currentPosition.y;
	const count: int32 = sweep.active.length as int32;
	const keys: float32[] = [];
	const order: int32[] = [];
	let hasMergeVertex: boolean = false;
	let prevX: float32 = 0.0;
	for (let i: int32 = 0; i < count; i++) {
		const edge: ActiveEdge = sweep.active[i];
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
			const currentX: float32 = sweep.currentPosition.x;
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
		const ea: ActiveEdge = sweep.active[a];
		const eb: ActiveEdge = sweep.active[b];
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
	for (const i of order) { sorted.push(sweep.active[i]); }
	sweep.active = sorted;
	if (!hasMergeVertex) { return; }
	let windingNumber: int32 = 0;
	let i: int32 = 0;
	while (i < count) {
		if (!sweep.active[i].isMerge) {
			windingNumber = windingNumber + sweep.active[i].winding;
			i++;
			continue;
		}
		if (isIn(sweep.rule, windingNumber)) {
			i++;
			continue;
		}
		let target: int32 = NO_ID;
		let w: int32 = windingNumber;
		for (let idx: int32 = i - 1; idx >= 1; idx--) {
			w = w - sweep.active[idx].winding;
			if (isIn(sweep.rule, w)) {
				target = idx;
				break;
			}
		}
		if (target != NO_ID) {
			const merge: ActiveEdge = sweep.active[i];
			for (let k: int32 = i; k > target; k--) { sweep.active[k] = sweep.active[k - 1]; }
			sweep.active[target] = merge;
			i++;
			continue;
		}
		w = windingNumber;
		for (let idx: int32 = i + 1; idx < count; idx++) {
			w = w + sweep.active[idx].winding;
			if (isIn(sweep.rule, w)) {
				target = idx;
				break;
			}
		}
		if (target != NO_ID) {
			const merge: ActiveEdge = sweep.active[i];
			for (let k: int32 = i; k < target; k++) { sweep.active[k] = sweep.active[k + 1]; }
			sweep.active[target] = merge;
		} else {
			i++;
		}
	}
}

export function recoverFromError(this sweep: FillTessellator): void {
	sweep.sortActiveEdges();
	const len: int32 = sweep.active.length as int32;
	if (len > 1 && sweep.active[len - 1].isMerge) {
		const last: ActiveEdge = sweep.active[len - 1];
		sweep.active[len - 1] = sweep.active[len - 2];
		sweep.active[len - 2] = last;
	}
	let winding: WindingState = WINDING_START;
	for (const edge of sweep.active) {
		if (edge.isMerge) {
			winding.spanIndex = winding.spanIndex + 1;
		} else {
			winding.update(sweep.rule, edge.winding);
		}
		if (winding.spanIndex >= (sweep.spans.length as int32)) {
			sweep.beginSpan(winding.spanIndex, edge.from, edge.fromId);
		}
	}
	while ((sweep.spans.length as int32) > winding.spanIndex + 1) {
		const last: int32 = (sweep.spans.length as int32) - 1;
		sweep.span(last).tess.flush(sweep.triangles);
		sweep.spans.pop();
		sweep.live.pop();
	}
}
