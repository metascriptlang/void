import { Table } from "./face";

// A bounds-checked window onto the font bytes; a read past the end sets `bad` and returns 0.
export class Rd {
	readonly p: uint8[];
	base: int64;
	n: int64;
	bad: boolean = false;

	constructor(p: uint8[], base: int64, n: int64) {
		this.p = p;
		this.base = base;
		this.n = n;
	}
}

@inline export function rd8(s: Rd, at: int64): int32 {
	if (at < 0 || at >= s.n) {
		s.bad = true;
		return 0;
	}
	return s.p[(s.base + at) as int32] as int32;
}

@inline export function rd16(s: Rd, at: int64): int32 {
	if (at < 0 || at > s.n || s.n - at < 2) {
		s.bad = true;
		return 0;
	}
	const i = (s.base + at) as int32;
	return ((s.p[i] as int32) << 8) | (s.p[i + 1] as int32);
}

export function rdI16(s: Rd, at: int64): int32 {
	const v = rd16(s, at);
	return v >= 32768 ? v - 65536 : v;
}

export function rdI8(s: Rd, at: int64): int32 {
	const v = rd8(s, at);
	return v >= 128 ? v - 256 : v;
}

@inline export function rd32(s: Rd, at: int64): int64 {
	if (at < 0 || at > s.n || s.n - at < 4) {
		s.bad = true;
		return 0;
	}
	const i = (s.base + at) as int32;
	return (
		((s.p[i] as int64) << 24) |
		((s.p[i + 1] as int64) << 16) |
		((s.p[i + 2] as int64) << 8) |
		(s.p[i + 3] as int64)
	);
}

// The first of `count` records, `stride` bytes apart from `at`, whose leading uint16 is not below
// `key`; the records are sorted by it.
export function firstNotBelow(
	s: Rd,
	at: int64,
	stride: int64,
	count: int64,
	key: int32,
): int64 {
	let lo: int64 = 0;
	let hi: int64 = count;
	while (lo < hi) {
		const mid = (lo + hi) / 2;
		if (rd16(s, at + stride * mid) < key) {
			lo = mid + 1;
		} else {
			hi = mid;
		}
	}
	return lo;
}

export function tableSpan(bytes: uint8[], t: Table): Rd {
	return new Rd(bytes, t.offset, t.length);
}

export function int32Of(v: int64): int32 {
	return (((v & 0xFFFFFFFF) ^ 0x80000000) - 0x80000000) as int32;
}
