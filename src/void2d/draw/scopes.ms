import {
	BreakReason, DrawContext2D, currentContext, recordClip, NO_CLIP, MaskClip, ScopeRecord,
	NO_SCOPE, NO_DEPTH, pushScope, scopeDeep,
} from "../displayList";
import { Vec2 } from "../types";
import { closeRun, openRun } from "./run";
import { currentRenderScale } from "./targets";
import { minFour, maxFour } from "./extent";
import { clipping, applyClip } from "./clip";

// Far past any window, so a node's depth leaves the clip around it as it was.
const OPEN_EDGE: float32 = 100000000.0;

// Whether a shift can move what is recorded here with no repaint; a node's depth has none.
export function inScope(): boolean {
	const l: DrawContext2D = currentContext();
	let scope: int32 = l.scopeNow;
	while (scope != NO_SCOPE && l.scopes[scope].depth != NO_DEPTH) { scope = l.scopes[scope].parent; }
	return scope != NO_SCOPE && scope != l.cameraScope;
}

export function enterDepth(row: int32, depth: float32): void {
	const l: DrawContext2D = currentContext();
	closeRun();
	l.scopeNow = pushScope({
		row: row, parent: l.scopeNow, scale: currentRenderScale(), dx: 0.0, dy: 0.0,
		x: -OPEN_EDGE, y: -OPEN_EDGE, w: 2.0 * OPEN_EDGE, h: 2.0 * OPEN_EDGE,
		depth: depth, deep: true,
	});
	openRun(BreakReason.Depth);
}

export function leaveDepth(): void {
	const l: DrawContext2D = currentContext();
	closeRun();
	l.scopeNow = l.scopes[l.scopeNow].parent;
	openRun(BreakReason.Depth);
}

export function enterCamera(row: int32, dx: float32, dy: float32): void {
	const ctx: DrawContext2D = currentContext();
	const record: ScopeRecord = {
		row: row,
		parent: NO_SCOPE,
		scale: currentRenderScale(),
		dx: dx,
		dy: dy,
		x: 0.0,
		y: 0.0,
		w: ctx.fbW,
		h: ctx.fbH,
		depth: NO_DEPTH,
		deep: false,
	};
	ctx.scopeNow = pushScope(record);
	ctx.cameraScope = ctx.scopeNow;
}

// A view's viewport scissors everything its camera scope holds (the scope rect is what the replay
// clips each command to), so a view clips with no viewport call on the device.
export function clipCamera(x: float32, y: float32, w: float32, h: float32): void {
	const l: DrawContext2D = currentContext();
	l.scopes[l.cameraScope] = { ...l.scopes[l.cameraScope], x: x, y: y, w: w, h: h };
}

export function enterScope(
	row: int32, tl: Vec2, tr: Vec2, br: Vec2, bl: Vec2, dx: float32, dy: float32,
): void {
	const ctx: DrawContext2D = currentContext();
	let x0: float32 = minFour(tl.x, tr.x, br.x, bl.x);
	let y0: float32 = minFour(tl.y, tr.y, br.y, bl.y);
	let x1: float32 = maxFour(tl.x, tr.x, br.x, bl.x);
	let y1: float32 = maxFour(tl.y, tr.y, br.y, bl.y);
	if (clipping(ctx)) {
		const outer: MaskClip = ctx.clipStack[ctx.clipDepth - 1];
		if (outer.x0 > x0) { x0 = outer.x0; }
		if (outer.y0 > y0) { y0 = outer.y0; }
		if (outer.x1 < x1) { x1 = outer.x1; }
		if (outer.y1 < y1) { y1 = outer.y1; }
	}
	closeRun();
	const l: DrawContext2D = currentContext();
	const record: ScopeRecord = {
		row: row,
		parent: l.scopeNow,
		scale: currentRenderScale(),
		dx: dx,
		dy: dy,
		x: x0 - ctx.originX,
		y: y0 - ctx.originY,
		w: x1 > x0 ? x1 - x0 : 0.0,
		h: y1 > y0 ? y1 - y0 : 0.0,
		depth: NO_DEPTH,
		deep: scopeDeep(l.scopeNow),
	};
	l.scopeNow = pushScope(record);
	ctx.scopeDepths.push(ctx.clipDepth);
	l.clip = NO_CLIP;
	openRun(BreakReason.Clip);
}

export function leaveScope(): void {
	const ctx: DrawContext2D = currentContext();
	closeRun();
	const l: DrawContext2D = currentContext();
	l.scopeNow = l.scopes[l.scopeNow].parent;
	ctx.clipDepth = ctx.scopeDepths.pop();
	if (clipping(ctx)) {
		applyClip(ctx.clipDepth - 1);
		return;
	}
	recordClip(NO_CLIP);
	openRun(BreakReason.Clip);
}
