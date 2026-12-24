import { Scene2D, Scroll2D } from "../node";
import { DrawContext2D, NO_DEPTH, RoundClip, NO_ROUND_CLIP } from "../displayList";
import { pushRoundedClip, roundClipOf, currentRenderScale, enterScope } from "../draw";
import { Vec2, Transform2D, vec2 } from "../types";
import { localBounds } from "./extents";

export function pushMask(s: Scene2D, i: int32): boolean {
	const world = s.worlds[i];
	const lb = localBounds(s, i, false);
	const tl: Vec2 = vec2(lb.xMin, lb.yMin) * world;
	const tr: Vec2 = vec2(lb.xMax, lb.yMin) * world;
	const bl: Vec2 = vec2(lb.xMin, lb.yMax) * world;
	const round: RoundClip = s.maskRounded(i)
		? roundClipOf(
			tl, tr, bl, lb.xMax - lb.xMin, lb.yMax - lb.yMin, s.scrolls[s.payloads[i]].radii)
		: NO_ROUND_CLIP;
	return pushRoundedClip(tl, tr, vec2(lb.xMax, lb.yMax) * world, bl, round);
}

export function snappedShift(v: float32, scale: float32): float32 {
	if (scale <= 0.0) { return v; }
	return (Math.round((v * scale) as float64) as float32) / scale;
}

export function scopeShift(s: Scene2D, i: int32, world: Transform2D): Vec2 {
	const sc: Scroll2D = s.scrolls[s.payloads[i]];
	return vec2(-sc.x * world.a, -sc.y * world.d);
}

function localShift(s: Scene2D, i: int32, scale: float32): Vec2 {
	const by: Vec2 = scopeShift(s, i, s.worlds[i]);
	return vec2(snappedShift(by.x, scale), snappedShift(by.y, scale));
}

export function enterScopeOf(s: Scene2D, i: int32): void {
	const world = s.worlds[i];
	const lb = localBounds(s, i, false);
	const by: Vec2 = localShift(s, i, currentRenderScale());
	enterScope(
		i,
		vec2(lb.xMin, lb.yMin) * world,
		vec2(lb.xMax, lb.yMin) * world,
		vec2(lb.xMax, lb.yMax) * world,
		vec2(lb.xMin, lb.yMax) * world,
		by.x,
		by.y,
	);
}

export function refreshScopes(this s: Scene2D): void {
	const l: DrawContext2D = s.view.context;
	for (let k: int32 = 0; k < l.scopeTotal; k++) {
		const r = l.scopes[k];
		if (r.depth != NO_DEPTH) {
			l.scopes[k] = { ...r, depth: s.depths[r.row] };
			continue;
		}
		const by: Vec2 = k == l.cameraScope ? s.view.viewShift : localShift(s, r.row, r.scale);
		l.scopes[k] = { ...r, dx: by.x, dy: by.y };
	}
}
