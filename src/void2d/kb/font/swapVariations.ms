import {
	KB_BLOB_TABLE_ID_AVAR,
	KB_BLOB_TABLE_ID_FVAR,
	KB_BLOB_TABLE_ID_HVAR,
	KB_BLOB_TABLE_ID_MVAR,
	KB_BLOB_TABLE_ID_VVAR,
	KB_SIZE_AVAR,
	KB_SIZE_FVAR,
	KB_SIZE_HVAR_VVAR_COMMON,
	KB_SIZE_INSTANCE_RECORD,
	KB_SIZE_MVAR,
	KB_SIZE_MVAR_VALUE_RECORD,
	KB_SIZE_VARIATION_AXIS_RECORD,
	KB_SIZE_VVAR,
	kbWrap32,
	kbUn16,
	kbU32,
	kbSwapU16At,
	kbSwapU32At,
	kbSwapArray16Unchecked,
	kbSwapArray32Unchecked,
	kbSwapArray16,
} from "../blob";
import { KbSwapContext, kbSwapDeltaSetIndexMap, kbSwapItemVariationStore } from "../swap";
import { blobTableHeaderChecked } from "./swapTables";

function swapDeltaSetIndexMapAt(
	m: Span<uint8>,
	c: KbSwapContext,
	table: int64,
	offsetAt: int64,
): void {
	if (m.kbU32(offsetAt) != 0) {
		kbSwapDeltaSetIndexMap(m, c, table + m.kbU32(offsetAt));
	}
}

function swapFvar(m: Span<uint8>): boolean {
	const fvar = blobTableHeaderChecked(m, KB_BLOB_TABLE_ID_FVAR, KB_SIZE_FVAR);
	if (fvar.at == 0) {
		return !fvar.tooShort;
	}
	m.kbSwapArray16Unchecked(fvar.at, 8);

	const axes = fvar.at + m.kbUn16(fvar.at + 4);
	const axisCount = m.kbUn16(fvar.at + 8);

	const instances = axes + axisCount * KB_SIZE_VARIATION_AXIS_RECORD;
	const instanceCount = m.kbUn16(fvar.at + 12);
	const instanceSize = m.kbUn16(fvar.at + 14);
	if (instances + kbWrap32(instanceCount * instanceSize) > fvar.end) {
		return false;
	}

	for (let axisIndex: int64 = 0; axisIndex < axisCount; axisIndex++) {
		const axis = axes + axisIndex * KB_SIZE_VARIATION_AXIS_RECORD;

		m.kbSwapArray32Unchecked(axis + 4, 3);
		m.kbSwapArray16Unchecked(axis + 16, 2);
	}

	const instancesContainPostscriptNameId =
		instanceSize >= KB_SIZE_INSTANCE_RECORD + 4 * axisCount + 2;
	for (let instanceIndex: int64 = 0; instanceIndex < instanceCount; instanceIndex++) {
		const instance = instances + instanceIndex * instanceSize;
		const instanceCoordinates = instance + KB_SIZE_INSTANCE_RECORD;

		m.kbSwapU16At(instance);
		m.kbSwapArray32Unchecked(instanceCoordinates, axisCount);

		if (instancesContainPostscriptNameId) {
			m.kbSwapU16At(instanceCoordinates + axisCount * 4);
		}
	}
	return true;
}

function swapAvar(m: Span<uint8>): boolean {
	const avar = blobTableHeaderChecked(m, KB_BLOB_TABLE_ID_AVAR, KB_SIZE_AVAR);
	if (avar.at == 0) {
		return !avar.tooShort;
	}
	m.kbSwapArray16Unchecked(avar.at, 4);

	let segmentMaps = avar.at + KB_SIZE_AVAR;
	for (let axisIndex: int64 = 0; axisIndex < m.kbUn16(avar.at + 6); axisIndex++) {
		if (segmentMaps + 2 > avar.end) {
			return false;
		}
		m.kbSwapU16At(segmentMaps);

		const axisValueMaps = segmentMaps + 2;
		if (!m.kbSwapArray16(axisValueMaps, 2 * m.kbUn16(segmentMaps), avar.end)) {
			return false;
		}
		segmentMaps = axisValueMaps + m.kbUn16(segmentMaps) * 4;
	}
	return true;
}

function swapMetricsVariations(
	m: Span<uint8>,
	c: KbSwapContext,
	tableId: int32,
	headerSize: int64,
): boolean {
	const header = blobTableHeaderChecked(m, tableId, headerSize);
	if (header.at == 0) {
		return !header.tooShort;
	}
	const at = header.at;
	m.kbSwapArray16Unchecked(at, 2);
	m.kbSwapArray32Unchecked(at + 4, 4);

	kbSwapItemVariationStore(m, c, at + m.kbU32(at + 4));

	swapDeltaSetIndexMapAt(m, c, at, at + 8);
	swapDeltaSetIndexMapAt(m, c, at, at + 12);
	swapDeltaSetIndexMapAt(m, c, at, at + 16);

	if (tableId == KB_BLOB_TABLE_ID_VVAR) {
		m.kbSwapU32At(at + 20);

		swapDeltaSetIndexMapAt(m, c, at, at + 20);
	}
	return true;
}

function swapMvar(m: Span<uint8>, c: KbSwapContext): boolean {
	const mvar = blobTableHeaderChecked(m, KB_BLOB_TABLE_ID_MVAR, KB_SIZE_MVAR);
	if (mvar.at == 0) {
		return !mvar.tooShort;
	}
	m.kbSwapArray16Unchecked(mvar.at, 6);

	const valueRecords = mvar.at + KB_SIZE_MVAR;
	const valueRecordCount = m.kbUn16(mvar.at + 8);
	const valueRecordSize = m.kbUn16(mvar.at + 6);
	if (
		valueRecordSize < KB_SIZE_MVAR_VALUE_RECORD ||
		valueRecords + valueRecordCount * valueRecordSize > mvar.end
	) {
		return false;
	}
	for (let recordIndex: int64 = 0; recordIndex < valueRecordCount; recordIndex++) {
		m.kbSwapArray16Unchecked(valueRecords + recordIndex * valueRecordSize + 4, 2);
	}

	kbSwapItemVariationStore(m, c, mvar.at + m.kbUn16(mvar.at + 10));
	return true;
}

export function swapVariationTables(m: Span<uint8>, c: KbSwapContext): boolean {
	let valid = swapFvar(m);
	valid = swapAvar(m) && valid;
	valid = swapMetricsVariations(
		m,
		c,
		KB_BLOB_TABLE_ID_HVAR,
		KB_SIZE_HVAR_VVAR_COMMON,
	) && valid;
	valid = swapMetricsVariations(m, c, KB_BLOB_TABLE_ID_VVAR, KB_SIZE_VVAR) && valid;
	return swapMvar(m, c) && valid;
}
