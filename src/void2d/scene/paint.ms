import { Scene2D, View2D, DrawKind, Changed } from "../node";
import { syncOrder, syncShown } from "../render/sync";
import { drawOrder, spliceOrder } from "../render/scan";
import { patchOrder } from "../render/patch";
import {
	openBracket, startContext, finishRecording, setSceneSmooth, paintIndex, endPatch, enterCamera,
	clipCamera,
} from "../draw";
import { DrawContext2D, NO_REPAINT, reserveAsIn, useContext } from "../displayList";
import { Transform2D, Bounds2D, camera, emptyBounds, identity2d } from "../types";
import { contextGeneration } from "../../gpu/door";
import { textureRevision } from "../../gpu/texture";
import { fontResolutionEpoch } from "../font";
when (voidProfiler) {
	import { profilerPolledDirty } from "../frameMarks";
}
import { viewportOf, cameraMatrix, foldOf, linearPart, shiftOf } from "./viewMatrix";
import { stop } from "../stop";

export function isDirty(this s: Scene2D): boolean {
	s.requireOpen("isDirty");
	const v: View2D = s.view;
	const l: DrawContext2D = v.context;
	if (!l.painted || s.frameOwed) { return true; }
	if (!l.inputsHold(s)) {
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

const DENSE_SCENE_ROWS: int32 = 1024;
const DENSE_DIRTY_PERCENT: int32 = 70;
const MOVED_ONLY: BitSet<Changed> = (0 as BitSet<Changed>).incl(Changed.Local);

// A sprite that only moved is rewritten in place by the patch (render/patch.ms restampRow), which
// costs less than the record it replaces, so only the other dirty rows count toward a dense frame.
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

function openView(s: Scene2D, v: View2D, wf: float32, hf: float32, dpi: float32): Transform2D {
	useContext(v.context);
	setSceneSmooth(s.defaultSmooth);
	openBracket(wf, hf, dpi);
	const vp: Bounds2D = viewportOf(v, wf, hf, dpi);
	const nv: Transform2D = cameraMatrix(s, v, vp);
	v.viewShift = shiftOf(nv, dpi);
	v.viewFold = foldOf(s, v, vp);
	v.viewport = vp;
	return linearPart(nv);
}

function enterView(s: Scene2D, v: View2D, wf: float32, hf: float32): void {
	enterCamera(s.root, v.viewShift.x, v.viewShift.y);
	const r: Bounds2D = v.viewport;
	if (v.clipViewport && (r.xMin != 0.0 || r.yMin != 0.0 || r.xMax != wf || r.yMax != hf)) {
		clipCamera(r.xMin, r.yMin, r.xMax - r.xMin, r.yMax - r.yMin);
	}
}

function paintPrimary(s: Scene2D, wf: float32, hf: float32, dpi: float32): void {
	const v: View2D = s.view;
	if (v.cam != camera()) {
		stop("the primary view's camera is Scene2D.cam; its View2D.cam is not read");
	}
	s.retiled = 0;
	s.propagationVisits = 0;
	const linear: Transform2D = openView(s, v, wf, hf, dpi);
	const viewChanged: boolean = !v.viewInit || linear != v.viewMat;
	if (viewChanged) {
		v.viewMat = linear;
		v.viewInit = true;
	}
	s.refreshOrder();
	s.parkOutside();
	const l: DrawContext2D = v.context;
	const kept: boolean = l.painted && !viewChanged && !mostlyDirty(s) &&
		l.paintedW == wf && l.paintedH == hf && l.paintedDpi == dpi && l.inputsHold(s);
	if (kept && s.patchOrder(wf, hf)) {
		endPatch(l.paintEnd);
		s.patches = s.patches + 1;
		s.repainted = s.repaint.length as int32;
		v.culledShift = v.viewShift;
		return;
	}
	if (kept) {
		splicePrimary(s, wf, hf, dpi);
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

function splicePrimary(s: Scene2D, wf: float32, hf: float32, dpi: float32): void {
	const v: View2D = s.view;
	const last: DrawContext2D = v.context;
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
	reserveAsIn(last);
	enterView(s, v, wf, hf);
	s.spliceOrder(last, wf, hf);
	v.spareContext = last;
	v.context = next;
	s.splices = s.splices + 1;
	s.repainted = s.repaint.length as int32;
}

function inputsHold(this l: DrawContext2D, s: Scene2D): boolean {
	return l.paintedSmooth == s.defaultSmooth && l.paintedGeneration == contextGeneration() &&
		l.paintedTextures == textureRevision() && l.paintedFonts == fontResolutionEpoch();
}

function finishPaint(
	s: Scene2D, done: DrawContext2D, wf: float32, hf: float32, dpi: float32,
): void {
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
	const linear: Transform2D = openView(s, v, wf, hf, dpi);
	const own: boolean = linear != primary.viewMat;
	const rows: int32 = s.kinds.length as int32;
	const grown: boolean = own && (v.worlds.length as int32) < rows;
	const viewChanged: boolean = !v.viewInit || linear != v.viewMat || (own && !v.ownWorlds) ||
		grown;
	v.viewMat = linear;
	v.viewInit = true;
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
