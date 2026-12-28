import {
	KB_LOOKUP_FLAG_USE_MARK_FILTERING_SET,
	KB_SIZE_FEATURE,
	KB_SIZE_LOOKUP,
	kbU16,
	kbUn16,
	kbU32,
	kbSetU16,
	kbSwapU16At,
	kbSwapU32At,
} from "../blob";
import { kbGetDefaultLangsys } from "../access";
import {
	KbSwapContext,
	kbSwapArray16Context,
	kbSwapArray32Context,
	kbAlreadyVisited,
} from "./context";

function sortLookupIndices(m: Span<uint8>, lookupIndices: int64, count: int64): void {
	for (let sortPass: int64 = 0; sortPass < count; sortPass++) {
		for (let index: int64 = 1; index < count; index++) {
			const leftAt = lookupIndices + (index - 1) * 2;
			const left = m.kbU16(leftAt);
			const right = m.kbU16(leftAt + 2);
			if (left > right) {
				m.kbSetU16(leftAt, right);
				m.kbSetU16(leftAt + 2, left);
			}
		}
	}
}

function swapFeature(m: Span<uint8>, c: KbSwapContext, feature: int64): void {
	if (kbAlreadyVisited(c, feature)) {
		return;
	}
	const lookupIndices = feature + KB_SIZE_FEATURE;
	kbSwapArray16Context(m, c, feature, 2);
	kbSwapArray16Context(m, c, lookupIndices, m.kbUn16(feature + 2));
	const lookupCount = m.kbUn16(feature + 2);
	c.budget.spend(lookupCount * lookupCount);
	sortLookupIndices(m, lookupIndices, lookupCount);
}

function swapConditionSet(m: Span<uint8>, c: KbSwapContext, set: int64): void {
	m.kbSwapU16At(set);
	const conditionOffsets = set + 2;
	kbSwapArray32Context(m, c, conditionOffsets, m.kbUn16(set));
	for (let index: int64 = 0; index < m.kbUn16(set); index++) {
		const condition = set + m.kbU32(conditionOffsets + index * 4);
		if (!kbAlreadyVisited(c, condition)) {
			kbSwapArray16Context(m, c, condition, 4);
		}
	}
}

function swapFeatureSubstitution(m: Span<uint8>, c: KbSwapContext, substitution: int64): void {
	kbSwapArray16Context(m, c, substitution, 3);
	for (let index: int64 = 0; index < m.kbUn16(substitution + 4); index++) {
		const record = substitution + 6 + index * 6;
		m.kbSwapU16At(record);
		m.kbSwapU32At(record + 2);
		swapFeature(m, c, substitution + m.kbU32(record + 2));
	}
}

function swapFeatureVariations(m: Span<uint8>, c: KbSwapContext, header: int64): void {
	const featureVariations = header + m.kbU32(header + 10);
	if (kbAlreadyVisited(c, featureVariations)) {
		return;
	}
	kbSwapArray16Context(m, c, featureVariations, 2);
	m.kbSwapU32At(featureVariations + 4);
	for (let index: int64 = 0; index < m.kbU32(featureVariations + 4); index++) {
		const record = featureVariations + 8 + index * 8;
		kbSwapArray32Context(m, c, record, 2);

		const set = featureVariations + m.kbU32(record);
		if (!kbAlreadyVisited(c, set)) {
			swapConditionSet(m, c, set);

			const substitution = featureVariations + m.kbU32(record + 4);
			if (!kbAlreadyVisited(c, substitution)) {
				swapFeatureSubstitution(m, c, substitution);
			}
		}
	}
}

function swapLangsys(m: Span<uint8>, c: KbSwapContext, langsys: int64): void {
	if (!kbAlreadyVisited(c, langsys)) {
		kbSwapArray16Context(m, c, langsys, 3);
		kbSwapArray16Context(m, c, langsys + 6, m.kbUn16(langsys + 4));
	}
}

function swapScript(m: Span<uint8>, c: KbSwapContext, script: int64): void {
	m.kbSwapU16At(script);
	m.kbSwapU16At(script + 2);
	swapLangsys(m, c, kbGetDefaultLangsys(m, script));
	for (let index: int64 = 0; index < m.kbUn16(script + 2); index++) {
		const langsysRecord = script + 4 + index * 6;
		m.kbSwapU16At(langsysRecord + 4);
		swapLangsys(m, c, script + m.kbUn16(langsysRecord + 4));
	}
}

function swapScriptList(m: Span<uint8>, c: KbSwapContext, scriptList: int64): void {
	m.kbSwapU16At(scriptList);
	for (let index: int64 = 0; index < m.kbUn16(scriptList); index++) {
		const scriptRecord = scriptList + 2 + index * 6;
		m.kbSwapU16At(scriptRecord + 4);
		const script = scriptList + m.kbUn16(scriptRecord + 4);
		if (!kbAlreadyVisited(c, script)) {
			swapScript(m, c, script);
		}
	}
}

function swapFeatureList(m: Span<uint8>, c: KbSwapContext, featureList: int64): void {
	m.kbSwapU16At(featureList);
	for (let index: int64 = 0; index < m.kbUn16(featureList); index++) {
		const featureRecord = featureList + 2 + index * 6;
		if (!kbAlreadyVisited(c, featureRecord)) {
			m.kbSwapU16At(featureRecord + 4);
			swapFeature(m, c, featureList + m.kbUn16(featureRecord + 4));
		}
	}
}

export function kbSwapGsubGposCommon(m: Span<uint8>, c: KbSwapContext, header: int64): void {
	kbSwapArray16Context(m, c, header, 5);
	if (m.kbUn16(header + 2) == 1) {
		m.kbSwapU32At(header + 10);
	}

	const scriptList = header + m.kbUn16(header + 4);
	if (!kbAlreadyVisited(c, scriptList)) {
		swapScriptList(m, c, scriptList);
		if (m.kbUn16(header + 2) == 1 && m.kbU32(header + 10) != 0) {
			swapFeatureVariations(m, c, header);
		}
	}

	const featureList = header + m.kbUn16(header + 6);
	if (!kbAlreadyVisited(c, featureList)) {
		swapFeatureList(m, c, featureList);
	}
}

export function kbSwapLookup(m: Span<uint8>, c: KbSwapContext, lookup: int64): boolean {
	if (kbAlreadyVisited(c, lookup)) {
		return false;
	}
	kbSwapArray16Context(m, c, lookup, 3);
	const markFilteringSetCount: int64 =
		(m.kbU16(lookup + 2) & KB_LOOKUP_FLAG_USE_MARK_FILTERING_SET) != 0 ? 1 : 0;
	const u16Count = m.kbUn16(lookup + 4) + markFilteringSetCount;
	kbSwapArray16Context(m, c, lookup + KB_SIZE_LOOKUP, u16Count);
	return true;
}
