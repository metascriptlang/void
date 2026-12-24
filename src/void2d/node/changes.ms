import { DrawKind, Changed } from "./records";
import { NO_SLOT, Scene2D } from "./store";
import { markChanged } from "./nodeRef";

export function retryRefused(this s: Scene2D): void {
	while ((s.retry.length as int32) > 0) { s.markChanged(s.retry.pop(), Changed.Text); }
}

export function refreshOrder(this s: Scene2D): void {
	if (!s.structureChanged) { return; }
	for (let p: int32 = 0; p < (s.order.length as int32); p++) {
		s.slots[s.order[p]] = NO_SLOT;
	}
	while ((s.order.length as int32) > 0) { s.order.pop(); }
	while ((s.orderEnd.length as int32) > 0) { s.orderEnd.pop(); }
	s.stack.push(s.root);
	while ((s.stack.length as int32) > 0) {
		const i: int32 = s.stack.pop();
		s.slots[i] = s.order.length as int32;
		s.order.push(i);
		s.orderEnd.push(0);
		for (let k: int32 = (s.children[i].length as int32) - 1; k >= 0; k--) {
			s.stack.push(s.children[i][k]);
		}
	}
	for (let p: int32 = (s.order.length as int32) - 1; p >= 0; p--) {
		const i: int32 = s.order[p];
		const count: int32 = s.children[i].length as int32;
		s.orderEnd[p] = count > 0 ? s.orderEnd[s.slots[s.children[i][count - 1]]] : p + 1;
	}
	s.orderBuilds = s.orderBuilds + 1;
	let kept: int32 = 0;
	for (let k: int32 = 0; k < (s.waiting.length as int32); k++) {
		const i: int32 = s.waiting[k];
		if (s.slots[i] != NO_SLOT) {
			s.dirty.push(i);
		} else {
			s.waiting[kept] = i;
			kept = kept + 1;
		}
	}
	s.waiting.length = kept;
}

// Takes the rows outside the tree off the dirty list, so the frame about to be drawn, which does
// not visit them, does not clear their marks either.
export function parkOutside(this s: Scene2D): void {
	let kept: int32 = 0;
	for (let k: int32 = 0; k < (s.dirty.length as int32); k++) {
		const i: int32 = s.dirty[k];
		if (s.slots[i] != NO_SLOT) {
			s.dirty[kept] = i;
			kept = kept + 1;
			continue;
		}
		s.waiting.push(i);
		if (s.kinds[i] === DrawKind.TileGroup) { s.settleTiles(i); }
	}
	s.dirty.length = kept;
}

export function clearChanges(this s: Scene2D): void {
	while ((s.dirty.length as int32) > 0) {
		const i: int32 = s.dirty.pop();
		s.changed[i] = 0 as BitSet<Changed>;
		if (s.kinds[i] === DrawKind.TileGroup) { s.settleTiles(i); }
	}
	s.structureChanged = false;
	s.frameOwed = false;
}

export function settleTiles(this s: Scene2D, i: int32): void {
	const p: int32 = s.payloads[i];
	s.tileGroups[p].reshaped = false;
	while ((s.tileEdits[p].length as int32) > 0) { s.tileEdits[p].pop(); }
}
