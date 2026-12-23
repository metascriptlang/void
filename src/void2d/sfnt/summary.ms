export struct Summary {
	cmap: uint8[];
	length: int64;
	index: int64;
	sequences: int64;
	flags: int32;
}

export function fits(this s: Summary, at: int64, n: int64): boolean {
	return at <= s.length && n <= s.length - at;
}

export function u8(this s: Summary, at: int64): int64 {
	return s.fits(at, 1) ? (s.cmap[at] as int64) : 0;
}

export function u16(this s: Summary, at: int64): int64 {
	if (!s.fits(at, 2)) { return 0; }
	return ((s.cmap[at] as int64) << 8) | (s.cmap[at + 1] as int64);
}

export function i16(this s: Summary, at: int64): int64 {
	const v = s.u16(at);
	return v >= 0x8000 ? v - 0x10000 : v;
}

export function u24(this s: Summary, at: int64): int64 {
	if (!s.fits(at, 3)) { return 0; }
	return ((s.cmap[at] as int64) << 16) | ((s.cmap[at + 1] as int64) << 8) |
		(s.cmap[at + 2] as int64);
}

export function u32(this s: Summary, at: int64): int64 {
	if (!s.fits(at, 4)) { return 0; }
	return ((s.cmap[at] as int64) << 24) | ((s.cmap[at + 1] as int64) << 16) |
		((s.cmap[at + 2] as int64) << 8) | (s.cmap[at + 3] as int64);
}
