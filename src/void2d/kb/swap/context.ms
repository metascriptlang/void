import { kbSwapArray16, kbSwapArray32 } from "../blob";

export class KbSwapContext {
	fileEnd: int64 = 0;
	pointers: uint32[] = [];
	pointerCapacity: int64 = 0;
	pointerCount: int64 = 0;
	error: boolean = false;
}

export function kbNewSwapContext(
	fileEnd: int64,
	pointerCapacity: int64,
): KbSwapContext {
	const context = new KbSwapContext();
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
	const ok = m.kbSwapArray32(at, count, c.fileEnd);
	if (!ok) {
		c.error = true;
	}
	return ok;
}

// A count at `at` and the u16s after it. Callers read the count again from the table, because what
// they swap next may overlap it in a broken font.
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
