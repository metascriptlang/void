import { Scene2D, NodeRef, DrawKind, NO_NODE_2D } from "../node";
import { Homography2D, clippedBounds, homographyOf } from "../homography";
import { Vec2, Transform2D, Bounds2D, vec2, trs2d, inverse2d, emptyBounds } from "../types";
import { paddedBounds } from "../filterPlan";
import { fmin4, fmax4 } from "./corners";
import { localBounds, boxRenderBounds } from "./extents";
import { scopeShift } from "./scopes";

// The world a query sees: composed from the live locals as syncOrder composes them, so a bounds
// query before a frame answers as Heaps' getBounds does after its syncPos (h2d/Object.hx:146,
// 631 at 25f9a88f). It leaves s.worlds alone: descend reads a world that differs from the cached
// one as a move to repaint.
function liveWorld(s: Scene2D, i: int32): Transform2D {
	const up: int32 = s.parents[i];
	if (up != NO_NODE_2D) { return s.childWorldOf(up, liveWorld(s, up)) * s.localMatrices[i]; }
	if (i == s.root) { return s.view.viewMat * s.localMatrices[i]; }
	return s.localMatrices[i];
}

function childWorldFor(
	s: Scene2D, i: int32, child: int32, world: Transform2D, query: boolean,
): Transform2D {
	if (!query) { return s.worlds[child]; }
	return s.childWorldOf(i, world) * s.localMatrices[child];
}

export function planeRow(s: Scene2D, i: int32, ref out: Bounds2D): void {
	planeBounds(s, i, out, vec2(0.0, 0.0), false, false, s.worlds[i]);
}

// What a node with a 3D transform maps its world plane through: its world, its projection in its
// local points, and back, so the subtree drawn in world space lands where world * projection puts
// it.
export function worldProjection(s: Scene2D, i: int32, world: Transform2D): Homography2D {
	return homographyOf(world) * s.projections[i] * homographyOf(inverse2d(world));
}

export function invertible(m: Transform2D): boolean {
	return m.a * m.d - m.b * m.c != 0.0;
}

export function shiftedBounds(
	s: Scene2D, i: int32, ref out: Bounds2D, shift: Vec2, scoped: boolean, query: boolean,
	world: Transform2D,
): void {
	const sizesTarget: boolean = !scoped && !query;
	const filtered: boolean = sizesTarget && s.filters[i].steps.length > 0;
	if (!s.projected(i) && !filtered) {
		planeBounds(s, i, out, shift, scoped, query, world);
		return;
	}
	if (s.projected(i) && !invertible(world)) { return; }
	let plane: Bounds2D = emptyBounds();
	planeBounds(s, i, plane, vec2(0.0, 0.0), scoped, query, world);
	if (plane.xMax <= plane.xMin || plane.yMax <= plane.yMin) { return; }
	if (filtered) { plane = paddedBounds(plane, s.filters[i]); }
	let seen: Bounds2D = plane;
	if (s.projected(i)) {
		seen = emptyBounds();
		clippedBounds(worldProjection(s, i, world), plane, seen);
		if (seen.xMax < seen.xMin || seen.yMax < seen.yMin) { return; }
	}
	if (seen.xMin + shift.x < out.xMin) { out.xMin = seen.xMin + shift.x; }
	if (seen.yMin + shift.y < out.yMin) { out.yMin = seen.yMin + shift.y; }
	if (seen.xMax + shift.x > out.xMax) { out.xMax = seen.xMax + shift.x; }
	if (seen.yMax + shift.y > out.yMax) { out.yMax = seen.yMax + shift.y; }
}

function planeBounds(
	s: Scene2D, i: int32, ref out: Bounds2D, shift: Vec2, scoped: boolean, query: boolean,
	world: Transform2D,
): void {
	const lb = localBounds(s, i, query);
	if (scoped && s.kinds[i] === DrawKind.Mask) {
		maskedBounds(s, i, out, shift, lb, world, query);
		return;
	}
	const vb = boxRenderBounds(s, i, world, lb);
	if (vb.xMax > vb.xMin && vb.yMax > vb.yMin) {
		const btl = vec2(vb.xMin, vb.yMin) * world;
		const btr = vec2(vb.xMax, vb.yMin) * world;
		const bbr = vec2(vb.xMax, vb.yMax) * world;
		const bbl = vec2(vb.xMin, vb.yMax) * world;
		const bxMin: float32 = fmin4(btl.x, btr.x, bbr.x, bbl.x) + shift.x;
		const byMin: float32 = fmin4(btl.y, btr.y, bbr.y, bbl.y) + shift.y;
		const bxMax: float32 = fmax4(btl.x, btr.x, bbr.x, bbl.x) + shift.x;
		const byMax: float32 = fmax4(btl.y, btr.y, bbr.y, bbl.y) + shift.y;
		if (bxMin < out.xMin) { out.xMin = bxMin; }
		if (byMin < out.yMin) { out.yMin = byMin; }
		if (bxMax > out.xMax) { out.xMax = bxMax; }
		if (byMax > out.yMax) { out.yMax = byMax; }
	}
	let inner: Vec2 = shift;
	if (scoped && s.scrollScope(i)) {
		const by: Vec2 = scopeShift(s, i, world);
		inner = vec2(shift.x + by.x, shift.y + by.y);
	}
	for (let k: int32 = 0; k < (s.children[i].length as int32); k++) {
		const child: int32 = s.children[i][k];
		if (s.orders[child].visible) {
			const childWorld: Transform2D = childWorldFor(s, i, child, world, query);
			shiftedBounds(s, child, out, inner, scoped, query, childWorld);
		}
	}
}

