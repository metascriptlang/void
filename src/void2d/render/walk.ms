import { Scene2D, NodeRef, DrawKind, NO_SLOT, NO_NODE_2D } from "../node";
import { Homography2D, clippedBounds, identityHomography } from "../homography";
import { PaintState, markPaintState } from "../displayList";
import {
	imageQuad, setHomography, clearHomography, setEffect, setSampler, clearShader, popClip,
	beginTarget, endTarget, currentRenderScale, leaveScope, inScope,
} from "../draw";
import {
	Bounds2D, FilterKind, Smooth, vec2, rgba, premultipliedTargetTile, emptyBounds,
} from "../types";
import { BlendMode } from "../../gpu/state";
import { FilterPlan, planFilter } from "../filterPlan";
import { RenderTarget } from "../../gpu/target";
import { NO_COLOR_MATRIX } from "../effect";
import { transparent } from "./colours";
import { filteredUnseen } from "./unseen";
import { drawOwn } from "./row";
import { pushMask, enterScopeOf } from "./scopes";
import { planeRow, worldProjection, invertible } from "./bounds";
import { acquireTarget } from "./targetPool";
import { blurTargetPooled, filterStage, compositeFilter } from "./filterStep";

export function throughTarget(s: Scene2D, i: int32): boolean {
	return s.filters[i].steps.length > 0 || s.projected(i);
}

export function markRows(s: Scene2D, from: int32, to: int32, state: PaintState): void {
	for (let p: int32 = from; p < to; p++) { markPaintState(s.order[p], state); }
}

function drawRow(s: Scene2D, i: int32, a: float32, vw: float32, vh: float32): void {
	if (!s.orders[i].visible) { return; }
	if (throughTarget(s, i)) {
		drawFiltered(s, i, a, vw, vh);
		return;
	}
	drawContent(s, i, a, s.paints[i].alpha, vw, vh);
}

export function draw(this n: NodeRef, a: float32, vw: float32, vh: float32): void {
	drawRow(n.scene, n.liveRow("draw"), a, vw, vh);
}

function drawContent(
	s: Scene2D,
	i: int32,
	a: float32,
	own: float32,
	vw: float32,
	vh: float32,
): void {
	const na: float32 = a * own;
	drawOwn(s, i, na, vw, vh);
	if (s.scrollScope(i)) {
		enterScopeOf(s, i);
		for (let k: int32 = 0; k < (s.children[i].length as int32); k++) {
			drawRow(s, s.children[i][k], na, vw, vh);
		}
		leaveScope();
		return;
	}
	const masking: boolean = s.kinds[i] === DrawKind.Mask;
	if (!masking || pushMask(s, i)) {
		for (let k: int32 = 0; k < (s.children[i].length as int32); k++) {
			drawRow(s, s.children[i][k], na, vw, vh);
		}
	}
	if (masking) {
		popClip();
	}
}

// h2d.Object.drawFilters (`h2d/Object.hx:896-956`), which the pre-P1 version got wrong in
// five separate ways. What it does now, and what each line replaces:
//
//   - **the node itself enters the target**, through `drawContent`; before, only `n.children`
//     did, so a filtered Graphics lost its own geometry and kept its children's.
//   - **alpha is applied once.** The subtree goes into the target at alpha 1 and the target is
//     composited at the accumulated alpha. Before, `a * n.alpha` was used for both, so a group
//     at 0.5 came out at 0.25.
//   - **object-local space through a filter matrix**, which here is the translation the
//     emitter subtracts from every vertex (`draw.ms` `originX/originY`). Before, the subtree
//     was re-synced against a second world matrix and then synced back, so it was walked and
//     transformed twice a frame and `localToGlobal` answered in target coordinates in between.
//   - **bounds clipped to the viewport**, so a filtered node mostly offscreen allocates a
//     target the size of the visible part instead of the size of the node.
//   - **no pass is opened here at all.** `beginTarget` brackets a region of the display list;
//     the replay opens the pass, outside the swapchain pass. Before, `beginRT` opened a pass
//     inside the open swapchain pass - sokol's `!_sg.cur_pass.valid` assertion in a debug
//     build, a frame of nothing but the clear colour in release, because the nested `begin2d`
//     also reset the list the frame was being recorded into.
//
// A node with a 3D transform takes the same path with no step or with its chain: the subtree enters
// a target over its whole plane, not the viewport's part of it, because the plane's off-screen part
// can tilt into view, and the result composites through the plane's homography, cc's render surface
// drawn as a RenderPassDrawQuad. Its reach is the clipped image of the plane.
export function drawFiltered(s: Scene2D, i: int32, a: float32, vw: float32, vh: float32): void {
	const last: int32 = (s.filters[i].steps.length as int32) - 1;
	const blend: BlendMode = s.paints[i].blend;
	const flat: boolean = !s.projected(i);
	let b = emptyBounds();
	s.culls[i] = emptyBounds();
	if (filteredUnseen(s, i, a * s.paints[i].alpha)) { return; }
	planeRow(s, i, b);
	if (b.xMin >= b.xMax || b.yMin >= b.yMax) { return; }
	if (!flat && !invertible(s.worlds[i])) { return; }
	const dpi: float32 = currentRenderScale();
	const plan: FilterPlan = planFilter(
		b, s.filters[i], s.view.viewShift, vw, vh, dpi, inScope() || !flat);
	const toScreen: Homography2D = flat ? identityHomography() : worldProjection(s, i, s.worlds[i]);
	let seen: Bounds2D = plan.padded;
	if (!flat) {
		seen = emptyBounds();
		clippedBounds(toScreen, plan.padded, seen);
		if (seen.xMax < seen.xMin || (toScreen.g == 0.0 && toScreen.h == 0.0)) { return; }
	}
	// Clipped to the viewport: a target is only ever needed for the part that can be seen.
	const reach: Bounds2D = inScope() ? emptyBounds() : seen;
	s.culls[i] = reach;
	const device: Bounds2D = plan.device;
	if (device.xMax <= device.xMin || device.yMax <= device.yMin) { return; }
	const xMin: float32 = device.xMin / plan.scale;
	const yMin: float32 = device.yMin / plan.scale;
	const rtW: int32 = plan.width;
	const rtH: int32 = plan.height;
	const logicalW: float32 = (rtW as float32) / plan.scale;
	const logicalH: float32 = (rtH as float32) / plan.scale;
	const rt: RenderTarget = acquireTarget(rtW, rtH);

	// The subtree at alpha 1, in target space. One walk, one sync, no GPU call.
	beginTarget(rt, logicalW, logicalH, plan.scale, xMin, yMin, transparent);
	drawContent(s, i, 1.0, 1.0, vw, vh);
	endTarget();
	s.culls[i] = reach;

	if (last < 0) {
		setHomography(toScreen);
		setEffect(NO_COLOR_MATRIX, rgba(0.0, 0.0, 0.0, 0.0), rgba(0.0, 0.0, 0.0, 0.0));
		clearShader();
		setSampler(Smooth.On, false);
		imageQuad(premultipliedTargetTile(rt, rtW as float32, rtH as float32), vec2(xMin, yMin),
			vec2(xMin + logicalW, yMin), vec2(xMin + logicalW, yMin + logicalH),
			vec2(xMin, yMin + logicalH), rgba(1.0, 1.0, 1.0, a * s.paints[i].alpha), blend);
		clearHomography();
		return;
	}
	// Every step but the last renders into a target the next one reads; the last composites into
	// the open pass, which is the whole path when there is one step.
	let sharp: RenderTarget = rt;
	for (let k: int32 = 0; k < last; k++) {
		sharp = runStep(s, i, k, sharp, rt, plan, xMin, yMin, vw, vh);
	}
	const kind: FilterKind = s.filters[i].steps[last].kind;
	const radius: float32 = s.filters[i].steps[last].radius;
	if (kind === FilterKind.Outline || kind === FilterKind.Mask || kind === FilterKind.Shader) {
		sharp = runStep(s, i, last, sharp, rt, plan, xMin, yMin, vw, vh);
	}
	let src: RenderTarget = sharp;
	if (radius > 0.0 && kind !== FilterKind.Outline) {
		src = blurTargetPooled(sharp, rtW, rtH, radius * plan.scale);
	}
	if (!flat) { setHomography(toScreen); }
	compositeFilter(s, i, src, sharp, plan, xMin, yMin, a * s.paints[i].alpha, blend);
	if (!flat) { clearHomography(); }
}

