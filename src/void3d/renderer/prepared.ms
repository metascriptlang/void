import { PassState, passState, contextGeneration, frameIndex } from "../../gpu/door";
import { stop } from "../stop";
import { imagesArrived } from "../draw";
import { Renderer, stopOnClosed } from "./state";

// For whatever the renderer cannot see: the items moved, a material or a light changed.
export function markChanged(renderer: Renderer): void {
	if (renderer.closed) { stopOnClosed("markChanged"); }
	renderer.changed = true;
}

// Whether the next frame could differ from the last one drawn: something was marked changed,
// the GPU context is new, an image arrived, or time passes under a key that reads it. A preset
// adds its own inputs (the view, its settings).
export function needsFrame(this renderer: Renderer): boolean {
	if (renderer.closed) { return false; }
	const moving: boolean = renderer.readsTime && renderer.elapsedTime != 0.0;
	return renderer.changed || moving || renderer.generation != contextGeneration() ||
		imagesArrived(renderer.context);
}

export function openPrepare(this renderer: Renderer): void {
	if (renderer.closed) { stopOnClosed("prepareFrame"); }
	if (renderer.prepared) { stop("prepareFrame on a frame no drawToScreen or endPrepared ended"); }
	// sokol cannot nest passes, and the prepare opens its own (the door tracks which pass is
	// open, M18's screen-pass-unchecked).
	if (passState() != PassState.None) {
		stop("prepareFrame with a pass already open; it would nest inside it");
	}
	renderer.kept = false;
}

// The frame's inputs are taken here, so a change made before the screen half is kept.
export function closePrepare(renderer: Renderer): void {
	renderer.prepared = true;
	renderer.preparedFrame = frameIndex();
	renderer.changed = false;
	renderer.kept = true;
}

// Lets this sokol frame's screen half draw the targets the last prepare left, in place of a new
// prepare, when nothing that prepare read has changed since; answers whether it may.
export function keepPrepared(renderer: Renderer): boolean {
	if (renderer.closed) { stopOnClosed("recompose"); }
	if (renderer.prepared) {
		stop("recompose on a prepared frame no drawToScreen or endPrepared ended");
	}
	if (!renderer.kept || renderer.needsFrame()) { return false; }
	renderer.prepared = true;
	renderer.preparedFrame = frameIndex();
	return true;
}

export function openScreen(renderer: Renderer): void {
	if (renderer.closed) { stopOnClosed("drawToScreen"); }
	if (!renderer.prepared) {
		stop("drawToScreen with no prepared frame; call prepareFrame first");
	}
	if (passState() != PassState.Screen) {
		stop("drawToScreen outside a screen pass; open one with beginScreenPass");
	}
	// frameIndex counts sokol frames, so it is read only once a screen pass proves one is
	// being recorded; a headless caller stops above before touching it.
	if (renderer.preparedFrame != frameIndex()) {
		stop("drawToScreen in a later sokol frame than the prepareFrame it draws");
	}
	renderer.prepared = false;
}

// The end of a prepared frame the caller composites itself: Scene.setOutputTarget has no screen
// half (heaps h3d/scene/Scene.hx:586), so the target the prepare drew is the frame's whole product.
export function releasePrepared(renderer: Renderer): void {
	if (renderer.closed) { stopOnClosed("endPrepared"); }
	if (!renderer.prepared) { stop("endPrepared with no prepared frame; call prepareFrame first"); }
	renderer.prepared = false;
}
