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

export function kbAlreadyVisited(c: KbSwapContext, pointer: int64): boolean {
	let result = pointer == 0 || c.error;
	if (!result) {
		const pointer32 = pointer & 0xFFFFFFFF;
		let index: int64 = 0;
		if (c.pointerCount != 0) {
			let pointerCount = c.pointerCount;
			while (pointerCount > 1) {
				const halfCount = pointerCount / 2;
				index =
					(c.pointers[index + halfCount - 1] as int64) < pointer32
						? index + halfCount
						: index;
				pointerCount -= halfCount;
			}
			result = pointer32 == (c.pointers[index] as int64);
		}
		if (!result && c.pointerCount < c.pointerCapacity) {
			while (
				index < c.pointerCount && (c.pointers[index] as int64) < pointer32
			) {
				index++;
			}
			for (let grow = c.pointerCount; grow > index; grow--) {
				c.pointers[grow] = c.pointers[grow - 1];
			}
			c.pointers[index] = pointer32 as uint32;
			c.pointerCount += 1;
		}
	}
	return result;
}
