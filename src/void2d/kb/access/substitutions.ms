import { offsetAt } from "./offsets";

export function kbGetSequence(
	m: Readonly<Span<uint8>>,
	subst: int64,
	index: int64,
): int64 {
	return offsetAt(m, subst, subst + 6, index);
}

export function kbGetAlternateSet(
	m: Readonly<Span<uint8>>,
	subst: int64,
	index: int64,
): int64 {
	return offsetAt(m, subst, subst + 6, index);
}

export function kbGetLigatureSet(
	m: Readonly<Span<uint8>>,
	subst: int64,
	index: int64,
): int64 {
	return offsetAt(m, subst, subst + 6, index);
}

export function kbGetLigature(
	m: Readonly<Span<uint8>>,
	set: int64,
	index: int64,
): int64 {
	return offsetAt(m, set, set + 2, index);
}
