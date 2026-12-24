import { Vec2, Transform2D, inverse2d, trs2d } from "../types";
import { DrawKind } from "./records";
import { NO_NODE_2D, View2D, Scene2D } from "./store";
import { NodeRef, liveRow } from "./nodeRef";
import { ownScroll } from "./mask";
import { stop } from "../stop";

// h2d.Interactive.shape: hitTest answers by this polygon (non-zero winding), in the node's own
// units, instead of by its rectangle; no points gives the rectangle back.
export function setHitShape(this n: NodeRef, points: Readonly<Span<Vec2>>): NodeRef {
	const i: int32 = n.liveRow("setHitShape");
	if (n.scene.kinds[i] === DrawKind.Mask || points.length == 1 || points.length == 2) {
		stop(`setHitShape on node ${i} takes no points or at least 3, not ` +
			`${points.length}, and no Mask, which is hit by its rect and setMaskRadii`);
	}
	if (points.length == 0) {
		n.scene.hitShapes.delete(i);
		return n;
	}
	const kept: Vec2[] = [];
	for (const p of points) { kept.push(p); }
	n.scene.hitShapes.set(i, kept);
	return n;
}

function scrolledLocal(this s: Scene2D, i: int32): Transform2D {
	const by: Vec2 = s.ownScroll(i);
	if (by.x == 0.0 && by.y == 0.0) { return s.localMatrices[i]; }
	return s.localMatrices[i] * trs2d(-by.x, -by.y, 0.0, 1.0, 1.0);
}

function absoluteMatrix(this s: Scene2D, i: int32): Transform2D {
	let m: Transform2D = s.scrolledLocal(i);
	let top: int32 = i;
	while (s.parents[top] != NO_NODE_2D) {
		top = s.parents[top];
		m = s.scrolledLocal(top) * m;
	}
	if (top != s.root) { return m; }
	const v: View2D = s.view;
	const view: Transform2D = { ...v.viewMat, tx: v.viewShift.x, ty: v.viewShift.y };
	return view * m;
}

export function localToGlobal(this n: NodeRef, p: Vec2): Vec2 {
	return p * n.scene.absoluteMatrix(n.liveRow("localToGlobal"));
}

export function globalToLocal(this n: NodeRef, p: Vec2): Vec2 {
	return p * inverse2d(n.scene.absoluteMatrix(n.liveRow("globalToLocal")));
}
