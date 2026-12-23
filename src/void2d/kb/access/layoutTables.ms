import { KB_LOOKUP_FLAG_USE_MARK_FILTERING_SET, kbBoundsFail, kbU16, kbU32 } from "../blob";
import { offsetAt } from "./offsets";

export struct KbTaggedPointer {
	tag: int64;
	at: int64;
}

export struct KbUnpackedLookup {
	subtableOffsets: int64;
	markFilteringSet: int64;
	type: int32;
	flags: int32;
	subtableCount: int32;
}

function taggedRecord(
	m: Readonly<Span<uint8>>,
	base: int64,
	records: int64,
	index: int64,
): KbTaggedPointer {
	const record = records + index * 6;
	return { tag: m.kbU32(record), at: base + m.kbU16(record + 4) };
}

function markFilteringSet(m: Readonly<Span<uint8>>, gdef: int64, index: int64): int64 {
	if (gdef == 0 || m.kbU16(gdef + 12) == 0) {
		return 0;
	}
	const markGlyphSets = gdef + m.kbU16(gdef + 12);
	return m.kbU16(markGlyphSets + 2) > index
		? markGlyphSets + m.kbU32(markGlyphSets + 4 + index * 4)
		: 0;
}

export function kbUnpackLookup(
	m: Readonly<Span<uint8>>,
	gdef: int64,
	lookup: int64,
): KbUnpackedLookup {
	const flags = m.kbU16(lookup + 2);
	const subtableOffsets = lookup + 6;
	const subtableCount = m.kbU16(lookup + 4);
	const usesFilteringSet = (flags & KB_LOOKUP_FLAG_USE_MARK_FILTERING_SET) != 0;
	return {
		subtableOffsets,
		markFilteringSet: usesFilteringSet
			? markFilteringSet(m, gdef, m.kbU16(subtableOffsets + (subtableCount as int64) * 2))
			: 0,
		type: m.kbU16(lookup),
		flags,
		subtableCount,
	};
}

export function kbGetScript(
	m: Readonly<Span<uint8>>,
	list: int64,
	index: int64,
): KbTaggedPointer {
	return taggedRecord(m, list, list + 2, index);
}

export function kbGetDefaultLangsys(
	m: Readonly<Span<uint8>>,
	script: int64,
): int64 {
	const offset = m.kbU16(script);
	return offset != 0 ? script + offset : 0;
}

export function kbGetLangsys(
	m: Readonly<Span<uint8>>,
	script: int64,
	index: int64,
): KbTaggedPointer {
	return taggedRecord(m, script, script + 4, index);
}

export function kbGetFeature(
	m: Readonly<Span<uint8>>,
	list: int64,
	index: int64,
): KbTaggedPointer {
	return taggedRecord(m, list, list + 2, index);
}

export function kbGetLookupList(
	m: Readonly<Span<uint8>>,
	gsubGpos: int64,
): int64 {
	return gsubGpos != 0 ? gsubGpos + m.kbU16(gsubGpos + 8) : 0;
}

export function kbGetLookup(
	m: Readonly<Span<uint8>>,
	list: int64,
	index: int64,
): int64 {
	if (list == 0) {
		throw kbBoundsFail("lookup list is missing", index);
	}
	return offsetAt(m, list, list + 2, index);
}

export function kbLookupBeginsWithCoverage(
	gpos: boolean,
	lookupType: int32,
	format: int32,
): boolean {
	return gpos ? lookupType != 9 && format != 3 : lookupType != 7 && format != 3;
}
