import { Transform2D, identity2d, trs2d } from "../types";
import { Homography2D } from "../homography";
import { sinf, cosf } from "../../math/mat4";
when (voidProfiler) {
	import { profilerInvalidated } from "../frameMarks";
}
import { DrawKind, Changed, Local2D } from "./records";
import { NO_NODE_2D, NodeId2D, Scene2D } from "./store";

// msc emits the copy of a NodeRef into this module's C file, and --release links without LTO: the
// setters an animation runs each frame stay here, where clang can inline the handle they return.
export struct NodeRef {
	scene: Scene2D;
	id: NodeId2D;
}

export function refOf(this s: Scene2D, i: int32): NodeRef {
	return { scene: s, id: { index: i, generation: s.generations[i] } };
}

export function isLive(this n: NodeRef): boolean {
	if (n.scene.closed) { return false; }
	const i: int32 = n.id.index;
	if (i < 0 || i >= (n.scene.generations.length as int32)) { return false; }
	return n.scene.generations[i] == n.id.generation;
}

export function liveRow(this n: NodeRef, call: string): int32 {
	if (n.isLive()) { return n.id.index; }
	if (n.scene.closed) {
		console.log(`void2d: ${call} on node ${n.id.index} of a closed scene`);
		unreachable;
	}
	const i: int32 = n.id.index;
	const rows: int32 = n.scene.generations.length as int32;
	const now: int32 = i >= 0 && i < rows ? n.scene.generations[i] : 0;
	console.log(
		`void2d: ${call} on stale node ${i}: the handle has generation ${n.id.generation}, ` +
		`the row ${now}`,
	);
	unreachable;
	return i;
}

export function requireKind(
	n: NodeRef, i: int32, kind: DrawKind, call: string, what: string,
): void {
	const actual: DrawKind = n.scene.kinds[i];
	if (actual === kind) { return; }
	console.log(
		`void2d: ${call} asked of a ${actual.toString()} node; ` +
		`only a ${kind.toString()} has ${what}`,
	);
	unreachable;
}

export function kind(this n: NodeRef): DrawKind { return n.scene.kinds[n.liveRow("kind")]; }

// Whether a change to row i can alter the picture: it is under the root with every row up to there
// visible. A row's own visibility counts while it is hidden, and a hidden mask's subtree draws
// through the node it masks.
function reachesPicture(this s: Scene2D, i: int32, what: Changed): boolean {
	let row: int32 = i;
	while (row != s.root) {
		if (s.maskSources[row]) { return true; }
		if (!s.orders[row].visible && (row != i || what !== Changed.Order)) { return false; }
		row = s.parents[row];
		if (row == NO_NODE_2D) { return false; }
	}
	return s.orders[row].visible || what === Changed.Order;
}

export function markChanged(this s: Scene2D, i: int32, what: Changed): void {
	const bits: BitSet<Changed> = s.changed[i];
	if (bits.has(what)) { return; }
	s.changed[i] = bits.incl(what);
	if (!s.frameOwed) { s.frameOwed = s.reachesPicture(i, what); }
	if (bits.isEmpty()) {
		s.dirty.push(i);
		when (voidProfiler) {
			if (s.frameOwed) { profilerInvalidated(); }
		}
	}
}

function localMatrix(l: Local2D): Transform2D {
	return trs2d(l.x, l.y, l.rotation, l.scaleX, l.scaleY) *
		trs2d(-l.pivotX, -l.pivotY, 0.0, 1.0, 1.0);
}

// A projection with no perspective row and w above zero is an affine map, so it joins the local
// matrix and the node draws as any other; the rest draw through a target (render.ms drawProjected).
export function planar(m: Homography2D): boolean {
	return m.g == 0.0 && m.h == 0.0 && m.i > 0.0;
}

export function projected(this s: Scene2D, i: int32): boolean {
	return !planar(s.projections[i]);
}

function planeMatrix(m: Homography2D): Transform2D {
	if (!planar(m)) { return identity2d(); }
	return {
		a: m.a / m.i, b: m.b / m.i, c: m.c / m.i, d: m.d / m.i, tx: m.tx / m.i, ty: m.ty / m.i,
	};
}

