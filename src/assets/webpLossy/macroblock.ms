// RFC 6386 §11 and §13.
// Copyright 2010 Google Inc., under libwebp-COPYING.txt.

import { BitReader, getBit, getSigned } from "./boolReader";
import { BAND_PROBAS, FrameDecoder, PROBAS, Prediction, TYPE_PROBAS } from "./decoder";
import { wrapShort } from "./samples";
import { BMODES_PROBA } from "./tables";

const I16_AC: int32 = 0;
const I16_DC: int32 = TYPE_PROBAS;
const CHROMA: int32 = 2 * TYPE_PROBAS;
const I4_AC: int32 = 3 * TYPE_PROBAS;

const BANDS: readonly int32[] = [0, 1, 2, 3, 6, 4, 5, 6, 6, 6, 6, 6, 6, 6, 6, 7, 0];
const ZIGZAG: readonly int32[] = [0, 1, 4, 8, 5, 2, 3, 6, 9, 12, 13, 10, 7, 11, 14, 15];
const LARGE_VALUE_PROBAS: Readonly<(readonly uint8[])[]> = [
	[173, 148, 140],
	[176, 155, 140, 135],
	[180, 157, 141, 134, 130],
	[254, 254, 243, 230, 196, 177, 153, 140, 133, 130, 129],
];

function readBlockMode(br: BitReader, p: int32): Prediction {
	if (br.getBit(BMODES_PROBA[p]) == 0) { return Prediction.Dc; }
	if (br.getBit(BMODES_PROBA[p + 1]) == 0) { return Prediction.TrueMotion; }
	if (br.getBit(BMODES_PROBA[p + 2]) == 0) { return Prediction.Vertical; }
	if (br.getBit(BMODES_PROBA[p + 3]) == 0) {
		if (br.getBit(BMODES_PROBA[p + 4]) == 0) { return Prediction.Horizontal; }
		if (br.getBit(BMODES_PROBA[p + 5]) == 0) { return Prediction.RightDown; }
		return Prediction.VerticalRight;
	}
	if (br.getBit(BMODES_PROBA[p + 6]) == 0) { return Prediction.LeftDown; }
	if (br.getBit(BMODES_PROBA[p + 7]) == 0) { return Prediction.VerticalLeft; }
	if (br.getBit(BMODES_PROBA[p + 8]) == 0) { return Prediction.HorizontalDown; }
	return Prediction.HorizontalUp;
}

export function parseIntraMode(this d: FrameDecoder, mbX: int32): void {
	const br = d.modes;
	const top = 4 * mbX;
	if (d.updateMap) {
		d.segment[mbX] = br.getBit(d.segmentProbas[0]) == 0
			? br.getBit(d.segmentProbas[1])
			: br.getBit(d.segmentProbas[2]) + 2;
	}
	d.skip[mbX] = d.useSkipProba && br.getBit(d.skipProba) != 0;
	d.isI4x4[mbX] = br.getBit(145) == 0;
	const luma = 16 * mbX;
	if (!d.isI4x4[mbX]) {
		let mode = Prediction.Dc;
		if (br.getBit(156) != 0) {
			mode = br.getBit(128) != 0 ? Prediction.TrueMotion : Prediction.Horizontal;
		} else if (br.getBit(163) != 0) {
			mode = Prediction.Vertical;
		}
		d.lumaModes[luma] = mode;
		for (let i: int32 = 0; i < 4; i++) {
			d.topModes[top + i] = mode;
			d.leftModes[i] = mode;
		}
	} else {
		for (let y: int32 = 0; y < 4; y++) {
			let mode = d.leftModes[y];
			for (let x: int32 = 0; x < 4; x++) {
				const above = d.topModes[top + x] as int32;
				mode = readBlockMode(br, (above * 10 + (mode as int32)) * 9);
				d.topModes[top + x] = mode;
				d.lumaModes[luma + 4 * y + x] = mode;
			}
			d.leftModes[y] = mode;
		}
	}
	if (br.getBit(142) == 0) {
		d.chromaMode[mbX] = Prediction.Dc;
	} else if (br.getBit(114) == 0) {
		d.chromaMode[mbX] = Prediction.Vertical;
	} else {
		d.chromaMode[mbX] = br.getBit(183) != 0 ? Prediction.TrueMotion : Prediction.Horizontal;
	}
}

