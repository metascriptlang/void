import {
	Scene2D, View2D, NodeRef, NodeId2D, DrawKind, Changed, NO_NODE_2D, NO_SLOT,
} from "./node";
import {
	syncOrder, syncShown, drawOrder, spliceOrder, patchOrder, refreshScopes, snappedShift,
	closeContextTargets, viewTransform,
} from "./render";
import {
	openBracket,
	startContext,
	finishRecording,
	setSceneSmooth,
	paintIndex,
	endPatch,
	enterCamera,
	clipCamera,
} from "./draw";
import { DrawContext2D, NO_REPAINT, PaintState, useContext, retireContext } from "./displayList";
import { void2dReleaseList } from "./batcher";
when (voidProfiler) {
	import { profilerPolledDirty } from "./frameMarks";
	import { profilerPrepare, profilerDraw } from "./profilerOverlay";
}
import { advanceBlink, blinkDueSeconds, cursorShown, labelTexts, NO_LABEL_TEXT } from "./labelText";
import {
	Color,
	Transform2D,
	Bounds2D,
	Camera,
	ScaleMode,
	Vec2,
	camera,
	emptyBounds,
	inverse2d,
	viewMatrix,
	identity2d,
	trs2d,
	vec2,
} from "./types";
import { fbWidth, fbHeight, dpiScale } from "../host/gpu";
import {
	PassState, passState, endPass, commit, contextGeneration,
} from "../gpu/door";
import { RenderTarget } from "../gpu/target";
import { textureRevision } from "../gpu/texture";
import { fontResolutionEpoch } from "./font";

export function create(this typeof View2D, primary: boolean): View2D {
	const context: DrawContext2D = DrawContext2D.create();
	return {
		context: context, spareContext: DrawContext2D.twin(context.id),
		viewMat: identity2d(), viewShift: vec2(0.0, 0.0), viewFold: 1.0, culledShift: vec2(0.0, 0.0),
		viewInit: false, primary: primary,
		cam: camera(), scaleMode: ScaleMode.Resize, designW: 0.0, designH: 0.0,
		layers: [], viewX: 0.0, viewY: 0.0, viewW: 1.0, viewH: 1.0, clipViewport: true,
		viewport: emptyBounds(), ownWorlds: false, worlds: [], moved: [], culls: [],
	};
}

export function create(this typeof Scene2D, clear: Color): Scene2D {
	const s: Scene2D = {
		closed: false,
		generations: [], free: [], retired: 0, kinds: [], payloads: [], changed: [], dirty: [], waiting: [],
		structureChanged: true, frameOwed: true, maskSources: [], locals: [], paints: [], contents: [], filters: [], projections: [], orders: [],
		layouts: [], parents: [], children: [], order: [], orderEnd: [], slots: [],
		orderBuilds: 0, localMatrices: [], worlds: [], bounds: [], alphas: [], moved: [],
		maskEnds: [], maskKinds: [], lanes: [], laneMarks: [], repaint: [], queued: [],
		propagated: [], dirtySlots: [], propagationVisits: 0, patchSerial: 0,
		retry: [], scanNeeded: false,
		patches: 0, splices: 0, repainted: NO_REPAINT, reused: 0,
		anims: [], freeAnims: [], colorMatrices: [], freeColorMatrices: [],
		shaderUses: [], shaderBlocks: [], freeShaderRows: [],
		meshes: [], freeMeshes: [], tileGroups: [], tileCells: [],
		tileEdits: [], freeTileGroups: [], retile: [], retiled: 0, scrolls: [], freeScrolls: [],
		hitShapes: new Map<int32, Vec2[]>(),
		stack: [], root: NO_NODE_2D, view: View2D.create(true), views: [],
		clear: clear, cam: camera(), scaleMode: ScaleMode.Resize, designW: 0.0, designH: 0.0,
		defaultSmooth: true, culls: [],
	};
	s.root = s.newRow(DrawKind.Group, NO_NODE_2D);
	return s;
}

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

