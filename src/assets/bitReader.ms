// Copyright 2010 Google Inc., under libwebp-COPYING.txt.

// Bits from the lowest of each byte. Reads past the end give zeros. libwebp's 64-bit window takes a
// stream shorter than itself as `least` bytes long, which has ended only once those are spent.
export class BitReader {
	bytes: uint8[];
	pos: int32;
	end: int32;
	limit: int32;
	value: uint32 = 0;
	bits: int32 = 0;

	constructor(bytes: uint8[], start: int32, size: int32, least: int32 = 0) {
		this.bytes = bytes;
		this.pos = start;
		this.end = start + size;
		this.limit = start + Math.max(size, least);
	}
}

@inline
export function fill(this br: BitReader): void {
	while (br.bits <= 24) {
		if (br.pos < br.end) {
			br.value = br.value | ((br.bytes[br.pos] as uint32) << (br.bits as uint32));
		}
		br.pos++;
		br.bits += 8;
	}
}

@inline
export function consume(this br: BitReader, count: int32): void {
	br.value = br.value >> (count as uint32);
	br.bits -= count;
}

@inline
export function ended(this br: BitReader): boolean {
	return br.pos > br.limit && (br.pos - br.limit) * 8 > br.bits;
}

// At most 24.
@inline
export function readBits(this br: BitReader, count: int32): int32 {
	if (br.bits < count) { br.fill(); }
	const v = (br.value & (((1 as uint32) << (count as uint32)) - 1)) as int32;
	br.consume(count);
	return v;
}
