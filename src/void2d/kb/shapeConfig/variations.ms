import {
	KB_BLOB_TABLE_ID_AVAR,
	KB_BLOB_TABLE_ID_FVAR,
	KB_SIZE_AVAR,
	kbBlobTableData,
	kbBoundsFail,
	kbS16,
	kbU16,
	kbU32,
} from "../blob";
import { KbVariationAxisInfo, KbVariationInfo } from "../config";
import { KbFont } from "../font";
import { kbFixed2_14ToFloat, kbRound32, kbWrapS16 } from "../resolve";

const FIXED_16_16_SCALE: float32 = 0.0000152587890625;
const FIXED_ONE: float32 = 65536.0;
const HALF: float32 = 0.5;

function kbS32(m: Readonly<Span<uint8>>, at: int64): int32 {
	const value = m.kbU32(at);
	return (value >= 2147483648 ? value - 4294967296 : value) as int32;
}

function fixed16_16ToFloat(value: int32): float32 {
	return (
		((value >> 16) as float32) +
		((value & 0xFFFF) as float32) * FIXED_16_16_SCALE
	);
}

function floor32(x: float32): int32 {
	if (!(x >= -2147483648.0 && x < 2147483648.0)) {
		throw kbBoundsFail("float out of int32 range in Floor32", 0);
	}
	let result = x as int32;
	if ((result as float32) != x && x < 0) {
		result -= 1;
	}
	return result;
}

export function kbGetVariationInfo(font: KbFont): KbVariationInfo {
	let result: KbVariationInfo = { axisCount: 0, instanceCount: 0 };
	const m: Span<uint8> = font.blob[0 .. font.blob.length];
	const fvar = m.kbBlobTableData(KB_BLOB_TABLE_ID_FVAR);
	if (fvar != 0) {
		result.axisCount = m.kbU16(fvar + 8);
		result.instanceCount = m.kbU16(fvar + 12);
	}
	return result;
}

export function kbGetVariationAxisInfo(
	font: KbFont,
	axisIndex: int32,
): KbVariationAxisInfo {
	let result: KbVariationAxisInfo = {
		valid: false,
		tag: 0,
		minimumValue: 0,
		defaultValue: 0,
		maximumValue: 0,
		flags: 0,
		nameStringId: 0,
	};
	const m: Span<uint8> = font.blob[0 .. font.blob.length];
	const fvar = m.kbBlobTableData(KB_BLOB_TABLE_ID_FVAR);
	if (fvar != 0 && axisIndex >= 0 && axisIndex < m.kbU16(fvar + 8)) {
		const axis = fvar + m.kbU16(fvar + 4) + (axisIndex as int64) * 20;
		result.valid = true;
		result.tag = m.kbU32(axis) as uint32;
		result.minimumValue = fixed16_16ToFloat(kbS32(m, axis + 4));
		result.defaultValue = fixed16_16ToFloat(kbS32(m, axis + 8));
		result.maximumValue = fixed16_16ToFloat(kbS32(m, axis + 12));
		result.flags = m.kbU16(axis + 16) as uint16;
		result.nameStringId = m.kbU16(axis + 18) as uint16;
	}
	return result;
}

function normalizedCoordinate(m: Readonly<Span<uint8>>, axis: int64, value: float32): float32 {
	const axisMin = fixed16_16ToFloat(kbS32(m, axis + 4));
	const axisDefault = fixed16_16ToFloat(kbS32(m, axis + 8));
	const axisMax = fixed16_16ToFloat(kbS32(m, axis + 12));

	let inputCoord = value;
	if (inputCoord < axisMin) {
		inputCoord = axisMin;
	} else if (inputCoord > axisMax) {
		inputCoord = axisMax;
	}

	let normalized: float32 = 0;
	if (inputCoord < axisDefault) {
		normalized = -(axisDefault - inputCoord) / (axisDefault - axisMin);
	} else if (inputCoord > axisDefault) {
		normalized = (inputCoord - axisDefault) / (axisMax - axisDefault);
	}
	return (floor32(normalized * FIXED_ONE + HALF) as float32) / FIXED_ONE;
}

function fixed2_14(value: float32): int32 {
	return kbWrapS16(((value * FIXED_ONE) as int32 + 2) >> 2);
}

function remappedCoordinate(
	m: Readonly<Span<uint8>>,
	valueMaps: int64,
	positionMapCount: int32,
	coordinate: float32,
): float32 | null {
	let last = valueMaps;
	let from0 = kbFixed2_14ToFloat(m.kbS16(last));
	for (let index = 1; index < positionMapCount; index++) {
		const current = valueMaps + (index as int64) * 4;
		const from1 = kbFixed2_14ToFloat(m.kbS16(current));
		if (from1 >= coordinate) {
			const to0 = kbFixed2_14ToFloat(m.kbS16(last + 2));
			const to1 = kbFixed2_14ToFloat(m.kbS16(current + 2));
			const lerpFactor = (coordinate - from0) / (from1 - from0);
			return to0 + (to1 - to0) * lerpFactor;
		}
		from0 = from1;
		last = current;
	}
	return null;
}

export function kbNormalizeVariationVector(
	font: KbFont,
	variationVector: float32[],
	normalized: int32[],
): void {
	const m: Span<uint8> = font.blob[0 .. font.blob.length];
	const fvar = m.kbBlobTableData(KB_BLOB_TABLE_ID_FVAR);
	const avar = m.kbBlobTableData(KB_BLOB_TABLE_ID_AVAR);
	if (fvar == 0) {
		return;
	}

	const axes = fvar + m.kbU16(fvar + 4);
	const axisCount = m.kbU16(fvar + 8);
	let segmentMaps: int64 = avar != 0 ? avar + KB_SIZE_AVAR : 0;
	for (let axisIndex = 0; axisIndex < axisCount; axisIndex++) {
		const axis = axes + (axisIndex as int64) * 20;
		const coordinate = normalizedCoordinate(m, axis, variationVector[axisIndex]);
		const positionMapCount = avar != 0 ? m.kbU16(segmentMaps) : 0;
		if (positionMapCount == 0) {
			normalized[axisIndex] = fixed2_14(coordinate);
		} else {
			const remapped = remappedCoordinate(
				m,
				segmentMaps + 2,
				positionMapCount,
				coordinate,
			);
			if (remapped != null) {
				normalized[axisIndex] = kbWrapS16((kbRound32(remapped * FIXED_ONE) + 2) >> 2);
			}
		}
		segmentMaps = avar != 0 ? segmentMaps + 2 + (positionMapCount as int64) * 4 : 0;
	}
}
