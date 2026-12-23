// RFC 6386 §9.
// Copyright 2010 Google Inc., under libwebp-COPYING.txt.

import {
	BitReader, getBit, getFlag, getOptionalSigned, getSignedValue, getValue, start,
} from "./boolReader";
import { FrameDecoder, SEGMENTS, TYPE_PROBAS } from "./decoder";
import { AC_TABLE, COEFFS_PROBA, COEFFS_UPDATE_PROBA, DC_TABLE } from "./tables";

export function parseSegmentHeader(this d: FrameDecoder): boolean {
	const br = d.modes;
	d.useSegment = br.getFlag();
	if (d.useSegment) {
		d.updateMap = br.getFlag();
		if (br.getFlag()) {
			d.absoluteDelta = br.getFlag();
			for (let s: int32 = 0; s < SEGMENTS; s++) { d.quantizer[s] = br.getOptionalSigned(7); }
			for (let s: int32 = 0; s < SEGMENTS; s++) { d.filterStrength[s] = br.getOptionalSigned(6); }
		}
		if (d.updateMap) {
			for (let s: int32 = 0; s < 3; s++) {
				d.segmentProbas[s] = (br.getFlag() ? br.getValue(8) : 255) as uint8;
			}
		}
	}
	return !br.eof;
}

export function parseFilterHeader(this d: FrameDecoder): boolean {
	const br = d.modes;
	d.simpleFilter = br.getFlag();
	d.filterLevel = br.getValue(6);
	d.filterSharpness = br.getValue(3);
	d.useLfDelta = br.getFlag();
	if (d.useLfDelta && br.getFlag()) {
		for (let i: int32 = 0; i < 4; i++) {
			if (br.getFlag()) { d.refLfDelta[i] = br.getSignedValue(6); }
		}
		for (let i: int32 = 0; i < 4; i++) {
			if (br.getFlag()) { d.modeLfDelta[i] = br.getSignedValue(6); }
		}
	}
	return !br.eof;
}

export function parsePartitions(this d: FrameDecoder, at: int32, end: int32): boolean {
	const last = (1 << d.modes.getValue(2)) - 1;
	if (end - at < 3 * last) { return false; }
	let start = at + 3 * last;
	for (let p: int32 = 0; p < last; p++) {
		const s = at + 3 * p;
		const declared = (d.bytes[s] as int32) | ((d.bytes[s + 1] as int32) << 8)
			| ((d.bytes[s + 2] as int32) << 16);
		const size = Math.min(declared, end - start);
		const part = new BitReader(d.bytes, start, size);
		if (!part.start()) { return false; }
		d.parts.push(part);
		start += size;
	}
	const part = new BitReader(d.bytes, start, end - start);
	if (!part.start()) { return false; }
	d.parts.push(part);
	return start < end;
}

function clampTo(v: int32, max: int32): int32 {
	return v < 0 ? 0 : v > max ? max : v;
}

export function parseQuant(this d: FrameDecoder): void {
	const br = d.modes;
	const base = br.getValue(7);
	const y1Dc = br.getOptionalSigned(4);
	const y2Dc = br.getOptionalSigned(4);
	const y2Ac = br.getOptionalSigned(4);
	const uvDc = br.getOptionalSigned(4);
	const uvAc = br.getOptionalSigned(4);
	for (let s: int32 = 0; s < SEGMENTS; s++) {
		let q = base;
		if (d.useSegment) { q = d.absoluteDelta ? d.quantizer[s] : d.quantizer[s] + base; }
		const m = 6 * s;
		d.quant[m] = DC_TABLE[clampTo(q + y1Dc, 127)];
		d.quant[m + 1] = AC_TABLE[clampTo(q, 127)];
		d.quant[m + 2] = DC_TABLE[clampTo(q + y2Dc, 127)] * 2;
		d.quant[m + 3] = Math.max((AC_TABLE[clampTo(q + y2Ac, 127)] * 101581) >> 16, 8);
		d.quant[m + 4] = DC_TABLE[clampTo(q + uvDc, 117)];
		d.quant[m + 5] = AC_TABLE[clampTo(q + uvAc, 127)];
	}
}

export function parseProbas(this d: FrameDecoder): void {
	const br = d.modes;
	for (let i: int32 = 0; i < 4 * TYPE_PROBAS; i++) {
		d.probas[i] = br.getBit(COEFFS_UPDATE_PROBA[i]) != 0
			? br.getValue(8) as uint8
			: COEFFS_PROBA[i];
	}
	d.useSkipProba = br.getFlag();
	if (d.useSkipProba) { d.skipProba = br.getValue(8) as uint8; }
}

export function precomputeFilterStrengths(this d: FrameDecoder): void {
	for (let s: int32 = 0; s < SEGMENTS; s++) {
		let base = d.filterLevel;
		if (d.useSegment) {
			base = d.absoluteDelta ? d.filterStrength[s] : d.filterStrength[s] + d.filterLevel;
		}
		for (let i4x4: int32 = 0; i4x4 <= 1; i4x4++) {
			let level = base;
			if (d.useLfDelta) {
				level += d.refLfDelta[0];
				if (i4x4 == 1) { level += d.modeLfDelta[0]; }
			}
			level = clampTo(level, 63);
			if (level == 0) { continue; }
			let inner = level;
			if (d.filterSharpness > 0) {
				inner = inner >> (d.filterSharpness > 4 ? 2 : 1);
				inner = Math.min(inner, 9 - d.filterSharpness);
			}
			inner = Math.max(inner, 1);
			const at = 2 * s + i4x4;
			d.strengthInner[at] = inner;
			d.strengthLimit[at] = 2 * level + inner;
			d.strengthHev[at] = level >= 40 ? 2 : level >= 15 ? 1 : 0;
		}
	}
}