function readLargeValue(br: BitReader, probas: uint8[], p: int32): int32 {
	if (br.getBit(probas[p + 3]) == 0) {
		if (br.getBit(probas[p + 4]) == 0) { return 2; }
		return 3 + br.getBit(probas[p + 5]);
	}
	if (br.getBit(probas[p + 6]) == 0) {
		if (br.getBit(probas[p + 7]) == 0) { return 5 + br.getBit(159); }
		const high = br.getBit(165);
		return 7 + 2 * high + br.getBit(145);
	}
	const bit1 = br.getBit(probas[p + 8]);
	const category = 2 * bit1 + br.getBit(probas[p + 9 + bit1]);
	let v: int32 = 0;
	for (const prob of LARGE_VALUE_PROBAS[category]) { v = v + v + br.getBit(prob); }
	return v + 3 + (8 << category);
}

// The position of the last coefficient that is not zero, plus one.
function readCoeffs(
	br: BitReader, probas: uint8[], blockType: int32, context: int32,
	dcQuant: int32, acQuant: int32, first: int32, out: int32[], outOff: int32,
): int32 {
	let n = first;
	let p = blockType + BANDS[n] * BAND_PROBAS + context * PROBAS;
	while (n < 16) {
		if (br.getBit(probas[p]) == 0) { return n; }
		while (br.getBit(probas[p + 1]) == 0) {
			n++;
			if (n == 16) { return 16; }
			p = blockType + BANDS[n] * BAND_PROBAS;
		}
		const next = blockType + BANDS[n + 1] * BAND_PROBAS;
		let v: int32 = 1;
		if (br.getBit(probas[p + 2]) == 0) {
			p = next + PROBAS;
		} else {
			v = readLargeValue(br, probas, p);
			p = next + 2 * PROBAS;
		}
		out[outOff + ZIGZAG[n]] = wrapShort(br.getSigned(v) * (n > 0 ? acQuant : dcQuant));
		n++;
	}
	return 16;
}

function transformWht(input: int32[], tmp: int32[], out: int32[]): void {
	for (let i: int32 = 0; i < 4; i++) {
		const a0 = input[i] + input[12 + i];
		const a1 = input[4 + i] + input[8 + i];
		const a2 = input[4 + i] - input[8 + i];
		const a3 = input[i] - input[12 + i];
		tmp[i] = a0 + a1;
		tmp[8 + i] = a0 - a1;
		tmp[4 + i] = a3 + a2;
		tmp[12 + i] = a3 - a2;
	}
	for (let i: int32 = 0; i < 4; i++) {
		const t = 4 * i;
		const dc = tmp[t] + 3;
		const a0 = dc + tmp[t + 3];
		const a1 = tmp[t + 1] + tmp[t + 2];
		const a2 = tmp[t + 1] - tmp[t + 2];
		const a3 = dc - tmp[t + 3];
		const o = 64 * i;
		out[o] = wrapShort((a0 + a1) >> 3);
		out[o + 16] = wrapShort((a3 + a2) >> 3);
		out[o + 32] = wrapShort((a0 - a1) >> 3);
		out[o + 48] = wrapShort((a3 - a2) >> 3);
	}
}

// Two bits per block: 3 for the full transform, 2 when only coefficients 0, 1 and 4 can be set,
// 1 for the DC alone.
function nonZeroCode(codes: uint32, nz: int32, dc: int32): uint32 {
	const code: uint32 = nz > 3 ? 3 : nz > 1 ? 2 : dc != 0 ? 1 : 0;
	return (codes << 2) | code;
}

