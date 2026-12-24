import {
	BreakReason, DrawContext2D, currentContext, recordClip, Pipeline, NO_CLIP, Clip, MaskClip,
	NO_MASK_CLIP, NO_MASK, pushMaskClip, RoundClip, NO_ROUND_CLIP, EMPTY_CLIP, instanceClipped,
} from "../displayList";
import { Vec2 } from "../types";
import { absf } from "../../math/scalar";
import { closeRun, openRun } from "./run";
import { minFour, maxFour } from "./extent";
import { rounded, roundInside, quadInside } from "./roundClip";

// A scroll scope starts with no clip of its own and keeps the ones outside it below this depth, for
// the rows after it.
@inline export function clipFloor(ctx: DrawContext2D): int32 {
	const scopes: int32 = ctx.scopeDepths.length as int32;
	return scopes > 0 ? ctx.scopeDepths[scopes - 1] : 0;
}

@inline export function clipping(ctx: DrawContext2D): boolean {
	return ctx.clipDepth > clipFloor(ctx);
}

export function clipOf(c: MaskClip): Clip {
	if (c.x1 <= c.x0 || c.y1 <= c.y0) { return EMPTY_CLIP; }
	const ctx: DrawContext2D = currentContext();
	const ix: float32 = c.x0;
	const iy: float32 = c.y0;
	const iw: float32 = c.x1 - c.x0;
	const ih: float32 = c.y1 - c.y0;
	const uShift: float32 = ctx.originX * c.ux + ctx.originY * c.uy;
	const vShift: float32 = ctx.originX * c.vx + ctx.originY * c.vy;
	const r: RoundClip = c.round;
	return {
		x: ix - ctx.originX, y: iy - ctx.originY, w: iw, h: ih,
		ux: c.ux, uy: c.uy, uMin: c.uMin - uShift, uMax: c.uMax - uShift,
		vx: c.vx, vy: c.vy, vMin: c.vMin - vShift, vMax: c.vMax - vShift,
		round: {
			...r,
			uOffset: r.uOffset - (ctx.originX * r.ux + ctx.originY * r.uy),
			vOffset: r.vOffset - (ctx.originX * r.vx + ctx.originY * r.vy),
		},
	};
}

export function applyClip(d: int32): void {
	moveClip(clipOf(currentContext().clipStack[d]));
}

// A UI run's instances carry their own rect clip, so a move between two such clips keeps the
// run and its open scissor; any other move closes the run under a new scissor.
function moveClip(next: Clip): void {
	const ctx: DrawContext2D = currentContext();
	if (ctx.curPipeline == Pipeline.Ui && instanceClipped(ctx.clip) && instanceClipped(next)) {
		ctx.clip = next;
		return;
	}
	closeRun();
	recordClip(next);
	openRun(BreakReason.Clip);
}

export function clipIntersectsQuad(tl: Vec2, tr: Vec2, br: Vec2, bl: Vec2): boolean {
	const ctx: DrawContext2D = currentContext();
	if (!clipping(ctx)) { return true; }
	const c: MaskClip = ctx.clipStack[ctx.clipDepth - 1];
	if (c.x1 <= c.x0 || c.y1 <= c.y0) { return false; }
	if (maxFour(tl.x, tr.x, br.x, bl.x) <= c.x0
		|| minFour(tl.x, tr.x, br.x, bl.x) >= c.x1
		|| maxFour(tl.y, tr.y, br.y, bl.y) <= c.y0
		|| minFour(tl.y, tr.y, br.y, bl.y) >= c.y1) { return false; }
	if (c.uMax <= c.uMin) { return true; }
	const u0: float32 = tl.x * c.ux + tl.y * c.uy;
	const u1: float32 = tr.x * c.ux + tr.y * c.uy;
	const u2: float32 = br.x * c.ux + br.y * c.uy;
	const u3: float32 = bl.x * c.ux + bl.y * c.uy;
	if (maxFour(u0, u1, u2, u3) <= c.uMin
		|| minFour(u0, u1, u2, u3) >= c.uMax) { return false; }
	const v0: float32 = tl.x * c.vx + tl.y * c.vy;
	const v1: float32 = tr.x * c.vx + tr.y * c.vy;
	const v2: float32 = br.x * c.vx + br.y * c.vy;
	const v3: float32 = bl.x * c.vx + bl.y * c.vy;
	return maxFour(v0, v1, v2, v3) > c.vMin
		&& minFour(v0, v1, v2, v3) < c.vMax;
}

export function pushClip(tl: Vec2, tr: Vec2, br: Vec2, bl: Vec2): boolean {
	return pushRoundedClip(tl, tr, br, bl, NO_ROUND_CLIP);
}