export function local(this n: NodeRef): Local2D { return n.scene.locals[n.liveRow("local")]; }

function putLocal(this s: Scene2D, i: int32, l: Local2D): void {
	if (s.locals[i] == l) { return; }
	s.locals[i] = l;
	s.localMatrices[i] = localMatrix(l) * planeMatrix(s.projections[i]);
	s.markChanged(i, Changed.Local);
}

// A projection draws its subtree through a target as a filter chain does, so a change to it is a
// Filter change as well as a Local one.
export function putProjection(this s: Scene2D, i: int32, m: Homography2D): void {
	if (s.projections[i] == m) { return; }
	s.projections[i] = m;
	s.localMatrices[i] = localMatrix(s.locals[i]) * planeMatrix(m);
	s.markChanged(i, Changed.Local);
	s.markChanged(i, Changed.Filter);
}

export function setLocal(this n: NodeRef, l: Local2D): NodeRef {
	n.scene.putLocal(n.liveRow("setLocal"), l);
	return n;
}

export function setX(this n: NodeRef, x: float32): NodeRef {
	const i: int32 = n.liveRow("setX");
	n.scene.putLocal(i, { ...n.scene.locals[i], x: x });
	return n;
}

export function setY(this n: NodeRef, y: float32): NodeRef {
	const i: int32 = n.liveRow("setY");
	n.scene.putLocal(i, { ...n.scene.locals[i], y: y });
	return n;
}

export function setPosition(this n: NodeRef, x: float32, y: float32): NodeRef {
	const i: int32 = n.liveRow("setPosition");
	n.scene.putLocal(i, { ...n.scene.locals[i], x: x, y: y });
	return n;
}

export function at(this n: NodeRef, x: float32, y: float32): NodeRef {
	const i: int32 = n.liveRow("at");
	n.scene.putLocal(i, { ...n.scene.locals[i], x: x, y: y });
	return n;
}

export function move(this n: NodeRef, dx: float32, dy: float32): NodeRef {
	const i: int32 = n.liveRow("move");
	const l: Local2D = n.scene.locals[i];
	const co: float32 = cosf(l.rotation);
	const si: float32 = sinf(l.rotation);
	n.scene.putLocal(i, { ...l, x: l.x + dx * co - dy * si, y: l.y + dx * si + dy * co });
	return n;
}

export function setRotation(this n: NodeRef, rotation: float32): NodeRef {
	const i: int32 = n.liveRow("setRotation");
	n.scene.putLocal(i, { ...n.scene.locals[i], rotation: rotation });
	return n;
}

export function rotate(this n: NodeRef, v: float32): NodeRef {
	const i: int32 = n.liveRow("rotate");
	const l: Local2D = n.scene.locals[i];
	n.scene.putLocal(i, { ...l, rotation: l.rotation + v });
	return n;
}

export function setScale(this n: NodeRef, v: float32): NodeRef {
	const i: int32 = n.liveRow("setScale");
	n.scene.putLocal(i, { ...n.scene.locals[i], scaleX: v, scaleY: v });
	return n;
}

export function scale(this n: NodeRef, v: float32): NodeRef {
	const i: int32 = n.liveRow("scale");
	const l: Local2D = n.scene.locals[i];
	n.scene.putLocal(i, { ...l, scaleX: l.scaleX * v, scaleY: l.scaleY * v });
	return n;
}

export function setScaleX(this n: NodeRef, v: float32): NodeRef {
	const i: int32 = n.liveRow("setScaleX");
	n.scene.putLocal(i, { ...n.scene.locals[i], scaleX: v });
	return n;
}

export function setScaleY(this n: NodeRef, v: float32): NodeRef {
	const i: int32 = n.liveRow("setScaleY");
	n.scene.putLocal(i, { ...n.scene.locals[i], scaleY: v });
	return n;
}

export function setPivot(this n: NodeRef, x: float32, y: float32): NodeRef {
	const i: int32 = n.liveRow("setPivot");
	n.scene.putLocal(i, { ...n.scene.locals[i], pivotX: x, pivotY: y });
	return n;
}
