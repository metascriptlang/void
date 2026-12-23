import {
	KB_SIZE_LIGATURE_ATTACH,
	KB_VALUE_FORMAT_X_ADVANCE,
	KB_VALUE_FORMAT_X_ADVANCE_DEVICE,
	KB_VALUE_FORMAT_X_PLACEMENT,
	KB_VALUE_FORMAT_X_PLACEMENT_DEVICE,
	KB_VALUE_FORMAT_Y_ADVANCE,
	KB_VALUE_FORMAT_Y_ADVANCE_DEVICE,
	KB_VALUE_FORMAT_Y_PLACEMENT,
	KB_VALUE_FORMAT_Y_PLACEMENT_DEVICE,
	kbU16,
	kbS16,
} from "../blob";
import { offsetAt } from "./offsets";

export struct KbUnpackedValueRecord {
	size: int32;
	placementX: int32;
	placementY: int32;
	advanceX: int32;
	advanceY: int32;
	placementXDevice: int64;
	placementYDevice: int64;
	advanceXDevice: int64;
	advanceYDevice: int64;
}

export struct KbMarkInfo {
	array: int64;
	record: int64;
	anchor: int64;
}

export function kbUnpackValueRecord(
	m: Readonly<Span<uint8>>,
	parent: int64,
	format: int32,
	record: int64,
): KbUnpackedValueRecord {
	let result: KbUnpackedValueRecord = {
		size: 0,
		placementX: 0,
		placementY: 0,
		advanceX: 0,
		advanceY: 0,
		placementXDevice: 0,
		placementYDevice: 0,
		advanceXDevice: 0,
		advanceYDevice: 0,
	};
	let at = record;
	if ((format & KB_VALUE_FORMAT_X_PLACEMENT) != 0) {
		result.placementX = m.kbS16(at);
		at += 2;
	}
	if ((format & KB_VALUE_FORMAT_Y_PLACEMENT) != 0) {
		result.placementY = m.kbS16(at);
		at += 2;
	}
	if ((format & KB_VALUE_FORMAT_X_ADVANCE) != 0) {
		result.advanceX = m.kbS16(at);
		at += 2;
	}
	if ((format & KB_VALUE_FORMAT_Y_ADVANCE) != 0) {
		result.advanceY = m.kbS16(at);
		at += 2;
	}
	if ((format & KB_VALUE_FORMAT_X_PLACEMENT_DEVICE) != 0) {
		const offset = m.kbU16(at);
		at += 2;
		if (offset != 0) {
			result.placementXDevice = parent + offset;
		}
	}
	if ((format & KB_VALUE_FORMAT_Y_PLACEMENT_DEVICE) != 0) {
		const offset = m.kbU16(at);
		at += 2;
		if (offset != 0) {
			result.placementYDevice = parent + offset;
		}
	}
	if ((format & KB_VALUE_FORMAT_X_ADVANCE_DEVICE) != 0) {
		const offset = m.kbU16(at);
		at += 2;
		if (offset != 0) {
			result.advanceXDevice = parent + offset;
		}
	}
	if ((format & KB_VALUE_FORMAT_Y_ADVANCE_DEVICE) != 0) {
		const offset = m.kbU16(at);
		at += 2;
		if (offset != 0) {
			result.advanceYDevice = parent + offset;
		}
	}
	result.size = ((at - record) / 2) as int32;
	return result;
}

function kbGetMarkRecord(array: int64, index: int64): int64 {
	return array + 2 + index * 4;
}

export function kbGetLigatureAttach(
	m: Readonly<Span<uint8>>,
	array: int64,
	index: int64,
): int64 {
	return offsetAt(m, array, array + 2, index);
}

export function kbGetLigatureAttachAnchor(
	m: Readonly<Span<uint8>>,
	adjust: int64,
	attach: int64,
	markClass: int32,
	componentIndex: int64,
): int64 {
	const markClassCount = m.kbU16(adjust + 6) as int64;
	const offset = m.kbU16(
		attach +
			KB_SIZE_LIGATURE_ATTACH +
			(componentIndex * markClassCount + (markClass as int64)) * 2,
	);
	return offset != 0 ? attach + offset : 0;
}

export function kbGetMarkInfo(
	m: Readonly<Span<uint8>>,
	subtable: int64,
	subtableOffsetToMarkArray: int64,
	coverageIndex: int64,
): KbMarkInfo {
	const array = subtable + subtableOffsetToMarkArray;
	const record = kbGetMarkRecord(array, coverageIndex);
	return { array, record, anchor: array + m.kbU16(record + 2) };
}
