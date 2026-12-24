import { SCOPE_FLOATS, NO_SCOPE } from "../commandFields";
import { MaskClip, ScopeRecord } from "./records";
import { DrawContext2D, activeContext } from "./context";

export function pushScope(record: ScopeRecord): int32 {
	const at: int32 = activeContext.scopeTotal;
	if (at < (activeContext.scopes.length as int32)) {
		activeContext.scopes[at] = record;
	} else {
		activeContext.scopes.push(record);
	}
	activeContext.scopeTotal = at + 1;
	return at;
}

export function resolveScopes(): void {
	const floats: int32 = activeContext.scopeTotal * SCOPE_FLOATS;
	while ((activeContext.scopeValues.length as int32) < floats) {
		activeContext.scopeValues.push(0.0);
	}
	for (let k: int32 = 0; k < activeContext.scopeTotal; k++) {
		const r: ScopeRecord = activeContext.scopes[k];
		const base: int32 = k * SCOPE_FLOATS;
		let x: float32 = r.x;
		let y: float32 = r.y;
		let right: float32 = r.x + r.w;
		let bottom: float32 = r.y + r.h;
		let sx: float32 = r.dx;
		let sy: float32 = r.dy;
		if (r.parent != NO_SCOPE) {
			const up: int32 = r.parent * SCOPE_FLOATS;
			const px: float32 = activeContext.scopeValues[up];
			const py: float32 = activeContext.scopeValues[up + 1];
			x = x + px;
			y = y + py;
			right = right + px;
			bottom = bottom + py;
			const vx: float32 = activeContext.scopeValues[up + 2];
			const vy: float32 = activeContext.scopeValues[up + 3];
			if (vx > x) { x = vx; }
			if (vy > y) { y = vy; }
			if (vx + activeContext.scopeValues[up + 4] < right) {
				right = vx + activeContext.scopeValues[up + 4];
			}
			if (vy + activeContext.scopeValues[up + 5] < bottom) {
				bottom = vy + activeContext.scopeValues[up + 5];
			}
			sx = sx + px;
			sy = sy + py;
		}
		activeContext.scopeValues[base] = sx;
		activeContext.scopeValues[base + 1] = sy;
		activeContext.scopeValues[base + 2] = x;
		activeContext.scopeValues[base + 3] = y;
		activeContext.scopeValues[base + 4] = right > x ? right - x : 0.0;
		activeContext.scopeValues[base + 5] = bottom > y ? bottom - y : 0.0;
	}
}

export function scopeRow(l: DrawContext2D, scope: int32): int32 {
	return scope == NO_SCOPE ? NO_SCOPE : l.scopes[scope].row;
}

export function pushMaskClip(c: MaskClip): int32 {
	const at: int32 = activeContext.maskTotal;
	if (at < (activeContext.masks.length as int32)) {
		activeContext.masks[at] = c;
	} else {
		activeContext.masks.push(c);
	}
	activeContext.maskTotal = at + 1;
	return at;
}

export function maskClipAt(index: int32): MaskClip { return activeContext.masks[index]; }
