import {
	DOOR_BUFFER_INDEX, DOOR_BUFFER_VERTEX, doorUpdateBufferOf, doorUpdateBufferRangeOf,
} from "../../gpu/doorGpu.ms";
import { INITIAL_BUFFER_BYTES, INITIAL_INDEX_BYTES, growthTarget } from "../coverage";
import { UI_STRIDE, UI_WORDS } from "../instanceLayout";
import { frame } from "./frame";
import { fail } from "./command";
import { retireBuffer, closeBuffer, makeBuffer } from "./buffers";
import { replay } from "./input";
import { releaseContext } from "./contexts";

export const LIST_VERTEX: int32 = 0;
export const LIST_SPRITE: int32 = 1;
export const LIST_UI: int32 = 2;
const LIST_SLOT: int32 = 3;
export const LIST_INDEX: int32 = 4;
const LIST_BUFFERS: int32 = 5;

export class DisplayList {
	buf: uint32[] = [0, 0, 0, 0, 0];
	cap: int32[] = [0, 0, 0, 0, 0];
	slots: Vec<float32> = [];
	updatedFrame: int32 = -1;
	stale: boolean = false;
}

const lists: DisplayList[] = [];

export function reserveList(id: int32): void {
	while ((lists.length as int32) <= id) { lists.push(new DisplayList()); }
}

export function listAt(id: int32): DisplayList {
	if (id >= (lists.length as int32)) { fail(`void2d: list ${id} was never issued`); }
	return lists[id];
}

export function void2dReleaseList(id: int32): void {
	if (id < 0) { fail(`void2d: cannot release list ${id} — invalid id`); }
	releaseContext(id);
	if (id >= (lists.length as int32)) { return; }
	const l: DisplayList = lists[id];
	for (let i: int32 = 0; i < LIST_BUFFERS; i++) {
		if (l.buf[i] != 0) { closeBuffer(l.buf[i]); }
	}
	lists[id] = new DisplayList();
}

export function forgetLists(): void {
	for (const l of lists) {
		for (let which: int32 = 0; which < LIST_BUFFERS; which++) {
			l.buf[which] = 0;
			l.cap[which] = 0;
		}
		l.stale = true;
	}
}

export function ensureListBuffer(l: DisplayList, which: int32, bytes: int32): boolean {
	if (l.buf[which] != 0 && bytes <= l.cap[which]) { return true; }
	const indices: boolean = which == LIST_INDEX;
	const want: int32 = growthTarget(
		l.cap[which], bytes, indices ? INITIAL_INDEX_BYTES : INITIAL_BUFFER_BYTES,
	);
	if (want == 0) { return false; }
	if (l.buf[which] != 0 && !retireBuffer(l.buf[which])) { return false; }
	l.buf[which] = makeBuffer(
		indices ? DOOR_BUFFER_INDEX : DOOR_BUFFER_VERTEX, want, "display list",
	);
	l.cap[which] = want;
	return true;
}

export function writeListBuffer<T>(l: DisplayList, which: int32, data: Readonly<Span<T>>): boolean {
	const bytes: int64 = (data.length as int64) * (sizeof(T) as int64);
	if (bytes == 0) { return true; }
	if (!ensureListBuffer(l, which, bytes as int32)) { return false; }
	if (doorUpdateBufferOf(l.buf[which], data) == 0) { return false; }
	frame.uploads++;
	frame.uploadBytes += bytes as int32;
	return true;
}

let uiRangeOrder: Vec<int32> = [];

// Two dirty ranges closer than this many instances upload as one write: a write costs a staging
// buffer and a blit on Metal (3.3 us measured), the clean instances between copy in well under one.
const UI_RANGE_MERGE_GAP: int32 = 32;

export function writeUiRanges(
	l: DisplayList, uiInstances: Readonly<Span<uint32>>, ranges: Readonly<Span<int32>>,
	count: int32, uiCount: int32,
): boolean {
	uiRangeOrder.length = 0;
	for (let r: int32 = 0; r < count; r++) {
		let at: int32 = uiRangeOrder.length as int32;
		uiRangeOrder.push(r);
		while (at > 0 && ranges[uiRangeOrder[at - 1] * 2] > ranges[r * 2]) {
			uiRangeOrder[at] = uiRangeOrder[at - 1];
			at--;
		}
		uiRangeOrder[at] = r;
	}
	let r: int32 = 0;
	while (r < count) {
		const from: int32 = ranges[uiRangeOrder[r] * 2];
		let to: int32 = ranges[uiRangeOrder[r] * 2 + 1];
		r++;
		while (r < count && ranges[uiRangeOrder[r] * 2] <= to + UI_RANGE_MERGE_GAP) {
			to = Math.max(to, ranges[uiRangeOrder[r] * 2 + 1]);
			r++;
		}
		to = Math.min(to, uiCount);
		if (from >= to) { continue; }
		const words = uiInstances[from * UI_WORDS..to * UI_WORDS];
		if (doorUpdateBufferRangeOf(l.buf[LIST_UI], (from * UI_STRIDE) as int64, words) == 0) {
			return false;
		}
		frame.uploads++;
		frame.uploadBytes += (to - from) * UI_STRIDE;
	}
	return true;
}

// A retained list keeps its slot stream in its own buffer and rewrites it only when the slots
// differ from the ones it holds, so a clean frame uploads nothing.
export function writeListSlots(l: DisplayList, sprites: int32, stale: boolean): boolean {
	let same: boolean = !stale && l.buf[LIST_SLOT] != 0 && (l.slots.length as int32) == sprites;
	for (let i: int32 = 0; same && i < sprites; i++) { same = l.slots[i] == replay.slots[i]; }
	if (!same) {
		if (!writeListBuffer(l, LIST_SLOT, replay.slots[0..sprites])) { return false; }
		l.slots.length = 0;
		for (let i: int32 = 0; i < sprites; i++) { l.slots.push(replay.slots[i]); }
	}
	replay.sources.slot = l.buf[LIST_SLOT];
	replay.sources.slotBase = 0;
	return true;
}
