import { kbBoundsFail, kbS16, kbU16, kbU32, kbU8, kbUn16 } from "./blob";
import { kbUnpackValueRecord } from "./access";
import { KbScratch } from "./scratch";

const FIXED_2_14_SCALE: float32 = 0.00006103515625;

export struct KbResolvedValueRecord {
	placementX: int32;
	placementY: int32;
	advanceX: int32;
	advanceY: int32;
}

export struct KbAnchorXy {
	x: int32;
	y: int32;
}

export function kbWrapS16(value: int32): int32 {
	return ((value & 0xFFFF) ^ 0x8000) - 0x8000;
}

export function kbRound32(x: float32): int32 {
	if (!(x >= -2147483648.0 && x < 2147483648.0)) {
		throw kbBoundsFail("float out of int32 range in Round32", 0);
	}
	let result = x as int32;
	let resultF = result as float32;
	if (resultF != x && x < 0) {
		result -= 1;
		resultF -= 1;
	}
	if (x - resultF >= 0.5) {
		result += 1;
	}
	return result;
}

function halfWordDelta(byte: int32): int32 {
	return byte >= 0x80 ? byte - 0x100 : byte;
}

export function kbFixed2_14ToFloat(x: int32): float32 {
	return (x as float32) * FIXED_2_14_SCALE;
}

function axisFactor(m: Readonly<Span<uint8>>, regionAxis: int64, input: int32): float32 {
	const low = m.kbS16(regionAxis);
	const peak = m.kbS16(regionAxis + 2);
	const high = m.kbS16(regionAxis + 4);
	if (
		peak == 0 || low > peak || peak > high || (low < 0 && high > 0) || input == peak
	) {
		return 1;
	}
	if (input < low || input > high) {
		return 0;
	}
	const inputFloat = kbFixed2_14ToFloat(input);
	const peakFloat = kbFixed2_14ToFloat(peak);
	const edgeFloat = kbFixed2_14ToFloat(input < peak ? low : high);
	return input < peak
		? (inputFloat - edgeFloat) / (peakFloat - edgeFloat)
		: (edgeFloat - inputFloat) / (edgeFloat - peakFloat);
}

function regionFactor(
	m: Readonly<Span<uint8>>,
	regionCoords: int64,
	axisCount: int64,
	variationVectorNormalized: int32[],
): float32 {
	let factor: float32 = 1;
	for (let axis: int64 = 0; axis < axisCount && factor != 0; axis++) {
		factor *= axisFactor(m, regionCoords + axis * 6, variationVectorNormalized[axis]);
	}
	return factor;
}

export function kbItemVariationStoreDelta(
	m: Readonly<Span<uint8>>,
	store: int64,
	deltaSetOuterIndex: int64,
	deltaSetInnerIndex: int64,
	variationVectorNormalized: int32[],
): float32 {
	const regionList = store + m.kbU32(store + 2);
	const axisCount = m.kbUn16(regionList);
	if (axisCount > (variationVectorNormalized.length as int64)) {
		throw kbBoundsFail("variation vector shorter than the region axis count", axisCount);
	}

	const data = store + m.kbU32(store + 8 + deltaSetOuterIndex * 4);
	const wordDeltaCount = m.kbUn16(data + 2);
	const regionIndexCount = m.kbUn16(data + 4);
	const regionIndices = data + 6;
	const deltas = regionIndices + regionIndexCount * 2;
	const wordDeltas = deltas + deltaSetInnerIndex * (wordDeltaCount + regionIndexCount);
	const halfWordDeltas = wordDeltas + wordDeltaCount * 2;

	let result: float32 = 0;
	for (let index: int64 = 0; index < regionIndexCount; index++) {
		const regionIndex = m.kbUn16(regionIndices + index * 2);
		const regionCoords = regionList + 4 + regionIndex * axisCount * 6;
		const delta =
			index < wordDeltaCount
				? m.kbS16(wordDeltas + index * 2)
				: halfWordDelta(m.kbU8(halfWordDeltas + (index - wordDeltaCount)));
		result +=
			(delta as float32) *
			regionFactor(m, regionCoords, axisCount, variationVectorNormalized);
	}
	return result;
}

function resolveDevice(s: KbScratch, device: int64): float32 {
	const m: Span<uint8> = s.font.blob[0 .. s.font.blob.length];
	if (
		!s.hasVariationVector ||
		m.kbU16(device + 4) != 0x8000 ||
		s.gdefItemVariationStore == 0
	) {
		return 0;
	}
	return kbItemVariationStoreDelta(
		m,
		s.gdefItemVariationStore,
		m.kbUn16(device),
		m.kbUn16(device + 2),
		s.variationVectorNormalized,
	);
}

function adjustedByDevice(s: KbScratch, value: int32, device: int64): int32 {
	return device != 0
		? kbWrapS16(value + kbWrapS16(kbRound32(resolveDevice(s, device))))
		: value;
}

export function kbResolveValueRecord(
	s: KbScratch,
	parent: int64,
	format: int32,
	record: int64,
): KbResolvedValueRecord {
	const m: Span<uint8> = s.font.blob[0 .. s.font.blob.length];
	const unpacked = kbUnpackValueRecord(m, parent, format, record);
	return {
		placementX: adjustedByDevice(s, unpacked.placementX, unpacked.placementXDevice),
		placementY: adjustedByDevice(s, unpacked.placementY, unpacked.placementYDevice),
		advanceX: adjustedByDevice(s, unpacked.advanceX, unpacked.advanceXDevice),
		advanceY: adjustedByDevice(s, unpacked.advanceY, unpacked.advanceYDevice),
	};
}

export function kbResolveAnchorXy(s: KbScratch, anchor: int64): KbAnchorXy {
	const m: Span<uint8> = s.font.blob[0 .. s.font.blob.length];
	const x = m.kbS16(anchor + 2);
	const y = m.kbS16(anchor + 4);
	if (m.kbU16(anchor) != 3) {
		return { x, y };
	}
	return {
		x: x + anchorDeviceDelta(s, anchor, m.kbU16(anchor + 6)),
		y: y + anchorDeviceDelta(s, anchor, m.kbU16(anchor + 8)),
	};
}

function anchorDeviceDelta(
	s: KbScratch,
	anchor: int64,
	deviceOffset: int32,
): int32 {
	return deviceOffset != 0
		? kbRound32(resolveDevice(s, anchor + deviceOffset))
		: 0;
}