function maskedBounds(
	s: Scene2D, i: int32, ref out: Bounds2D, shift: Vec2, lb: Bounds2D, world: Transform2D,
	query: boolean,
): void {
	let inner: Vec2 = shift;
	if (s.scrollScope(i)) {
		const by: Vec2 = scopeShift(s, i, world);
		inner = vec2(shift.x + by.x, shift.y + by.y);
	}
	let content: Bounds2D = emptyBounds();
	for (let k: int32 = 0; k < (s.children[i].length as int32); k++) {
		const child: int32 = s.children[i][k];
		if (s.orders[child].visible) {
			const childWorld: Transform2D = childWorldFor(s, i, child, world, query);
			shiftedBounds(s, child, content, inner, true, query, childWorld);
		}
	}
	const mtl = vec2(lb.xMin, lb.yMin) * world;
	const mtr = vec2(lb.xMax, lb.yMin) * world;
	const mbr = vec2(lb.xMax, lb.yMax) * world;
	const mbl = vec2(lb.xMin, lb.yMax) * world;
	const xMin: float32 = fmin4(mtl.x, mtr.x, mbr.x, mbl.x) + shift.x;
	const yMin: float32 = fmin4(mtl.y, mtr.y, mbr.y, mbl.y) + shift.y;
	const xMax: float32 = fmax4(mtl.x, mtr.x, mbr.x, mbl.x) + shift.x;
	const yMax: float32 = fmax4(mtl.y, mtr.y, mbr.y, mbl.y) + shift.y;
	if (content.xMin < xMin) { content.xMin = xMin; }
	if (content.yMin < yMin) { content.yMin = yMin; }
	if (content.xMax > xMax) { content.xMax = xMax; }
	if (content.yMax > yMax) { content.yMax = yMax; }
	if (content.xMax <= content.xMin || content.yMax <= content.yMin) { return; }
	if (content.xMin < out.xMin) { out.xMin = content.xMin; }
	if (content.yMin < out.yMin) { out.yMin = content.yMin; }
	if (content.xMax > out.xMax) { out.xMax = content.xMax; }
	if (content.yMax > out.yMax) { out.yMax = content.yMax; }
}

// Up from the node in the order the frame composes it: a scroll scope shifts what it holds, and a
// node with a 3D transform maps its plane, holding those shifts, through its homography.
export function getBounds(this n: NodeRef, ref out: Bounds2D): void {
	const s: Scene2D = n.scene;
	const i: int32 = n.liveRow("getBounds");
	out = emptyBounds();
	const world: Transform2D = liveWorld(s, i);
	shiftedBounds(s, i, out, vec2(0.0, 0.0), true, true, world);
	if (out.xMax <= out.xMin || out.yMax <= out.yMin) {
		const origin: Vec2 = vec2(0.0, 0.0) * ownWorld(s, i, world);
		out = { xMin: origin.x, yMin: origin.y, xMax: origin.x, yMax: origin.y };
	}
	let top: int32 = i;
	let up: int32 = s.parents[i];
	while (up != NO_NODE_2D) {
		if (s.scrollScope(up)) { out = shiftedBy(out, scopeShift(s, up, liveWorld(s, up))); }
		if (s.projected(up)) {
			const upWorld: Transform2D = liveWorld(s, up);
			if (!invertible(upWorld)) { out = emptyBounds(); return; }
			let seen: Bounds2D = emptyBounds();
			clippedBounds(worldProjection(s, up, upWorld), out, seen);
			out = seen;
			if (out.xMax < out.xMin) { return; }
		}
		top = up;
		up = s.parents[up];
	}
	if (top == s.root) { out = shiftedBy(out, s.view.viewShift); }
}

function shiftedBy(b: Bounds2D, by: Vec2): Bounds2D {
	return { xMin: b.xMin + by.x, yMin: b.yMin + by.y, xMax: b.xMax + by.x, yMax: b.yMax + by.y };
}

function ownWorld(s: Scene2D, i: int32, world: Transform2D): Transform2D {
	const by: Vec2 = s.ownScroll(i);
	if (by.x == 0.0 && by.y == 0.0) { return world; }
	return world * trs2d(-by.x, -by.y, 0.0, 1.0, 1.0);
}
