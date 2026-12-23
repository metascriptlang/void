// The sort is Unity's (Shaders/Sort.compute @09e812d): blocks of SORT_BLOCK sorted in workgroup memory
// by the bitonic network whose first pass of each step mirrors its partner, then merges of runs twice
// as long each pass, every output found by a binary search along the merge path. Equal keys keep the
// lower slot first, so one input has one order.

import { Column, Word } from "../simBlocks";
import { SORT_BLOCK, SimInput } from "../gpuExecutor";
import { Counter } from "../stepBindings";
import {
	Vec3u, Vec4f, access, atomicLoad, binding, builtin, min, workgroupBarrier,
} from "../../shader/std";
import { asCount } from "./shared";

const LAST_KEY: float32 = 3.4028234e38;
const SORT_THREADS: int32 = 128;
const PAIRS_PER_THREAD: int32 = 4;

export struct SortParams {
	// x the alive list's counter, y the length of the runs a merge joins, zw unused.
	shape: Vec4f;
}

export struct SortInput {
	@builtin(localInvocationIndex) local: uint32;
	@builtin(workgroupId) group: Vec3u;
}

export struct SortBindings {
	@binding(0) params: SortParams;
	@binding(0) @access(read_write) counters: Counter[];
	@binding(1) @access(read_write) keys: Column[];
	@binding(2) @access(read_write) slots: Word[];
}

let blockKeys: float32[SORT_BLOCK];
let blockSlots: uint32[SORT_BLOCK];

function before(keyA: float32, slotA: uint32, keyB: float32, slotB: uint32): boolean {
	return keyA < keyB || (keyA == keyB && slotA < slotB);
}

export function simSortBlocksCs(input: SortInput, b: SortBindings): void {
	const count = atomicLoad(b.counters[b.params.shape.x as int32].v);
	const first = input.group.x * 1024;
	for (let i: uint32 = 0; i < 8; i++) {
		const at = input.local + i * 128;
		const inside = first + at < count;
		blockKeys[at] = LAST_KEY;
		blockSlots[at] = 0xFFFFFFFF;
		if (inside) {
			blockKeys[at] = b.keys[first + at].v;
			blockSlots[at] = b.slots[first + at].v;
		}
	}
	workgroupBarrier();
	for (let step: uint32 = 1; step < 1024; step = step * 2) {
		for (let half: uint32 = step; half > 0; half = half / 2) {
			for (let i: uint32 = 0; i < 4; i++) {
				const pair = input.local + i * 128;
				const low = pair % half;
				const a = 2 * pair - low;
				const c = half == step ? a + 2 * (step - low) - 1 : a + half;
				const keyA = blockKeys[a];
				const keyC = blockKeys[c];
				const slotA = blockSlots[a];
				const slotC = blockSlots[c];
				if (before(keyC, slotC, keyA, slotA)) {
					blockKeys[a] = keyC;
					blockKeys[c] = keyA;
					blockSlots[a] = slotC;
					blockSlots[c] = slotA;
				}
			}
			workgroupBarrier();
		}
	}
	for (let i: uint32 = 0; i < 8; i++) {
		const at = input.local + i * 128;
		if (first + at < count) {
			b.keys[first + at].v = blockKeys[at];
			b.slots[first + at].v = blockSlots[at];
		}
	}
}

export struct MergeBindings {
	@binding(0) params: SortParams;
	@binding(0) @access(read_write) counters: Counter[];
	@binding(1) @access(read) keys: Column[];
	@binding(2) @access(read) slots: Word[];
	@binding(3) @access(read_write) mergedKeys: Column[];
	@binding(4) @access(read_write) mergedSlots: Word[];
}

export function simMergeCs(input: SimInput, b: MergeBindings): void {
	const k = input.id.x;
	const count = atomicLoad(b.counters[b.params.shape.x as int32].v);
	if (k >= count) { return; }
	const run = asCount(b.params.shape.y);
	const left = k / (run * 2) * (run * 2);
	const right = min(left + run, count);
	const end = min(right + run, count);
	const reach = k - left;
	const lefts = right - left;
	const rights = end - right;
	let low: uint32 = 0;
	if (reach > rights) { low = reach - rights; }
	let high = min(reach, lefts);
	for (let i = 0; i < 32; i++) {
		if (low >= high) { break; }
		const middle = (low + high) / 2;
		const l = left + middle;
		const r = right + (reach - 1 - middle);
		if (before(b.keys[r].v, b.slots[r].v, b.keys[l].v, b.slots[l].v)) { high = middle; } else { low = middle + 1; }
	}
	const l = left + low;
	const r = right + (reach - low);
	let from = r;
	if (l < right) {
		if (r >= end) { from = l; } else if (!before(b.keys[r].v, b.slots[r].v, b.keys[l].v, b.slots[l].v)) { from = l; }
	}
	b.mergedKeys[k].v = b.keys[from].v;
	b.mergedSlots[k].v = b.slots[from].v;
}