function runStep(
	s: Scene2D, i: int32, k: int32, src: RenderTarget, subtree: RenderTarget, plan: FilterPlan,
	xMin: float32, yMin: float32, vw: float32, vh: float32,
): RenderTarget {
	const beside: RenderTarget = s.filters[i].steps[k].kind === FilterKind.Mask
		? maskTarget(s, i, k, plan, xMin, yMin, vw, vh) : subtree;
	return filterStage(s, i, k, src, beside, plan.width, plan.height, plan.scale);
}

function maskStopOn(what: string): void {
	console.log(`void2d filter: ${what}`);
	unreachable;
}

// The mask subtree of a Mask step, recorded into a target of its own over the same device rect
// as the filtered subtree, so one uv reads both and the mask matrix h2d builds
// (`h2d/filter/AbstractMask.hx:getMaskTexture`) is the identity. The same rules h2d states
// (`AbstractMask.hx` doc of `mask`) hold: not an ancestor, no filter of its own, drawn before the
// node it masks. The mask node is hidden (`visible` false), which is what h2d's `Hide` filter does.
function maskTarget(
	s: Scene2D, i: int32, k: int32, plan: FilterPlan, xMin: float32, yMin: float32,
	vw: float32, vh: float32,
): RenderTarget {
	const m: int32 = s.filters[i].steps[k].mask;
	const rows: int32 = s.generations.length as int32;
	if (m < 0 || m >= rows || s.generations[m] != s.filters[i].steps[k].maskGeneration) {
		maskStopOn(`the mask node of node ${i} (row ${m}) is gone`);
	}
	if (s.slots[m] == NO_SLOT) { maskStopOn(`the mask node of node ${i} is not in the tree`); }
	if (s.orders[m].visible) {
		maskStopOn(`the mask node of node ${i} is visible; hide it with visible false, ` +
			`it draws only through the mask`);
	}
	if (throughTarget(s, m)) {
		maskStopOn(`the mask node of node ${i} has a filter or a 3D transform of its own`);
	}
	for (let up: int32 = s.parents[i]; up != NO_NODE_2D; up = s.parents[up]) {
		if (up == m) { maskStopOn(`the mask node of node ${i} is one of its ancestors`); }
	}
	if (s.slots[m] > s.slots[i]) {
		maskStopOn(`the mask node of node ${i} comes after it in the tree; ` +
			`the mask must precede the node it masks`);
	}
	if (inScope()) {
		maskStopOn(`node ${i} is masked inside a scroll scope; a Mask filter outside one only`);
	}
	markRows(s, s.slots[m], s.orderEnd[s.slots[m]], PaintState.InTarget);
	const rtW: int32 = plan.width;
	const rtH: int32 = plan.height;
	const mt: RenderTarget = acquireTarget(rtW, rtH);
	beginTarget(mt, (rtW as float32) / plan.scale, (rtH as float32) / plan.scale, plan.scale,
		xMin, yMin, transparent);
	drawContent(s, m, 1.0, 1.0, vw, vh);
	endTarget();
	return mt;
}
