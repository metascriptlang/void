// Void Asset — the VP8 key frame decoder: libwebp's lossy path (boolean decoder, intra modes,
// coefficients, inverse transforms, intra prediction, loop filters, fancy chroma upsampling and
// YUV to RGB), alike on every target. libwebp filters and emits behind a rolling row cache; this
// keeps the whole planes, which gives the same pixels because prediction reads the unfiltered
// row in topY, topU and topV.
// Copyright 2010 Google Inc., under libwebp-COPYING.txt.

import { Pixels } from "./imageTypes";
import { BitReader, getFlag, start } from "./webpLossy/boolReader";
import { emitRow } from "./webpLossy/colour";
import { FrameDecoder, Prediction } from "./webpLossy/decoder";
import { filterComplex, filterSimple } from "./webpLossy/filter";
import {
	parseFilterHeader, parsePartitions, parseProbas, parseQuant, parseSegmentHeader,
	precomputeFilterStrengths,
} from "./webpLossy/headers";
import { decodeMacroblock, parseIntraMode } from "./webpLossy/macroblock";
import { reconstruct, startRow } from "./webpLossy/reconstruct";

const FRAME_HEADER_SIZE: int32 = 10;

function parseFrame(this d: FrameDecoder): boolean {
	for (let mbY: int32 = 0; mbY < d.mbH; mbY++) {
		const part = d.parts[mbY & (d.parts.length - 1)];
		for (let i: int32 = 0; i < 4; i++) { d.leftModes[i] = Prediction.Dc; }
		for (let mbX: int32 = 0; mbX < d.mbW; mbX++) { d.parseIntraMode(mbX); }
		if (d.modes.eof) { return false; }
		d.leftNz = 0;
		d.leftNzDc = 0;
		d.startRow(mbY);
		for (let mbX: int32 = 0; mbX < d.mbW; mbX++) {
			if (!d.decodeMacroblock(mbX, part)) { return false; }
			d.reconstruct(mbX, mbY);
		}
		if (d.filterLevel == 0) { continue; }
		for (let mbX: int32 = 0; mbX < d.mbW; mbX++) {
			if (d.limit[mbX] == 0) { continue; }
			if (d.simpleFilter) {
				d.filterSimple(mbX, mbY);
			} else {
				d.filterComplex(mbX, mbY);
			}
		}
	}
	return true;
}

// VP8GetInfo and VP8Decode: the frame in bytes[start, start + size).
export function decodeVp8(bytes: uint8[], start: int32, size: int32): Result<Pixels, string> {
	if (size < FRAME_HEADER_SIZE) { return Result.err("truncated VP8 header"); }
	const bits = (bytes[start] as int32) | ((bytes[start + 1] as int32) << 8)
		| ((bytes[start + 2] as int32) << 16);
	if (bytes[start + 3] != 0x9D || bytes[start + 4] != 0x01 || bytes[start + 5] != 0x2A) {
		return Result.err("bad VP8 signature");
	}
	if ((bits & 1) != 0) { return Result.err("not a VP8 key frame"); }
	if (((bits >> 1) & 7) > 3) { return Result.err("unknown VP8 profile"); }
	if (((bits >> 4) & 1) == 0) { return Result.err("VP8 frame not displayable"); }
	const width = ((bytes[start + 6] as int32) | ((bytes[start + 7] as int32) << 8)) & 0x3FFF;
	const height = ((bytes[start + 8] as int32) | ((bytes[start + 9] as int32) << 8)) & 0x3FFF;
	if (width == 0 || height == 0) { return Result.err("empty VP8 frame"); }
	const modesSize = bits >> 5;
	const modesStart = start + FRAME_HEADER_SIZE;
	const end = start + size;
	if (modesSize > end - modesStart) { return Result.err("bad VP8 partition length"); }

	const modes = new BitReader(bytes, modesStart, modesSize);
	if (!modes.start()) { return Result.err("bad VP8 first partition"); }
	modes.getFlag();
	modes.getFlag();
	const d = new FrameDecoder(bytes, modes, width, height);
	if (!d.parseSegmentHeader()) { return Result.err("bad VP8 segment header"); }
	if (!d.parseFilterHeader()) { return Result.err("bad VP8 filter header"); }
	if (!d.parsePartitions(modesStart + modesSize, end)) { return Result.err("bad VP8 partitions"); }
	d.parseQuant();
	modes.getFlag();
	d.parseProbas();
	d.precomputeFilterStrengths();
	if (!d.parseFrame()) { return Result.err("truncated VP8 frame"); }

	let pixels: uint32[] = new Array<uint32>(width * height);
	for (let y: int32 = 0; y < height; y++) { d.emitRow(pixels, y); }
	return Result.ok({ pixels: move pixels, width: width, height: height });
}
