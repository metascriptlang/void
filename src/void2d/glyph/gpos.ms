import {
	FontInfo,
	getCoverageIndex,
	getGlyphClass,
	i16At,
	u16At,
	u32At,
} from "../trueType";
import { hasTag } from "../trueType/fontInfo";

const MAX_KERN_LOOKUPS: int32 = 32;

function bitCount(value: int32): int32 {
	let v = value;
	let n: int32 = 0;
	while (v != 0) {
		n += v & 1;
		v = v >> 1;
	}
	return n;
}

function pickScript(data: Readonly<Span<uint8>>, scriptList: int64): int64 {
	const count = data.u16At(scriptList);
	let latn: int64 = -1;
	for (let i: int32 = 0; i < count; i++) {
		const record: int64 = scriptList + 2 + 6 * (i as int64);
		if (data.hasTag(record, "DFLT")) {
			return scriptList + data.u16At(record + 4);
		}
		if (data.hasTag(record, "latn")) {
			latn = scriptList + data.u16At(record + 4);
		}
	}
	if (latn >= 0) {
		return latn;
	}
	return count > 0 ? scriptList + data.u16At(scriptList + 6) : -1;
}

function addKernLookup(ref lookups: int32[], lookup: int32): void {
	if (lookups.includes(lookup)) {
		return;
	}
	if ((lookups.length as int32) == MAX_KERN_LOOKUPS) {
		console.error(
			`void2d: more than ${MAX_KERN_LOOKUPS} GPOS kern lookups; the rest are ignored`,
		);
		return;
	}
	lookups.push(lookup);
	let at: int32 = (lookups.length as int32) - 1;
	while (at > 0 && lookups[at - 1] > lookup) {
		lookups[at] = lookups[at - 1];
		at--;
	}
	lookups[at] = lookup;
}

function addKernFeature(
	data: Readonly<Span<uint8>>,
	ref lookups: int32[],
	featureList: int64,
	featureIndex: int32,
): void {
	if (featureIndex < 0 || featureIndex >= data.u16At(featureList)) {
		return;
	}
	const record: int64 = featureList + 2 + 6 * (featureIndex as int64);
	if (!data.hasTag(record, "kern")) {
		return;
	}
	const feature: int64 = featureList + data.u16At(record + 4);
	const count = data.u16At(feature + 2);
	for (let i: int32 = 0; i < count; i++) {
		addKernLookup(lookups, data.u16At(feature + 4 + 2 * (i as int64)));
	}
}

export function findKernLookups(info: FontInfo): int32[] {
	let lookups: int32[] = [];
	if (info.gpos == 0) {
		return lookups;
	}
	const data = info.data;
	const gpos: int64 = info.gpos as int64;
	if (data.u16At(gpos) != 1) {
		return lookups;
	}
	const script = pickScript(data, gpos + data.u16At(gpos + 4));
	if (script < 0 || data.u16At(script) == 0) {
		return lookups;
	}
	const langSys: int64 = script + data.u16At(script);
	const featureList: int64 = gpos + data.u16At(gpos + 6);
	const required = data.u16At(langSys + 2);
	if (required != 0xFFFF) {
		addKernFeature(data, lookups, featureList, required);
	}
	const features = data.u16At(langSys + 4);
	for (let i: int32 = 0; i < features; i++) {
		addKernFeature(
			data,
			lookups,
			featureList,
			data.u16At(langSys + 6 + 2 * (i as int64)),
		);
	}
	return lookups;
}

struct PairValues {
	size: int32;
	advanceAt: int32;
	hasAdvance: boolean;
}

function pairValues(data: Readonly<Span<uint8>>, table: int64): PairValues {
	const format1 = data.u16At(table + 4);
	const format2 = data.u16At(table + 6);
	return {
		size: (bitCount(format1 & 0xFF) + bitCount(format2 & 0xFF)) * 2,
		advanceAt: bitCount(format1 & 0x3) * 2,
		hasAdvance: (format1 & 0x4) != 0,
	};
}

function advanceOf(
	this values: PairValues,
	data: Readonly<Span<uint8>>,
	record: int64,
): int32 {
	return values.hasAdvance ? data.i16At(record + values.advanceAt) : 0;
}

function pairSetAdvance(
	data: Readonly<Span<uint8>>,
	table: int64,
	coverage: int32,
	right: int32,
): int32 | null {
	if (coverage >= data.u16At(table + 8)) {
		return null;
	}
	const values = pairValues(data, table);
	const pairSet: int64 =
		table + data.u16At(table + 10 + 2 * (coverage as int64));
	const stride: int64 = (2 + values.size) as int64;
	let lo: int32 = 0;
	let hi: int32 = data.u16At(pairSet) - 1;
	while (lo <= hi) {
		const mid = (lo + hi) >> 1;
		const record: int64 = pairSet + 2 + stride * (mid as int64);
		const second = data.u16At(record);
		if (right < second) {
			hi = mid - 1;
		} else if (right > second) {
			lo = mid + 1;
		} else {
			return values.advanceOf(data, record + 2);
		}
	}
	return null;
}

function classPairAdvance(
	data: Readonly<Span<uint8>>,
	table: int64,
	left: int32,
	right: int32,
): int32 | null {
	const class1 = getGlyphClass(data, table + data.u16At(table + 8), left);
	const class2 = getGlyphClass(data, table + data.u16At(table + 10), right);
	const class1Count = data.u16At(table + 12);
	const class2Count = data.u16At(table + 14);
	if (
		class1 < 0 ||
		class2 < 0 ||
		class1 >= class1Count ||
		class2 >= class2Count
	) {
		return null;
	}
	const values = pairValues(data, table);
	const record: int64 =
		table +
		16 +
		((class1 * class2Count + class2) as int64) * (values.size as int64);
	return values.advanceOf(data, record);
}

function pairAdvance(
	data: Readonly<Span<uint8>>,
	table: int64,
	left: int32,
	right: int32,
): int32 | null {
	const coverage = getCoverageIndex(data, table + data.u16At(table + 2), left);
	if (coverage < 0) {
		return null;
	}
	return match (data.u16At(table)) {
		1 => pairSetAdvance(data, table, coverage, right),
		2 => classPairAdvance(data, table, left, right),
		_ => null,
	};
}

export function gposKern(
	info: FontInfo,
	lookups: Readonly<Span<int32>>,
	left: int32,
	right: int32,
): int32 {
	const data = info.data;
	const gpos: int64 = info.gpos as int64;
	const lookupList: int64 = gpos + data.u16At(gpos + 8);
	let total: int32 = 0;
	for (const index of lookups) {
		const lookup: int64 =
			lookupList + data.u16At(lookupList + 2 + 2 * (index as int64));
		const kind = data.u16At(lookup);
		const subtables = data.u16At(lookup + 4);
		for (let s: int32 = 0; s < subtables; s++) {
			let table: int64 = lookup + data.u16At(lookup + 6 + 2 * (s as int64));
			if (kind == 9) {
				if (data.u16At(table + 2) != 2) {
					continue;
				}
				table = table + data.u32At(table + 4);
			} else if (kind != 2) {
				continue;
			}
			const advance = pairAdvance(data, table, left, right);
			if (advance != null) {
				total += advance;
				break;
			}
		}
	}
	return total;
}
