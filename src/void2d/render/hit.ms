import { refinePicture } from "../picture";
import { Scene2D, View2D, NodeRef, DrawKind, NO_NODE_2D } from "../node";
import { Vec2, Transform2D, Bounds2D, vec2, inverse2d } from "../types";
import { roundedRectDistance } from "../sdf";
import { NO_BOX_STYLE, CornerRadii, boxStyles } from "../boxStyle";
import { unproject } from "../homography";
import { localBounds } from "./extents";
import { shapeIfChanged, meshBounds } from "./sync";
import { stop } from "../stop";

function hitLocal(s: Scene2D, i: int32, ref p: Vec2, view: Transform2D): boolean {
	if (!s.orders[i].visible) { return false; }
	const up: int32 = s.parents[i];
	if (up != NO_NODE_2D) {
		if (!hitLocal(s, up, p, view)) { return false; }
	} else if (i == s.root) {
		if (view.a * view.d - view.b * view.c == 0.0) { return false; }
		p = p * inverse2d(view);
	}
	const m: Transform2D = s.localMatrices[i];
	if (m.a * m.d - m.b * m.c == 0.0) { return false; }
	p = p * inverse2d(m);
	if (s.projected(i) && !s.projections[i].unproject(p)) { return false; }
	if (s.kinds[i] === DrawKind.Mask) {
		if (s.contents[i].w <= 0.0 || s.contents[i].h <= 0.0 ||
			p.x < 0.0 || p.x > s.contents[i].w || p.y < 0.0 || p.y > s.contents[i].h) {
			return false;
		}
		if (s.maskRounded(i) && !insideCorners(
			p, s.contents[i].w, s.contents[i].h, s.scrolls[s.payloads[i]].radii)) {
			return false;
		}
		const by: Vec2 = s.ownScroll(i);
		p = vec2(p.x + by.x, p.y + by.y);
	}
	return true;
}

function insideCorners(p: Vec2, w: float32, h: float32, r: CornerRadii): boolean {
	const x: float32 = p.x - w * 0.5;
	const y: float32 = p.y - h * 0.5;
	const radius: float32 = x < 0.0
		? (y < 0.0 ? r.topLeft : r.bottomLeft) : (y < 0.0 ? r.topRight : r.bottomRight);
	return roundedRectDistance(x, y, w * 0.5, h * 0.5, radius) <= 0.0;
}

// h2d.col.Polygon.contains (h2d/col/Polygon.hx:239-251).
function insideShape(points: Vec2[], p: Vec2): boolean {
	let winding: int32 = 0;
	let a: Vec2 = points[points.length - 1];
	for (const b of points) {
		const side: float32 = (a.x - b.x) * (p.y - b.y) - (a.y - b.y) * (p.x - b.x);
		if (b.y <= p.y) {
			if (a.y > p.y && side > 0.0) { winding = winding + 1; }
		} else if (a.y <= p.y && side < 0.0) {
			winding = winding - 1;
		}
		a = b;
	}
	return winding != 0;
}

export function viewTransform(this v: View2D): Transform2D {
	return { ...v.viewMat, tx: v.viewShift.x, ty: v.viewShift.y };
}

export function hitTest(this n: NodeRef, p: Vec2): boolean {
	return hitThrough(n, n.scene.view, p, "hitTest");
}

// hitTest of a point on the screen through one view of the scene, the one `viewAt` names under it
// (h2d `interactiveCamera`); hitTest itself goes through the primary view.
export function hitTestIn(this n: NodeRef, v: View2D, p: Vec2): boolean {
	if (!n.scene.holdsView(v)) {
		stop(`hitTestIn on node ${n.id.index} through a view of another scene`);
	}
	return hitThrough(n, v, p, "hitTestIn");
}

function hitThrough(n: NodeRef, v: View2D, p: Vec2, call: string): boolean {
	const s: Scene2D = n.scene;
	const i: int32 = n.liveRow(call);
	let local: Vec2 = p;
	if (!hitLocal(s, i, local, v.viewTransform())) { return false; }
	if (s.kinds[i] === DrawKind.Mask) { return true; }
	const shape = s.hitShapes.get(i);
	if (shape !== undefined) { return insideShape(shape, local); }
	if (s.kinds[i] === DrawKind.Label) { shapeIfChanged(s, i); }
	if (s.kinds[i] === DrawKind.Graphics) { refinePicture(s, i); meshBounds(s, i); }
	const lb: Bounds2D = localBounds(s, i, true);
	const inside: boolean = lb.xMax > lb.xMin && lb.yMax > lb.yMin &&
		local.x >= lb.xMin && local.x <= lb.xMax && local.y >= lb.yMin && local.y <= lb.yMax;
	if (!inside || s.kinds[i] !== DrawKind.Rect || s.payloads[i] == NO_BOX_STYLE) { return inside; }
	return insideCorners(vec2(local.x - lb.xMin, local.y - lb.yMin), lb.xMax - lb.xMin,
		lb.yMax - lb.yMin, boxStyles[s.payloads[i]].radii);
}
