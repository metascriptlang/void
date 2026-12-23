import { Vec2 } from "../types";
import { fabs, samePoint } from "./geometry";
import { Side } from "./monotone";
import {
	WindingState, WINDING_START, update, ActiveEdge, minX, maxX, solveX, ActiveEdgeScan,
} from "./activeEdge";
import { SweepFault, FillTessellator } from "./state";

export function scanActiveEdges(this sweep: FillTessellator): Result<void, SweepFault> {
	const scan: ActiveEdgeScan = sweep.scan;
	scan.reset();
	const position: Vec2 = sweep.currentPosition;
	const currentX: float32 = position.x;
	const count: int32 = sweep.active.length as int32;
	let connectingEdges: boolean = false;
	let idx: int32 = 0;
	let winding: WindingState = WINDING_START;
	let previousWasMerge: boolean = false;
	while (idx < count) {
		const edge: ActiveEdge = sweep.active[idx];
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
			if (fabs(ex - currentX) <= sweep.tolerance) {
				connectingEdges = true;
				before = false;
			} else {
				before = !(ex > currentX);
			}
		}
		if (!before) { break; }
		winding.update(sweep.rule, edge.winding);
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
			const edge: ActiveEdge = sweep.active[idx];
			if (edge.isMerge) {
				if (!winding.isIn) { return Result.err(SweepFault.MergeVertexOutside); }
				scan.spansToEnd.push(winding.spanIndex);
				winding.spanIndex = winding.spanIndex + 1;
				idx++;
				firstConnectingEdge = false;
				continue;
			}
			const connects: boolean = try sweep.isEdgeConnecting(edge, idx);
			if (!connects) { break; }
			if (!firstConnectingEdge && winding.isIn) { scan.spansToEnd.push(winding.spanIndex); }
			winding.update(sweep.rule, edge.winding);
			if (winding.isIn && winding.spanIndex >= (sweep.spans.length as int32)) {
				return Result.err(SweepFault.InsufficientNumberOfSpans);
			}
			idx++;
			firstConnectingEdge = false;
		}
		const inAfterVertex: boolean = winding.isIn;
		if (
			inBeforeVertex && inAfterVertex && (sweep.edgesBelow.length as int32) == 0 &&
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
	return sweep.checkRemainingEdges(idx, currentX);
}

function checkRemainingEdges(
	this sweep: FillTessellator, from: int32, currentX: float32,
): Result<void, SweepFault> {
	for (let i: int32 = from; i < (sweep.active.length as int32); i++) {
		const edge: ActiveEdge = sweep.active[i];
		if (edge.isMerge) { continue; }
		const lowX: float32 = edge.minX();
		if (lowX > currentX) { continue; }
		if (edge.maxX() < currentX) { return Result.err(SweepFault.EdgeOrderLeftOfPoint); }
		if (samePoint(sweep.currentPosition, edge.to)) {
			return Result.err(SweepFault.EdgeOrderEndsAtPoint);
		}
		if (lowX < currentX && edge.solveX(sweep.currentPosition.y) < currentX) {
			return Result.err(SweepFault.EdgeOrderCrossesPoint);
		}
	}
	return Result.ok(null);
}

function isEdgeConnecting(
	this sweep: FillTessellator, edge: ActiveEdge, idx: int32,
): Result<boolean, SweepFault> {
	const currentX: float32 = sweep.currentPosition.x;
	const threshold: float32 = sweep.tolerance;
	const lowX: float32 = edge.minX();
	const highX: float32 = edge.maxX();
	if (highX + threshold < currentX || edge.to.y < sweep.currentPosition.y) {
		return Result.err(SweepFault.EdgeOrderAboveConnection);
	}
	if (lowX > currentX) { return Result.ok(false); }
	if (samePoint(sweep.currentPosition, edge.to)) { return Result.ok(true); }
	let ex: float32 = edge.to.x;
	if (edge.from.y != edge.to.y) {
		ex = edge.solveX(sweep.currentPosition.y);
	} else if (highX >= currentX && lowX <= currentX) {
		ex = currentX;
	}
	if (fabs(ex - currentX) <= threshold) {
		sweep.scan.edgesToSplit.push(idx);
		return Result.ok(true);
	}
	if (ex < currentX) { return Result.err(SweepFault.EdgeOrderBeforeConnection); }
	return Result.ok(false);
}
