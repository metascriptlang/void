import { Scene2D, View2D, NodeRef, NodeId2D } from "../node";
import { viewTransform } from "../render/hit";
import { Transform2D, Bounds2D, ScaleMode, Vec2, inverse2d } from "../types";
import { create } from "./lifetime";

// h2d `new Camera(scene)`: a view over the same tree, drawn after every view made before it in
// the scene's one pass. It draws every layer over the whole window, clipped to its viewport.
export function addView(this s: Scene2D): View2D {
	s.requireOpen("addView");
	if (s.view.context.prepared) {
		console.log("void2d: addView between prepare and drawScreen");
		unreachable;
	}
	const v: View2D = View2D.create(false);
	s.views.push(v);
	return v;
}

export function setViewport(
	this v: View2D, x: float32, y: float32, w: float32, h: float32,
): View2D {
	if (!(x >= 0.0 && y >= 0.0 && w > 0.0 && h > 0.0 && x + w <= 1.0 && y + h <= 1.0)) {
		console.log(`void2d: setViewport(${x}, ${y}, ${w}, ${h}) is not a part of the window; ` +
			"each is a fraction of it, from 0 to 1");
		unreachable;
	}
	v.viewX = x;
	v.viewY = y;
	v.viewW = w;
	v.viewH = h;
	v.viewInit = false;
	return v;
}

// h2d's opt-out: a view that does not clip draws past its viewport, as an h2d Camera does by
// default.
export function setClipViewport(this v: View2D, clip: boolean): View2D {
	v.clipViewport = clip;
	v.viewInit = false;
	return v;
}

export function setScaleMode(
	this v: View2D,
	mode: ScaleMode,
	designW: float32,
	designH: float32,
): View2D {
	if (v.primary) {
		console.log("void2d: setScaleMode on a scene's primary view; Scene2D.setScaleMode sets it");
		unreachable;
	}
	v.scaleMode = mode;
	v.designW = designW;
	v.designH = designH;
	return v;
}

export function setScaleMode(
	this s: Scene2D,
	mode: ScaleMode,
	designW: float32,
	designH: float32,
): void {
	s.requireOpen("setScaleMode");
	s.scaleMode = mode;
	s.designW = designW;
	s.designH = designH;
}

// The children of the scene root the view draws, h2d's layers. Each is checked here; a layer
// later freed or moved under another node is no longer one, and the view stops drawing it.
export function setLayers(this v: View2D, layers: NodeRef[]): View2D {
	if ((layers.length as int32) == 0) {
		console.log("void2d: setLayers with no layer; showAllLayers draws every one");
		unreachable;
	}
	let ids: Vec<NodeId2D> = [];
	for (const n of layers) {
		const i: int32 = n.liveRow("setLayers");
		const s: Scene2D = n.scene;
		if (!s.holdsView(v)) {
			console.log(`void2d: setLayers with node ${i} of a scene the view does not belong to`);
			unreachable;
		}
		if (s.parents[i] != s.root) {
			console.log(`void2d: setLayers on node ${i}, which is not a child of the scene root`);
			unreachable;
		}
		ids.push(n.id);
	}
	v.layers = ids;
	v.viewInit = false;
	return v;
}

export function showAllLayers(this v: View2D): View2D {
	v.layers = [];
	v.viewInit = false;
	return v;
}

// The topmost view whose last recorded viewport holds the point: the one that takes input there
// (h2d `interactiveCamera`). Null when none does, or before the first frame.
export function viewAt(this s: Scene2D, p: Vec2): View2D | null {
	s.requireOpen("viewAt");
	for (let k: int32 = (s.views.length as int32) - 1; k >= 0; k--) {
		if (holdsPoint(s.views[k], p)) { return s.views[k]; }
	}
	return holdsPoint(s.view, p) ? s.view : null;
}

function holdsPoint(v: View2D, p: Vec2): boolean {
	const r: Bounds2D = v.viewport;
	return v.context.painted && p.x >= r.xMin && p.x < r.xMax && p.y >= r.yMin && p.y < r.yMax;
}

// Scene coordinates are those the root's local matrix maps into, before any view; a view maps
// them to the window (h2d `Camera.cameraToScreen` / `screenToCamera`).
export function screenToScene(this v: View2D, p: Vec2): Vec2 {
	const m: Transform2D = v.viewTransform();
	if (m.a * m.d - m.b * m.c == 0.0) {
		console.log("void2d: screenToScene through a view that scales to nothing");
		unreachable;
	}
	return p * inverse2d(m);
}

export function sceneToScreen(this v: View2D, p: Vec2): Vec2 {
	return p * v.viewTransform();
}
