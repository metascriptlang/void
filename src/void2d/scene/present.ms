import "../draw";
import { Scene2D, NodeRef, NO_SLOT } from "../node";
import { refreshScopes } from "../render/scopes";
import { DrawContext2D, PaintState } from "../displayList";
import { fbWidth, fbHeight, dpiScale } from "../../host/gpu";
import { PassState, passState, endPass, commit } from "../../gpu/door";
import { RenderTarget } from "../../gpu/target";
when (voidProfiler) {
	import { profilerPrepare, profilerDraw } from "../profilerOverlay";
}
import { paint } from "./paint";
import { stop } from "../stop";

export function present(this s: Scene2D): void {
	s.requireOpen("present");
	s.presentAt(dpiScale());
}

// h2d has no DPI concept — a Heaps scene is sized in framebuffer pixels. void2d needs one,
// because the pixel-exact text regime and the snapping rules are stated per device pixel.
// `present()` takes the host's ratio; `presentAt` takes an explicit one, which is how a
// golden scene pins DPI 1.25 or 1.5 on a box whose display reports 1.0 (docs/TESTING.md,
// "Determinism preconditions").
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

export function prepare(this s: Scene2D, wf: float32, hf: float32, dpi: float32): void {
	s.requireOpen("prepare");
	if (s.view.context.prepared) {
		stop(`prepare Scene2D context ${s.view.context.id} again before drawScreen`);
	}
	if (passState() != PassState.None) { stop("prepare Scene2D with a pass already open"); }
	s.paint(wf, hf, dpi);
	s.refreshScopes();
	s.view.context.skipsHidden = s.skipsHidden;
	s.view.context.prepare();
	for (const v of s.views) { v.context.prepare(); }
	s.clearChanges();
	s.retryRefused();
}

// Draws no pixel that one of the topmost large opaque boxes covers, in a scene that opens its pass
// with beginScreen and draws the whole of itself there: GPUI's depth pass (metal_renderer.rs:754-790
// @a923622), with a run cut at each box in place of a depth an instance. The screen needs a depth
// buffer, setScreenDepth(true) before gfxSetup, and it is this scene's for that pass: draw nothing
// in it afterwards that tests against depth.
export function setSkipsHidden(this s: Scene2D, on: boolean): void {
	s.requireOpen("setSkipsHidden");
	s.skipsHidden = on;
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
	if (!s.view.context.prepared) { stop("paintedSlots with no prepared frame"); }
	const out: NodeRef[] = [];
	for (let p: int32 = 0; p < (s.order.length as int32); p++) {
		const i: int32 = s.order[p];
		if (s.orders[i].layerSlot && paintedOnScreen(s, i)) { out.push(s.refOf(i)); }
	}
	return out;
}

export function drawScreenUntil(this s: Scene2D, slot: NodeRef): void {
	s.requireOpen("drawScreenUntil");
	if (slot.scene !== s) { stop(`drawScreenUntil on node ${slot.id.index} of another scene`); }
	const i: int32 = slot.liveRow("drawScreenUntil");
	if (!s.orders[i].layerSlot) { stop(`drawScreenUntil on node ${i}, which is not a layer slot`); }
	const l: DrawContext2D = s.view.context;
	if (!paintedOnScreen(s, i)) {
		stop(`drawScreenUntil on node ${i}, which the prepared frame did not paint on the screen`);
	}
	const boundary: int32 = l.paintStarts[i].commands;
	if (boundary < l.screenCursor) {
		stop(`drawScreenUntil on node ${i}, which paints before the part already drawn`);
	}
	l.drawScreenUntil(boundary);
}

export function drawTarget(this s: Scene2D, target: RenderTarget): void {
	s.requireOpen("drawTarget");
	if ((s.views.length as int32) > 0) {
		stop("drawTarget on a scene with added views; each view's pass would " +
			"clear the target, so only a one-view scene draws into one");
	}
	s.view.context.drawTarget(target, s.clear);
}
