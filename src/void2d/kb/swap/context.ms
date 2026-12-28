import { kbBoundsFail, kbSwapArray16, kbSwapArray32 } from "../blob";

const OPERATIONS_PER_BYTE: int64 = 64;
const LEAST_OPERATIONS: int64 = 16384;

// HarfBuzz's bound on tables whose counts nest and overlap (hb-sanitize.hh, max_ops), for one load.
export class KbLoadBudget {
	private left: int64;

	constructor(tableBytes: int64) {
		this.left = Math.max(tableBytes * OPERATIONS_PER_BYTE, LEAST_OPERATIONS);
	}

	spend(operations: int64): void {
		this.left -= operations + 1;
		if (this.left < 0) {
			throw kbBoundsFail("more work than the size of the font's tables allows", operations);
		}
	}
}

export class KbSwapContext {
	budget: KbLoadBudget;
	fileEnd: int64 = 0;
	pointers: uint32[] = [];
	pointerCapacity: int64 = 0;
	pointerCount: int64 = 0;
	error: boolean = false;

	constructor(budget: KbLoadBudget) {
		this.budget = budget;
	}
}

export function kbNewSwapContext(
	fileEnd: int64,
	pointerCapacity: int64,
	budget: KbLoadBudget,
): KbSwapContext {
	const context = new KbSwapContext(budget);
	context.fileEnd = fileEnd;
	context.pointers = new Array<uint32>(pointerCapacity as int32);
	context.pointerCapacity = pointerCapacity;
	return context;
}

export function kbSwapArray16Context(
	m: Span<uint8>,
	c: KbSwapContext,
	at: int64,
	count: int64,
): boolean {
	c.budget.spend(count);
	const ok = m.kbSwapArray16(at, count, c.fileEnd);
	if (!ok) {
		c.error = true;
	}
	return ok;
}

export function kbSwapArray32Context(
	m: Span<uint8>,
	c: KbSwapContext,
	at: int64,
	count: int64,
): boolean {
	c.budget.spend(count);
	const ok = m.kbSwapArray32(at, count, c.fileEnd);
	if (!ok) {
		c.error = true;
	}
	return ok;
}

export function kbSwapCountedArray16(m: Span<uint8>, c: KbSwapContext, at: int64): void {
	m.kbSwapU16At(at);
	kbSwapArray16Context(m, c, at + 2, m.kbUn16(at));
}

function lowerBound(c: KbSwapContext, pointer: int64): int64 {
	let index: int64 = 0;
	let count = c.pointerCount;
	while (count > 0) {
		const half = count / 2;
		if ((c.pointers[index + half] as int64) < pointer) {
			index += half + 1;
			count -= half + 1;
		} else {
			count = half;
		}
	}
	return index;
}

export function kbAlreadyVisited(c: KbSwapContext, pointer: int64): boolean {
	if (pointer == 0 || c.error) {
		return true;
	}
	c.budget.spend(0);
	const pointer32 = pointer & 0xFFFFFFFF;
	const index = lowerBound(c, pointer32);
	if (index < c.pointerCount && (c.pointers[index] as int64) == pointer32) {
		return true;
	}
	if (c.pointerCount < c.pointerCapacity) {
		for (let grow = c.pointerCount; grow > index; grow--) {
			c.pointers[grow] = c.pointers[grow - 1];
		}
		c.pointers[index] = pointer32 as uint32;
		c.pointerCount += 1;
	}
	return false;
}