export function pushRoundedClip(
	tl: Vec2, tr: Vec2, br: Vec2, bl: Vec2, round: RoundClip,
): boolean {
	const ctx: DrawContext2D = currentContext();
	let x0: float32 = minFour(tl.x, tr.x, br.x, bl.x);
	let y0: float32 = minFour(tl.y, tr.y, br.y, bl.y);
	let x1: float32 = maxFour(tl.x, tr.x, br.x, bl.x);
	let y1: float32 = maxFour(tl.y, tr.y, br.y, bl.y);
	let next: MaskClip = NO_MASK_CLIP;
	if (clipping(ctx)) {
		next = ctx.clipStack[ctx.clipDepth - 1];
		if (next.x0 > x0) { x0 = next.x0; }
		if (next.y0 > y0) { y0 = next.y0; }
		if (next.x1 < x1) { x1 = next.x1; }
		if (next.y1 < y1) { y1 = next.y1; }
	}
	while (ctx.clipDepth >= (ctx.clipStack.length as int32)) { ctx.clipStack.push(NO_MASK_CLIP); }
	while (ctx.clipDepth >= (ctx.maskIndices.length as int32)) { ctx.maskIndices.push(NO_MASK); }
	const d: int32 = ctx.clipDepth;

	const ex: float32 = tr.x - tl.x;
	const ey: float32 = tr.y - tl.y;
	const fx: float32 = bl.x - tl.x;
	const fy: float32 = bl.y - tl.y;
	const exLen: float32 = Math.sqrt((ex * ex + ey * ey) as float64) as float32;
	const fLen: float32 = Math.sqrt((fx * fx + fy * fy) as float64) as float32;
	let supported: boolean = true;
	const axisAligned: boolean = (absf(ey) < 0.0001 && absf(fx) < 0.0001)
		|| (absf(ex) < 0.0001 && absf(fy) < 0.0001);
	if (rounded(round)) {
		if (!rounded(next.round) || roundInside(round, next.round)
				|| quadInside(tl, tr, br, bl, next.round)) {
			next = { ...next, round: round };
		} else if (!roundInside(next.round, round)) {
			console.log("void2d: nested rounded Masks cross at a corner, " +
				"so no one rounded rect is their intersection");
			x1 = x0;
			y1 = y0;
			supported = false;
		}
	} else if (!axisAligned && exLen > 0.0 && fLen > 0.0) {
		const ux: float32 = fy / fLen;
		const uy: float32 = -fx / fLen;
		const vx: float32 = -ey / exLen;
		const vy: float32 = ex / exLen;
		if (next.uMax > next.uMin) {
			const same: boolean =
				(absf(next.ux * ux + next.uy * uy) > 0.9999
					&& absf(next.vx * vx + next.vy * vy) > 0.9999)
				|| (absf(next.ux * vx + next.uy * vy) > 0.9999
					&& absf(next.vx * ux + next.vy * uy) > 0.9999);
			if (!same) {
				console.log("void2d: nested rotated Masks use different edge axes");
				x1 = x0;
				y1 = y0;
				supported = false;
			} else {
				const pu0: float32 = tl.x * next.ux + tl.y * next.uy;
				const pu1: float32 = tr.x * next.ux + tr.y * next.uy;
				const pu2: float32 = br.x * next.ux + br.y * next.uy;
				const pu3: float32 = bl.x * next.ux + bl.y * next.uy;
				const pv0: float32 = tl.x * next.vx + tl.y * next.vy;
				const pv1: float32 = tr.x * next.vx + tr.y * next.vy;
				const pv2: float32 = br.x * next.vx + br.y * next.vy;
				const pv3: float32 = bl.x * next.vx + bl.y * next.vy;
				const uMin: float32 = minFour(pu0, pu1, pu2, pu3);
				const uMax: float32 = maxFour(pu0, pu1, pu2, pu3);
				const vMin: float32 = minFour(pv0, pv1, pv2, pv3);
				const vMax: float32 = maxFour(pv0, pv1, pv2, pv3);
				if (uMin > next.uMin) { next.uMin = uMin; }
				if (uMax < next.uMax) { next.uMax = uMax; }
				if (vMin > next.vMin) { next.vMin = vMin; }
				if (vMax < next.vMax) { next.vMax = vMax; }
				if (next.uMax <= next.uMin || next.vMax <= next.vMin) {
					x1 = x0;
					y1 = y0;
				}
			}
		} else {
			const u0: float32 = tl.x * ux + tl.y * uy;
			const u1: float32 = tr.x * ux + tr.y * uy;
			const u2: float32 = br.x * ux + br.y * uy;
			const u3: float32 = bl.x * ux + bl.y * uy;
			const v0: float32 = tl.x * vx + tl.y * vy;
			const v1: float32 = tr.x * vx + tr.y * vy;
			const v2: float32 = br.x * vx + br.y * vy;
			const v3: float32 = bl.x * vx + bl.y * vy;
			next = {
				...next,
				ux: ux, uy: uy, vx: vx, vy: vy,
				uMin: minFour(u0, u1, u2, u3), uMax: maxFour(u0, u1, u2, u3),
				vMin: minFour(v0, v1, v2, v3), vMax: maxFour(v0, v1, v2, v3),
			};
		}
	}
	ctx.clipStack[d] = { ...next, x0: x0, y0: y0, x1: x1, y1: y1 };
	ctx.maskIndices[d] = pushMaskClip(ctx.clipStack[d]);
	ctx.clipDepth = ctx.clipDepth + 1;
	applyClip(d);
	return supported;
}

export function popClip(): void {
	const ctx: DrawContext2D = currentContext();
	if (clipping(ctx)) { ctx.clipDepth = ctx.clipDepth - 1; }
	if (clipping(ctx)) {
		applyClip(ctx.clipDepth - 1);
	} else {
		moveClip(NO_CLIP);
	}
}