function parseResiduals(this d: FrameDecoder, mbX: int32, br: BitReader): void {
	const coeffs = d.coeffs;
	const probas = d.probas;
	const q = 6 * d.segment[mbX];
	for (let i: int32 = 0; i < 384; i++) { coeffs[i] = 0; }
	let first: int32 = 0;
	let lumaType = I4_AC;
	if (!d.isI4x4[mbX]) {
		const dc = d.dc;
		for (let i: int32 = 0; i < 16; i++) { dc[i] = 0; }
		const nz = readCoeffs(
			br, probas, I16_DC, d.topNzDc[mbX] + d.leftNzDc, d.quant[q + 2], d.quant[q + 3], 0, dc, 0,
		);
		d.leftNzDc = nz > 0 ? 1 : 0;
		d.topNzDc[mbX] = d.leftNzDc;
		if (nz > 1) {
			transformWht(dc, d.whtScratch, coeffs);
		} else {
			const dc0 = (dc[0] + 3) >> 3;
			for (let i: int32 = 0; i < 256; i += 16) { coeffs[i] = dc0; }
		}
		first = 1;
		lumaType = I16_AC;
	}

	let at: int32 = 0;
	let top = d.topNz[mbX] & 0x0F;
	let left = d.leftNz & 0x0F;
	let nonZeroY: uint32 = 0;
	for (let y: int32 = 0; y < 4; y++) {
		let l = left & 1;
		for (let x: int32 = 0; x < 4; x++) {
			const nz = readCoeffs(
				br, probas, lumaType, l + (top & 1), d.quant[q], d.quant[q + 1], first, coeffs, at,
			);
			l = nz > first ? 1 : 0;
			top = (top >> 1) | (l << 7);
			nonZeroY = nonZeroCode(nonZeroY, nz, coeffs[at]);
			at += 16;
		}
		top = top >> 4;
		left = (left >> 1) | (l << 7);
	}
	let topOut = top;
	let leftOut = left >> 4;

	let nonZeroUv: uint32 = 0;
	for (let ch: int32 = 0; ch < 4; ch += 2) {
		let codes: uint32 = 0;
		top = d.topNz[mbX] >> (4 + ch);
		left = d.leftNz >> (4 + ch);
		for (let y: int32 = 0; y < 2; y++) {
			let l = left & 1;
			for (let x: int32 = 0; x < 2; x++) {
				const nz = readCoeffs(
					br, probas, CHROMA, l + (top & 1), d.quant[q + 4], d.quant[q + 5], 0, coeffs, at,
				);
				l = nz > 0 ? 1 : 0;
				top = (top >> 1) | (l << 3);
				codes = nonZeroCode(codes, nz, coeffs[at]);
				at += 16;
			}
			top = top >> 2;
			left = (left >> 1) | (l << 5);
		}
		nonZeroUv = nonZeroUv | (codes << ((4 * ch) as uint32));
		topOut = topOut | ((top << 4) << ch);
		leftOut = leftOut | ((left & 0xF0) << ch);
	}
	d.topNz[mbX] = topOut & 0xFF;
	d.leftNz = leftOut & 0xFF;
	d.nonZeroY = nonZeroY;
	d.nonZeroUv = nonZeroUv;
}

export function decodeMacroblock(this d: FrameDecoder, mbX: int32, br: BitReader): boolean {
	if (d.skip[mbX]) {
		d.leftNz = 0;
		d.topNz[mbX] = 0;
		if (!d.isI4x4[mbX]) {
			d.leftNzDc = 0;
			d.topNzDc[mbX] = 0;
		}
		d.nonZeroY = 0;
		d.nonZeroUv = 0;
	} else {
		d.parseResiduals(mbX, br);
	}
	const strength = 2 * d.segment[mbX] + (d.isI4x4[mbX] ? 1 : 0);
	d.limit[mbX] = d.strengthLimit[strength];
	d.innerLimit[mbX] = d.strengthInner[strength];
	d.hevThreshold[mbX] = d.strengthHev[strength];
	d.filterInner[mbX] = d.isI4x4[mbX] || (d.nonZeroY | d.nonZeroUv) != 0;
	return !br.eof;
}
