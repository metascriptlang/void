import { kbU16 } from "../blob";

@inline export function offsetAt(
	m: Readonly<Span<uint8>>,
	base: int64,
	offsets: int64,
	index: int64,
): int64 {
	return base + m.kbU16(offsets + index * 2);
}

@inline export function optionalOffsetAt(
	m: Readonly<Span<uint8>>,
	base: int64,
	offsets: int64,
	index: int64,
): int64 {
	const offset = m.kbU16(offsets + index * 2);
	return offset != 0 ? base + offset : 0;
}
