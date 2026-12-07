import { Scene2D, View2D, NodeRef, DrawKind, Changed, NO_NODE_2D, NO_SLOT } from "./node";
import {
	syncOrder, drawOrder, spliceOrder, patchOrder, refreshScopes, snappedShift, closeContextTargets,
} from "./render";
import {
	openBracket,
	startContext,
	finishRecording,
	setSceneSmooth,
	paintIndex,
	endPatch,
	enterCamera,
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
	ScaleMode,
	Vec2,
	camera,
	viewMatrix,
	identity2d,
	trs2d,
	vec2,
} from "./types";
import { fbWidth, fbHeight, dpiScale } from "../host/gpu";
import {
	PassState, passState, beginScreenPassWith, endPass, commit, contextGeneration,
} from "../gpu/door";
import { RenderTarget } from "../gpu/target";

export function create(this typeof View2D): View2D {
	const context: DrawContext2D = DrawContext2D.create();
	return {
		context: context, spareContext: DrawContext2D.twin(context.id),
		viewMat: identity2d(), viewShift: vec2(0.0, 0.0), viewFold: 1.0, culledShift: vec2(0.0, 0.0),
		viewInit: false,
	};
}

export function create(this typeof Scene2D, clear: Color): Scene2D {
	const s: Scene2D = {
		closed: false,
		generations: [], free: [], retired: 0, kinds: [], payloads: [], changed: [], dirty: [],
		structureChanged: true, locals: [], paints: [], contents: [], filters: [], orders: [],
		layouts: [], parents: [], children: [], order: [], orderEnd: [], slots: [],
		orderBuilds: 0, localMatrices: [], worlds: [], bounds: [], alphas: [], moved: [],
		maskEnds: [], maskKinds: [], lanes: [], laneMarks: [], repaint: [], queued: [],
		propagated: [], dirtySlots: [], propagationVisits: 0, patchSerial: 0,
		retry: [], scanNeeded: false,
		patches: 0, splices: 0, repainted: NO_REPAINT, reused: 0,
		anims: [], freeAnims: [], colorMatrices: [], freeColorMatrices: [],
		meshes: [], freeMeshes: [], tileGroups: [], tileCells: [],
		tileEdits: [], freeTileGroups: [], retile: [], retiled: 0, scrolls: [], freeScrolls: [],
		stack: [], root: NO_NODE_2D, view: View2D.create(),
		clear: clear, cam: camera(), scaleMode: ScaleMode.Resize, designW: 0.0, designH: 0.0,
		defaultSmooth: true, culls: [],
	};
	s.root = s.newRow(DrawKind.Group, NO_NODE_2D);
	return s;
}

export function add(this s: Scene2D, c: NodeRef): NodeRef {
	s.requireOpen("add");
	return s.refOf(s.root).addChild(c);
}

export function close(this s: Scene2D): void {
	s.requireOpen("close");
	const id: int32 = s.view.context.id;
	closeContextTargets(id);
	void2dReleaseList(id);
	retireContext(id);
	s.closeRows();
}

export function releaseGpu(this s: Scene2D): void {
	s.requireOpen("releaseGpu");
	const l: DrawContext2D = s.view.context;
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
	if (s.designW <= 0.0 || s.designH <= 0.0) { return 1.0; }
	const across: float32 = wf / s.designW;
	const down: float32 = hf / s.designH;
	let fold: float32 = 1.0;
	match (s.scaleMode) {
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
	if (s.designW <= 0.0 || s.designH <= 0.0) {
		return s.cam.viewMatrix(wf, hf);
	}
	const dw: float32 = s.designW;
	const dh: float32 = s.designH;
	let scaleX: float32 = 1.0;
	let scaleY: float32 = 1.0;
	let offsetX: float32 = 0.0;
	let offsetY: float32 = 0.0;
	match (s.scaleMode) {
		ScaleMode.Resize => {
			return s.cam.viewMatrix(wf, hf);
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
	return trs2d(offsetX, offsetY, 0.0, scaleX, scaleY) * s.cam.viewMatrix(dw, dh);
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
	if (!l.painted || s.structureChanged || (s.dirty.length as int32) > 0) { return true; }
	if (s.defaultSmooth != l.paintedSmooth || l.paintedGeneration != contextGeneration()) {
		when (voidProfiler) { profilerPolledDirty(); }
		return true;
	}
	const nv: Transform2D = sceneViewMatrix(s, l.paintedW, l.paintedH);
	const moved: boolean = linearPart(nv) != v.viewMat || shiftOf(nv, l.paintedDpi) != v.viewShift;
	when (voidProfiler) {
		if (moved) { profilerPolledDirty(); }
	}
	return moved;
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
	const v: View2D = s.view;
	s.retiled = 0;
	s.propagationVisits = 0;
	useContext(v.context);
	setSceneSmooth(s.defaultSmooth);
	openBracket(wf, hf, dpi);
	const nv: Transform2D = sceneViewMatrix(s, wf, hf);
	const linear: Transform2D = linearPart(nv);
	const viewChanged: boolean = !v.viewInit || linear != v.viewMat;
	if (viewChanged) {
		v.viewMat = linear;
		v.viewInit = true;
	}
	v.viewShift = shiftOf(nv, dpi);
	v.viewFold = designFold(s, wf, hf);
	s.refreshOrder();
	const l: DrawContext2D = v.context;
	const kept: boolean = l.painted && !viewChanged && !mostlyDirty(s) &&
		l.paintedW == wf && l.paintedH == hf && l.paintedDpi == dpi &&
		l.paintedSmooth == s.defaultSmooth && l.paintedGeneration == contextGeneration();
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
		enterCamera(s.root, v.viewShift.x, v.viewShift.y);
		s.spliceOrder(l, wf, hf);
		v.spareContext = l;
		v.context = next;
		s.splices = s.splices + 1;
		s.repainted = s.repaint.length as int32;
	} else {
		startContext();
		enterCamera(s.root, v.viewShift.x, v.viewShift.y);
		s.syncOrder(v.viewMat, viewChanged);
		s.drawOrder(wf, hf);
		s.repainted = NO_REPAINT;
	}
	v.culledShift = v.viewShift;
	const done: DrawContext2D = v.context;
	finishRecording();
	done.paintEnd = paintIndex();
	done.painted = true;
	done.paintedW = wf;
	done.paintedH = hf;
	done.paintedDpi = dpi;
	done.paintedSmooth = s.defaultSmooth;
	done.paintedGeneration = contextGeneration();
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
	s.clearChanges();
	s.retryRefused();
}

export function drawScreen(this s: Scene2D): void {
	s.requireOpen("drawScreen");
	s.view.context.drawScreen();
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
	s.view.context.drawTarget(target, s.clear);
}

export function presentAt(this s: Scene2D, dpi: float32): void {
	s.requireOpen("presentAt");
	const w: float32 = (fbWidth() as float32) / dpi;
	const h: float32 = (fbHeight() as float32) / dpi;
	s.prepare(w, h, dpi);
	when (voidProfiler) { profilerPrepare(w, h, dpi); }
	beginScreenPassWith(s.clear.r, s.clear.g, s.clear.b, s.clear.a);
	s.drawScreen();
	when (voidProfiler) { profilerDraw(); }
	endPass();
	commit();
}
