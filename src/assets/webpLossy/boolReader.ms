// RFC 6386 §7.
// Copyright 2010 Google Inc., under libwebp-COPYING.txt.

const LOG2_RANGE: readonly int32[] = [
	7, 6, 6, 5, 5, 5, 5, 4, 4, 4, 4, 4, 4, 4, 4, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3,
	2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2,
	2, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
	1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
	1, 1, 1, 0,
];

const NEW_RANGE: readonly uint32[] = [
	127, 127, 191, 127, 159, 191, 223, 127, 143, 159, 175, 191, 207, 223, 239, 127, 135, 143, 151,
	159, 167, 175, 183, 191, 199, 207, 215, 223, 231, 239, 247, 127, 131, 135, 139, 143, 147, 151,
	155, 159, 163, 167, 171, 175, 179, 183, 187, 191, 195, 199, 203, 207, 211, 215, 219, 223, 227,
	231, 235, 239, 243, 247, 251, 127, 129, 131, 133, 135, 137, 139, 141, 143, 145, 147, 149, 151,
	153, 155, 157, 159, 161, 163, 165, 167, 169, 171, 173, 175, 177, 179, 181, 183, 185, 187, 189,
	191, 193, 195, 197, 199, 201, 203, 205, 207, 209, 211, 213, 215, 217, 219, 221, 223, 225, 227,
	229, 231, 233, 235, 237, 239, 241, 243, 245, 247, 249, 251, 253, 127,
];

export class BitReader {
	bytes: uint8[];
	pos: int32;
	end: int32;
	value: uint32 = 0;
	range: uint32 = 254;
	bits: int32 = -8;
	eof: boolean = false;

	constructor(bytes: uint8[], start: int32, size: int32) {
		this.bytes = bytes;
		this.pos = start;
		this.end = start + size;
	}
}

function load(this br: BitReader): void {
	const at = br.pos;
	if (at + 3 <= br.end) {
		const bytes = br.bytes;
		br.value = (br.value << 24) | ((bytes[at] as uint32) << 16)
			| ((bytes[at + 1] as uint32) << 8) | (bytes[at + 2] as uint32);
		br.bits += 24;
		br.pos = at + 3;
	} else if (at < br.end) {
		br.value = (br.value << 8) | (br.bytes[at] as uint32);
		br.bits += 8;
		br.pos = at + 1;
	} else if (!br.eof) {
		br.value = br.value << 8;
		br.bits += 8;
		br.eof = true;
	} else {
		br.bits = 0;
	}
}

// RFC 6386 §7.2: the value stays below the range, so a first byte of 0xFF is refused.
export function start(this br: BitReader): boolean {
	br.load();
	return (br.value >> (br.bits as uint32)) <= br.range;
}

@inline
export function getBit(this br: BitReader, prob: uint8): int32 {
	let range = br.range;
	if (br.bits < 0) { br.load(); }
	const pos = br.bits as uint32;
	const split = (range * (prob as uint32)) >> 8;
	let bit: int32 = 0;
	if ((br.value >> pos) > split) {
		range -= split + 1;
		br.value -= (split + 1) << pos;
		bit = 1;
	} else {
		range = split;
	}
	if (range <= 0x7E) {
		br.bits -= LOG2_RANGE[range as int32];
		range = NEW_RANGE[range as int32];
	}
	br.range = range;
	return bit;
}

@inline
export function getSigned(this br: BitReader, v: int32): int32 {
	if (br.bits < 0) { br.load(); }
	const pos = br.bits as uint32;
	const split = br.range >> 1;
	const negative = (br.value >> pos) > split;
	br.bits -= 1;
	if (negative) {
		br.range -= 1;
		br.value -= (split + 1) << pos;
	}
	br.range = br.range | 1;
	return negative ? -v : v;
}

export function getFlag(this br: BitReader): boolean {
	return br.getBit(0x80) != 0;
}

export function getValue(this br: BitReader, bits: int32): int32 {
	let v: int32 = 0;
	for (let i: int32 = 0; i < bits; i++) { v = (v << 1) | br.getBit(0x80); }
	return v;
}

export function getSignedValue(this br: BitReader, bits: int32): int32 {
	const value = br.getValue(bits);
	return br.getFlag() ? -value : value;
}

export function getOptionalSigned(this br: BitReader, bits: int32): int32 {
	return br.getFlag() ? br.getSignedValue(bits) : 0;
}