export function setViewport(this v: View2D, x: float32, y: float32, w: float32, h: float32): View2D {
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

// h2d's opt-out: a view that does not clip draws past its viewport, as an h2d Camera does by default.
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

export function add(this s: Scene2D, c: NodeRef): NodeRef {
	s.requireOpen("add");
	return s.refOf(s.root).addChild(c);
}

export function close(this s: Scene2D): void {
	s.requireOpen("close");
	retireView(s.view);
	for (const v of s.views) { retireView(v); }
	s.closeRows();
}

function retireView(v: View2D): void {
	const id: int32 = v.context.id;
	closeContextTargets(id);
	void2dReleaseList(id);
	retireContext(id);
}

export function releaseGpu(this s: Scene2D): void {
	s.requireOpen("releaseGpu");
	releaseViewGpu(s.view);
	for (const v of s.views) { releaseViewGpu(v); }
}

function releaseViewGpu(v: View2D): void {
	const l: DrawContext2D = v.context;
	if (l.prepared) {
		console.log(`void2d: releaseGpu Scene2D context ${l.id} between prepare and drawScreen`);
		unreachable;
	}
	closeContextTargets(l.id);
	void2dReleaseList(l.id);
	l.painted = false;
}

export function isClosed(this s: Scene2D): boolean { return s.closed; }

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

export function tick(this s: Scene2D, dt: float32): void {
	s.requireOpen("tick");
	for (let i: int32 = 0; i < (s.kinds.length as int32); i++) {
		const payload: int32 = s.payloads[i];
		match (s.kinds[i]) {
			DrawKind.Anim => {
				const shown: int32 = s.anims[payload].frameIndex();
				s.advanceAnim(payload, dt);
				if (s.anims[payload].frameIndex() != shown) { s.markChanged(i, Changed.Content); }
			},
			DrawKind.Label => {
				if (payload != NO_LABEL_TEXT) {
					const shown: boolean = cursorShown(labelTexts[payload]);
					advanceBlink(payload, dt);
					if (cursorShown(labelTexts[payload]) != shown) { s.markChanged(i, Changed.Text); }
				}
			},
			_ => {},
		}
	}
}

// Seconds until tick next changes a pixel, the soonest caret flip or Anim frame; Infinity when
// none is due, so a host can sleep until then (Flutter blinks its caret on a timer, not frames).
export function nextChangeSeconds(this s: Scene2D): float32 {
	s.requireOpen("nextChangeSeconds");
	let soonest: float32 = Infinity as float32;
	for (let i: int32 = 0; i < (s.kinds.length as int32); i++) {
		const payload: int32 = s.payloads[i];
		let due: float32 = Infinity as float32;
		match (s.kinds[i]) {
			DrawKind.Anim => { due = s.anims[payload].animDueSeconds(); },
			DrawKind.Label => {
				if (payload != NO_LABEL_TEXT) { due = blinkDueSeconds(labelTexts[payload]); }
			},
			_ => {},
		}
		if (due < soonest) { soonest = due; }
	}
	return soonest;
}

function wholeSceneUnits(window: float32, design: float32, zoom: float64): float32 {
	const margin: float64 = ((window as float64) - (design as float64) * zoom) / (2.0 * zoom);
	return (Math.floor(margin) * zoom) as float32;
}

export function designFold(s: Scene2D, wf: float32, hf: float32): float32 {
	return modeFold(s.scaleMode, s.designW, s.designH, wf, hf);
}

function modeFold(
	mode: ScaleMode, designW: float32, designH: float32, wf: float32, hf: float32,
): float32 {
	if (designW <= 0.0 || designH <= 0.0) { return 1.0; }
	const across: float32 = wf / designW;
	const down: float32 = hf / designH;
	let fold: float32 = 1.0;
	match (mode) {
		ScaleMode.Resize => {},
		ScaleMode.Fixed => {},
		ScaleMode.Stretch => {
			if (across == down) { fold = across; }
		},
		ScaleMode.LetterBox => {
			fold = across < down ? across : down;
		},
		ScaleMode.Zoom => {
			fold = across > down ? across : down;
		},
		ScaleMode.AutoZoom => {
			const whole: int32 = (across < down ? across : down) as int32;
			if (whole > 0) { fold = whole as float32; }
		},
	}
	return fold;
}

export function sceneViewMatrix(s: Scene2D, wf: float32, hf: float32): Transform2D {
	return modeMatrix(s.cam, s.scaleMode, s.designW, s.designH, wf, hf);
}

function modeMatrix(
	cam: Camera, mode: ScaleMode, designW: float32, designH: float32, wf: float32, hf: float32,
): Transform2D {
	if (designW <= 0.0 || designH <= 0.0) {
		return cam.viewMatrix(wf, hf);
	}
	const dw: float32 = designW;
	const dh: float32 = designH;
	let scaleX: float32 = 1.0;
	let scaleY: float32 = 1.0;
	let offsetX: float32 = 0.0;
	let offsetY: float32 = 0.0;
	match (mode) {
		ScaleMode.Resize => {
			return cam.viewMatrix(wf, hf);
		},
		ScaleMode.Stretch => {
			scaleX = wf / dw;
			scaleY = hf / dh;
		},
		ScaleMode.LetterBox => {
			const r: float32 = wf / dw < hf / dh ? wf / dw : hf / dh;
			const across: float64 = (wf as float64) / (dw as float64);
			const down: float64 = (hf as float64) / (dh as float64);
			const zoom: float64 = across < down ? across : down;
			scaleX = r; scaleY = r;
			offsetX = wholeSceneUnits(wf, dw, zoom);
			offsetY = wholeSceneUnits(hf, dh, zoom);
		},
		ScaleMode.Fixed => {
			offsetX = wholeSceneUnits(wf, dw, 1.0);
			offsetY = wholeSceneUnits(hf, dh, 1.0);
		},
		ScaleMode.Zoom => {
			const r: float32 = wf / dw > hf / dh ? wf / dw : hf / dh;
			scaleX = r; scaleY = r;
			offsetX = (wf - dw * r) * 0.5;
			offsetY = (hf - dh * r) * 0.5;
		},
		ScaleMode.AutoZoom => {
			const ratio: float32 = wf / dw < hf / dh ? wf / dw : hf / dh;
			const ir: int32 = ratio as int32;
			let r: float32;
			if (ir > 0) { r = ir as float32; } else { r = 1.0; }
			scaleX = r; scaleY = r;
			offsetX = (wf - dw * r) * 0.5;
			offsetY = (hf - dh * r) * 0.5;
		},
	}
	return trs2d(offsetX, offsetY, 0.0, scaleX, scaleY) * cam.viewMatrix(dw, dh);
}

// The view's viewport in window units, its edges on whole device pixels; the whole window when
// it covers it, so a one-view scene computes exactly what it did before views.
function viewportOf(v: View2D, wf: float32, hf: float32, dpi: float32): Bounds2D {
	if (v.viewX == 0.0 && v.viewY == 0.0 && v.viewW == 1.0 && v.viewH == 1.0) {
		return { xMin: 0.0, yMin: 0.0, xMax: wf, yMax: hf };
	}
	return {
		xMin: snappedShift(v.viewX * wf, dpi), yMin: snappedShift(v.viewY * hf, dpi),
		xMax: snappedShift((v.viewX + v.viewW) * wf, dpi),
		yMax: snappedShift((v.viewY + v.viewH) * hf, dpi),
	};
}

// The camera and scale mode over the viewport's size, then moved to its corner (h2d adds
// `scene.width * viewX` to the camera's absX).
function cameraMatrix(s: Scene2D, v: View2D, vp: Bounds2D): Transform2D {
	const w: float32 = vp.xMax - vp.xMin;
	const h: float32 = vp.yMax - vp.yMin;
	const m: Transform2D = v.primary
		? sceneViewMatrix(s, w, h)
		: modeMatrix(v.cam, v.scaleMode, v.designW, v.designH, w, h);
	if (vp.xMin == 0.0 && vp.yMin == 0.0) { return m; }
	return { ...m, tx: m.tx + vp.xMin, ty: m.ty + vp.yMin };
}

function foldOf(s: Scene2D, v: View2D, vp: Bounds2D): float32 {
	const w: float32 = vp.xMax - vp.xMin;
	const h: float32 = vp.yMax - vp.yMin;
	return v.primary ? designFold(s, w, h) : modeFold(v.scaleMode, v.designW, v.designH, w, h);
}

function enterView(s: Scene2D, v: View2D, wf: float32, hf: float32): void {
	enterCamera(s.root, v.viewShift.x, v.viewShift.y);
	const r: Bounds2D = v.viewport;
	if (v.clipViewport && (r.xMin != 0.0 || r.yMin != 0.0 || r.xMax != wf || r.yMax != hf)) {
		clipCamera(r.xMin, r.yMin, r.xMax - r.xMin, r.yMax - r.yMin);
	}
}

export function present(this s: Scene2D): void {
	s.requireOpen("present");
	s.presentAt(dpiScale());
}

// h2d has no DPI concept — a Heaps scene is sized in framebuffer pixels. void2d needs one,
// because the pixel-exact text regime and the snapping rules are stated per device pixel.
// `present()` takes the host's ratio; `presentAt` takes an explicit one, which is how a
// golden scene pins DPI 1.25 or 1.5 on a box whose display reports 1.0 (docs/TESTING.md,
// "Determinism preconditions").
export function isDirty(this s: Scene2D): boolean {
	s.requireOpen("isDirty");
	const v: View2D = s.view;
	const l: DrawContext2D = v.context;
	if (!l.painted || s.frameOwed) { return true; }
	if (s.defaultSmooth != l.paintedSmooth || l.paintedGeneration != contextGeneration() ||
		l.paintedTextures != textureRevision() || l.paintedFonts != fontResolutionEpoch()) {
		when (voidProfiler) { profilerPolledDirty(); }
		return true;
	}
	let moved: boolean = viewMoved(s, v);
	for (const w of s.views) {
		if (viewMoved(s, w)) { moved = true; }
	}
	when (voidProfiler) {
		if (moved) { profilerPolledDirty(); }
	}
	return moved;
}

function viewMoved(s: Scene2D, v: View2D): boolean {
	const l: DrawContext2D = v.context;
	if (!l.painted || !v.viewInit) { return true; }
	const nv: Transform2D = cameraMatrix(s, v, viewportOf(v, l.paintedW, l.paintedH, l.paintedDpi));
	return linearPart(nv) != v.viewMat || shiftOf(nv, l.paintedDpi) != v.viewShift;
}

function linearPart(m: Transform2D): Transform2D {
	return { ...m, tx: 0.0, ty: 0.0 };
}

function shiftOf(m: Transform2D, dpi: float32): Vec2 {
	return vec2(snappedShift(m.tx, dpi), snappedShift(m.ty, dpi));
}

const DENSE_SCENE_ROWS: int32 = 1024;
const DENSE_DIRTY_PERCENT: int32 = 70;

const MOVED_ONLY: BitSet<Changed> = (0 as BitSet<Changed>).incl(Changed.Local);

// A sprite that only moved is rewritten in place by the patch (render.ms restampRow), which costs
// less than the record it replaces, so only the other dirty rows count toward a dense frame.
function mostlyDirty(s: Scene2D): boolean {
	const rows: int32 = s.order.length as int32;
	if (rows < DENSE_SCENE_ROWS) { return false; }
	let heavy: int32 = 0;
	for (let k: int32 = 0; k < (s.dirty.length as int32); k++) {
		const i: int32 = s.dirty[k];
		if (s.kinds[i] !== DrawKind.Sprite || s.changed[i] != MOVED_ONLY) { heavy = heavy + 1; }
	}
	return heavy * 100 >= rows * DENSE_DIRTY_PERCENT;
}

export function paint(this s: Scene2D, wf: float32, hf: float32, dpi: float32): void {
	s.requireOpen("paint");
	paintPrimary(s, wf, hf, dpi);
	if ((s.views.length as int32) == 0) { return; }
	for (const v of s.views) { recordView(s, v, wf, hf, dpi); }
	useContext(s.view.context);
}

function paintPrimary(s: Scene2D, wf: float32, hf: float32, dpi: float32): void {
	const v: View2D = s.view;
	if (v.cam != camera()) {
		console.log("void2d: the primary view's camera is Scene2D.cam; its View2D.cam is not read");
		unreachable;
	}
	s.retiled = 0;
	s.propagationVisits = 0;
	useContext(v.context);
	setSceneSmooth(s.defaultSmooth);
	openBracket(wf, hf, dpi);
	const vp: Bounds2D = viewportOf(v, wf, hf, dpi);
	const nv: Transform2D = cameraMatrix(s, v, vp);
	const linear: Transform2D = linearPart(nv);
	const viewChanged: boolean = !v.viewInit || linear != v.viewMat;
	if (viewChanged) {
		v.viewMat = linear;
		v.viewInit = true;
	}
	v.viewShift = shiftOf(nv, dpi);
	v.viewFold = foldOf(s, v, vp);
	v.viewport = vp;
	s.refreshOrder();
	s.parkOutside();
	const l: DrawContext2D = v.context;
	const kept: boolean = l.painted && !viewChanged && !mostlyDirty(s) &&
		l.paintedW == wf && l.paintedH == hf && l.paintedDpi == dpi &&
		l.paintedSmooth == s.defaultSmooth && l.paintedGeneration == contextGeneration() &&
		l.paintedTextures == textureRevision() && l.paintedFonts == fontResolutionEpoch();
	if (kept && s.patchOrder(wf, hf)) {
		endPatch(l.paintEnd);
		s.patches = s.patches + 1;
		s.repainted = s.repaint.length as int32;
		v.culledShift = v.viewShift;
		return;
	}
	if (kept) {
		const next: DrawContext2D = v.spareContext;
		useContext(next);
		next.frameDpi = dpi;
		next.fbW = wf;
		next.fbH = hf;
		next.targetsFlushed = false;
		next.frameLive = true;
		next.originX = 0.0;
		next.originY = 0.0;
		setSceneSmooth(s.defaultSmooth);
		startContext();
		enterView(s, v, wf, hf);
		s.spliceOrder(l, wf, hf);
		v.spareContext = l;
		v.context = next;
		s.splices = s.splices + 1;
		s.repainted = s.repaint.length as int32;
	} else {
		startContext();
		enterView(s, v, wf, hf);
		s.syncOrder(v.viewMat, viewChanged);
		s.drawOrder(wf, hf);
		s.repainted = NO_REPAINT;
	}
	v.culledShift = v.viewShift;
	finishPaint(s, v.context, wf, hf, dpi);
}

function finishPaint(s: Scene2D, done: DrawContext2D, wf: float32, hf: float32, dpi: float32): void {
	finishRecording();
	done.paintEnd = paintIndex();
	done.painted = true;
	done.paintedW = wf;
	done.paintedH = hf;
	done.paintedDpi = dpi;
	done.paintedSmooth = s.defaultSmooth;
	done.paintedGeneration = contextGeneration();
	done.paintedTextures = textureRevision();
	done.paintedFonts = fontResolutionEpoch();
}

// An added view records in full whenever the scene paints: its rows are culled, clipped and
// placed for it, so the primary's patch and splice bookkeeping, keyed by its own display list,
// says nothing about it. The rows it reads are the primary's worlds when the linear parts
// match, else its own, synced over its layers only.
function recordView(s: Scene2D, v: View2D, wf: float32, hf: float32, dpi: float32): void {
	const primary: View2D = s.view;
	useContext(v.context);
	setSceneSmooth(s.defaultSmooth);
	openBracket(wf, hf, dpi);
	const vp: Bounds2D = viewportOf(v, wf, hf, dpi);
	const nv: Transform2D = cameraMatrix(s, v, vp);
	const linear: Transform2D = linearPart(nv);
	const own: boolean = linear != primary.viewMat;
	const rows: int32 = s.kinds.length as int32;
	const grown: boolean = own && (v.worlds.length as int32) < rows;
	const viewChanged: boolean = !v.viewInit || linear != v.viewMat || (own && !v.ownWorlds) ||
		grown;
	v.viewMat = linear;
	v.viewInit = true;
	v.viewShift = shiftOf(nv, dpi);
	v.viewFold = foldOf(s, v, vp);
	v.viewport = vp;
	v.ownWorlds = own;
	while ((v.culls.length as int32) < rows) { v.culls.push(emptyBounds()); }
	while (own && (v.worlds.length as int32) < rows) {
		v.worlds.push(identity2d());
		v.moved.push(false);
	}
	parkView(s, v);
	s.view = v;
	const reused: int32 = s.reused;
	startContext();
	enterView(s, v, wf, hf);
	if (own) { s.syncShown(v.viewMat, viewChanged); }
	s.drawOrder(wf, hf);
	v.culledShift = v.viewShift;
	finishPaint(s, v.context, wf, hf, dpi);
	s.reused = reused;
	s.view = primary;
	parkView(s, v);
}

// Swaps the view's rows with the scene's: the scene's arrays always hold the recording view's.
function parkView(s: Scene2D, v: View2D): void {
	const culls: Vec<Bounds2D> = move s.culls;
	s.culls = move v.culls;
	v.culls = move culls;
	if (!v.ownWorlds) { return; }
	const worlds: Vec<Transform2D> = move s.worlds;
	s.worlds = move v.worlds;
	v.worlds = move worlds;
	const moved: Vec<boolean> = move s.moved;
	s.moved = move v.moved;
	v.moved = move moved;
}

export function prepare(this s: Scene2D, wf: float32, hf: float32, dpi: float32): void {
	s.requireOpen("prepare");
	if (s.view.context.prepared) {
		console.log(`void2d: prepare Scene2D context ${s.view.context.id} again before drawScreen`);
		unreachable;
	}
	if (passState() != PassState.None) {
		console.log("void2d: prepare Scene2D with a pass already open");
		unreachable;
	}
	s.paint(wf, hf, dpi);
	s.refreshScopes();
	s.view.context.prepare();
	for (const v of s.views) { v.context.prepare(); }
	s.clearChanges();
	s.retryRefused();
}

// The screen pass of a prepared scene, in place of beginScreenPassWith(s.clear.r, ...): opaque
// boxes over the whole frame that the scene opens with become its clear colour, so draw the scene
// in the pass this opens.
export function beginScreen(this s: Scene2D): void {
	s.requireOpen("beginScreen");
	s.view.context.beginScreen(s.clear, (s.views.length as int32) == 0);
}

export function drawScreen(this s: Scene2D): void {
	s.requireOpen("drawScreen");
	s.view.context.drawScreen();
	for (const v of s.views) { v.context.drawScreen(); }
}

function paintedOnScreen(s: Scene2D, i: int32): boolean {
	const l: DrawContext2D = s.view.context;
	return s.slots[i] != NO_SLOT && i < (l.paintStates.length as int32) &&
		l.paintStates[i] == PaintState.Painted;
}

export function paintedSlots(this s: Scene2D): NodeRef[] {
	s.requireOpen("paintedSlots");
	if (!s.view.context.prepared) {
		console.log("void2d: paintedSlots with no prepared frame");
		unreachable;
	}
	const out: NodeRef[] = [];
	for (let p: int32 = 0; p < (s.order.length as int32); p++) {
		const i: int32 = s.order[p];
		if (s.orders[i].layerSlot && paintedOnScreen(s, i)) { out.push(s.refOf(i)); }
	}
	return out;
}

export function drawScreenUntil(this s: Scene2D, slot: NodeRef): void {
	s.requireOpen("drawScreenUntil");
	if (slot.scene !== s) {
		console.log(`void2d: drawScreenUntil on node ${slot.id.index} of another scene`);
		unreachable;
	}
	const i: int32 = slot.liveRow("drawScreenUntil");
	if (!s.orders[i].layerSlot) {
		console.log(`void2d: drawScreenUntil on node ${i}, which is not a layer slot`);
		unreachable;
	}
	const l: DrawContext2D = s.view.context;
	if (!paintedOnScreen(s, i)) {
		console.log(`void2d: drawScreenUntil on node ${i}, which the prepared frame did not paint ` +
			"on the screen");
		unreachable;
	}
	const boundary: int32 = l.paintStarts[i].commands;
	if (boundary < l.screenCursor) {
		console.log(`void2d: drawScreenUntil on node ${i}, which paints before the part already drawn`);
		unreachable;
	}
	l.drawScreenUntil(boundary);
}

export function drawTarget(this s: Scene2D, target: RenderTarget): void {
	s.requireOpen("drawTarget");
	if ((s.views.length as int32) > 0) {
		console.log("void2d: drawTarget on a scene with added views; each view's pass would clear " +
			"the target, so only a one-view scene draws into one");
		unreachable;
	}
	s.view.context.drawTarget(target, s.clear);
}

export function presentAt(this s: Scene2D, dpi: float32): void {
	s.requireOpen("presentAt");
	const w: float32 = (fbWidth() as float32) / dpi;
	const h: float32 = (fbHeight() as float32) / dpi;
	s.prepare(w, h, dpi);
	when (voidProfiler) { profilerPrepare(w, h, dpi); }
	s.beginScreen();
	s.drawScreen();
	when (voidProfiler) { profilerDraw(); }
	endPass();
	commit();
}
