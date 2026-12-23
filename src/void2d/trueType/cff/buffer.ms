import { Buf, newBuf, u8At } from "../fontInfo";

export function get8(this ref b: Buf): int32 {
	if (b.cursor >= b.size) {
		return 0;
	}
	const value = b.data.u8At(b.base + (b.cursor as int64));
	b.cursor += 1;
	return value;
}

export function peek8(this b: Buf): int32 {
	if (b.cursor >= b.size) {
		return 0;
	}
	return b.data.u8At(b.base + (b.cursor as int64));
}

export function seekTo(this ref b: Buf, offset: int64): void {
	b.cursor =
		(offset > (b.size as int64) || offset < 0) ? b.size : (offset as int32);
}

export function skip(this ref b: Buf, offset: int32): void {
	b.seekTo((b.cursor as int64) + (offset as int64));
}

// stbtt__buf_get: n big-endian bytes as an unsigned value.
export function getBytes(this ref b: Buf, n: int32): int64 {
	let value: int64 = 0;
	for (let i: int32 = 0; i < n; i++) {
		value = ((value << 8) | (b.get8() as int64)) & 0xFFFFFFFF;
	}
	return value;
}

export function get16(this ref b: Buf): int32 {
	return b.getBytes(2) as int32;
}

export function range(this b: Buf, offset: int32, size: int32): Buf {
	if (offset < 0 || size < 0 || offset > b.size || size > b.size - offset) {
		return newBuf(b.data);
	}
	return {
		data: b.data,
		base: b.base + (offset as int64),
		size: size,
		cursor: 0,
	};
}
