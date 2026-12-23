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

function swapFeature(m: Span<uint8>, c: KbSwapContext, feature: int64): void {
	if (!kbAlreadyVisited(c, feature)) {
		const lookupIndices = feature + KB_SIZE_FEATURE;
		kbSwapArray16Context(m, c, feature, 2);
		kbSwapArray16Context(m, c, lookupIndices, m.kbUn16(feature + 2));

		const lookupIndexCount = m.kbUn16(feature + 2);
		for (let sortPass: int64 = 0; sortPass < lookupIndexCount; sortPass++) {
			for (let indexIndex: int64 = 1; indexIndex <
			lookupIndexCount; indexIndex++) {
				const left = m.kbU16(lookupIndices + (indexIndex - 1) * 2);
				const right = m.kbU16(lookupIndices + indexIndex * 2);
				if (left > right) {
					m.kbSetU16(lookupIndices + (indexIndex - 1) * 2, right);
					m.kbSetU16(lookupIndices + indexIndex * 2, left);
				}
			}
		}
	}
}

function swapLangsys(m: Span<uint8>, c: KbSwapContext, langsys: int64): void {
	kbSwapArray16Context(m, c, langsys, 3);
	kbSwapArray16Context(m, c, langsys + 6, m.kbUn16(langsys + 4));
}

function swapFeatureVariations(
	m: Span<uint8>,
	c: KbSwapContext,
	header: int64,
): void {
	const featureVariations = header + m.kbU32(header + 10);
	if (kbAlreadyVisited(c, featureVariations)) {
		return;
	}
	kbSwapArray16Context(m, c, featureVariations, 2);
	m.kbSwapU32At(featureVariations + 4);

	const records = featureVariations + 8;
	for (let variationIndex: int64 = 0; variationIndex <
	m.kbU32(featureVariations + 4); variationIndex++) {
		const record = records + variationIndex * 8;
		kbSwapArray32Context(m, c, record, 2);

		const set = featureVariations + m.kbU32(record);
		if (!kbAlreadyVisited(c, set)) {
			m.kbSwapU16At(set);

			const conditionOffsets = set + 2;
			kbSwapArray32Context(m, c, conditionOffsets, m.kbUn16(set));

			for (let conditionIndex: int64 = 0; conditionIndex <
			m.kbUn16(set); conditionIndex++) {
				const condition = set + m.kbU32(conditionOffsets + conditionIndex * 4);
				if (!kbAlreadyVisited(c, condition)) {
					kbSwapArray16Context(m, c, condition, 4);
				}
			}

			const featureSubst = featureVariations + m.kbU32(record + 4);
			if (!kbAlreadyVisited(c, featureSubst)) {
				kbSwapArray16Context(m, c, featureSubst, 3);

				const substRecords = featureSubst + 6;
				for (let substIndex: int64 = 0; substIndex <
				m.kbUn16(featureSubst + 4); substIndex++) {
					const substRecord = substRecords + substIndex * 6;
					m.kbSwapU16At(substRecord);
					m.kbSwapU32At(substRecord + 2);

					swapFeature(m, c, featureSubst + m.kbU32(substRecord + 2));
				}
			}
		}
	}
}

export function kbSwapGsubGposCommon(
	m: Span<uint8>,
	c: KbSwapContext,
	header: int64,
): void {
	kbSwapArray16Context(m, c, header, 5);

	if (m.kbUn16(header + 2) == 1) {
		m.kbSwapU32At(header + 10);
	}

	const scriptList = header + m.kbUn16(header + 4);
	if (!kbAlreadyVisited(c, scriptList)) {
		m.kbSwapU16At(scriptList);

		const scriptRecords = scriptList + 2;
		for (let scriptIndex: int64 = 0; scriptIndex <
		m.kbUn16(scriptList); scriptIndex++) {
			const scriptRecord = scriptRecords + scriptIndex * 6;
			m.kbSwapU16At(scriptRecord + 4);

			const script = scriptList + m.kbUn16(scriptRecord + 4);
			if (!kbAlreadyVisited(c, script)) {
				m.kbSwapU16At(script);
				m.kbSwapU16At(script + 2);

				const defaultLangsys = kbGetDefaultLangsys(m, script);
				if (defaultLangsys != 0 && !kbAlreadyVisited(c, defaultLangsys)) {
					swapLangsys(m, c, defaultLangsys);
				}

				const langsysRecords = script + 4;
				for (let langsysIndex: int64 = 0; langsysIndex <
				m.kbUn16(script + 2); langsysIndex++) {
					const langsysRecord = langsysRecords + langsysIndex * 6;
					m.kbSwapU16At(langsysRecord + 4);

					const langsys = script + m.kbUn16(langsysRecord + 4);
					if (!kbAlreadyVisited(c, langsys)) {
						swapLangsys(m, c, langsys);
					}
				}
			}
		}

		if (m.kbUn16(header + 2) == 1 && m.kbU32(header + 10) != 0) {
			swapFeatureVariations(m, c, header);
		}
	}

	const featureList = header + m.kbUn16(header + 6);
	if (!kbAlreadyVisited(c, featureList)) {
		m.kbSwapU16At(featureList);
		const featureRecords = featureList + 2;
		for (let featureRecordIndex: int64 = 0; featureRecordIndex <
		m.kbUn16(featureList); featureRecordIndex++) {
			const featureRecord = featureRecords + featureRecordIndex * 6;
			if (!kbAlreadyVisited(c, featureRecord)) {
				m.kbSwapU16At(featureRecord + 4);
				swapFeature(m, c, featureList + m.kbUn16(featureRecord + 4));
			}
		}
	}
}

export function kbSwapLookup(
	m: Span<uint8>,
	c: KbSwapContext,
	lookup: int64,
): boolean {
	if (kbAlreadyVisited(c, lookup)) {
		return false;
	}
	kbSwapArray16Context(m, c, lookup, 3);
	const subtableOffsets = lookup + KB_SIZE_LOOKUP;
	const subtableCount = m.kbUn16(lookup + 4);
	const markFilteringSetCount: int64 =
		(m.kbU16(lookup + 2) & KB_LOOKUP_FLAG_USE_MARK_FILTERING_SET) != 0 ? 1 : 0;
	kbSwapArray16Context(
		m,
		c,
		subtableOffsets,
		subtableCount + markFilteringSetCount,
	);
	return true;
}
