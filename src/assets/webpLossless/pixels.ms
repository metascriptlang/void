// Copyright 2010 Google Inc., under libwebp-COPYING.txt.

import { BitReader, ended, readBits } from "../bitReader";
import { CACHE_CODES, LITERALS, LosslessDecoder, MAX_CACHE_BITS } from "./decoder";
import {
	ALPHA, BLUE, DISTANCE, GREEN, GroupKind, HuffmanGroup, RED, readGroup, readSymbol,
} from "./huffman";
import {
	Transform, TransformKind, addPixels, subSampleSize, undoColorIndexing, undoCrossColor,
	undoPredictor,
	undoSubtractGreen,
} from "./transforms";

const HASH_MULTIPLIER: uint32 = 0x1E35A7BD;

const CODE_TO_PLANE: readonly int32[] = [
	0x18, 0x07, 0x17, 0x19, 0x28, 0x06, 0x27, 0x29, 0x16, 0x1A, 0x26, 0x2A, 0x38, 0x05, 0x37,
	0x39, 0x15, 0x1B, 0x36, 0x3A, 0x25, 0x2B, 0x48, 0x04, 0x47, 0x49, 0x14, 0x1C, 0x35, 0x3B,
	0x46, 0x4A, 0x24, 0x2C, 0x58, 0x45, 0x4B, 0x34, 0x3C, 0x03, 0x57, 0x59, 0x13, 0x1D, 0x56,
	0x5A, 0x23, 0x2D, 0x44, 0x4C, 0x55, 0x5B, 0x33, 0x3D, 0x68, 0x02, 0x67, 0x69, 0x12, 0x1E,
	0x66, 0x6A, 0x22, 0x2E, 0x54, 0x5C, 0x43, 0x4D, 0x65, 0x6B, 0x32, 0x3E, 0x78, 0x01, 0x77,
	0x79, 0x53, 0x5D, 0x11, 0x1F, 0x64, 0x6C, 0x42, 0x4E, 0x76, 0x7A, 0x21, 0x2F, 0x75, 0x7B,
	0x31, 0x3F, 0x63, 0x6D, 0x52, 0x5E, 0x00, 0x74, 0x7C, 0x41, 0x4F, 0x10, 0x20, 0x62, 0x6E,
	0x30, 0x73, 0x7D, 0x51, 0x5F, 0x40, 0x72, 0x7E, 0x61, 0x6F, 0x50, 0x71, 0x7F, 0x60, 0x70,
];

const TRANSFORM_KINDS: readonly TransformKind[] = [
	TransformKind.Predictor, TransformKind.CrossColor,
	TransformKind.SubtractGreen, TransformKind.ColorIndexing,
];

// Lengths and distances share one prefix code.
function readCopyValue(this br: BitReader, symbol: int32): int32 {
	if (symbol < 4) { return symbol + 1; }
	const extra = (symbol - 2) >> 1;
	return ((2 + (symbol & 1)) << extra) + br.readBits(extra) + 1;
}

function planeCodeToDistance(width: int32, code: int32): int32 {
	if (code > CODE_TO_PLANE.length) { return code - CODE_TO_PLANE.length; }
	const plane = CODE_TO_PLANE[code - 1];
	return Math.max((plane >> 4) * width + 8 - (plane & 0x0F), 1);
}

function copyPixels(data: uint32[], at: int32, distance: int32, length: int32): void {
	for (let i = at; i < at + length; i++) { data[i] = data[i - distance]; }
}

function readPixels(
	this d: LosslessDecoder, width: int32, height: int32, groups: HuffmanGroup[],
	groupImage: uint32[], groupBits: int32, cacheBits: int32,
): Result<uint32[], string> {
	const br = d.br;
	const tables = d.tables;
	const total = width * height;
	let data: uint32[] = new Array<uint32>(total);
	const cache: uint32[] = new Array<uint32>(cacheBits > 0 ? 1 << cacheBits : 0);
	for (let i: int32 = 0; i < cache.length; i++) { cache[i] = 0; }
	const cacheShift = (32 - cacheBits) as uint32;
	let cached: int32 = 0;
	const groupsAcross = subSampleSize(width, groupBits);
	let at: int32 = 0;
	while (at < total) {
		const y = at / width;
		const x = at - y * width;
		let blockEnd = (y + 1) * width;
		let group = groups[0];
		if (groupBits > 0) {
			const tile = x >> groupBits;
			group = groups[groupImage[(y >> groupBits) * groupsAcross + tile] as int32];
			blockEnd = Math.min(blockEnd, y * width + ((tile + 1) << groupBits));
		}
		const color = group.color;
		if (group.kind == GroupKind.OneColor) {
			while (at < blockEnd) {
				data[at] = color;
				at++;
			}
			continue;
		}
		const greenOnly = group.kind == GroupKind.GreenOnly;
		const green = group.trees[GREEN];
		const red = group.trees[RED];
		const blue = group.trees[BLUE];
		const alpha = group.trees[ALPHA];
		while (at < blockEnd) {
			const code = br.readSymbol(tables, green);
			if (code < LITERALS) {
				let pixel = color | ((code as uint32) << 8);
				if (!greenOnly) {
					pixel = pixel | ((br.readSymbol(tables, red) as uint32) << 16);
					pixel = pixel | (br.readSymbol(tables, blue) as uint32);
					pixel = pixel | ((br.readSymbol(tables, alpha) as uint32) << 24);
				}
				if (br.ended()) { return Result.err("truncated VP8L pixels"); }
				data[at] = pixel;
				at++;
			} else if (code < CACHE_CODES) {
				const length = br.readCopyValue(code - LITERALS);
				const symbol = br.readSymbol(tables, group.trees[DISTANCE]);
				const distance = planeCodeToDistance(width, br.readCopyValue(symbol));
				if (br.ended()) { return Result.err("truncated VP8L pixels"); }
				if (at < distance || total - at < length) { return Result.err("bad VP8L copy"); }
				copyPixels(data, at, distance, length);
				at += length;
			} else {
				if (br.ended()) { return Result.err("truncated VP8L pixels"); }
				while (cached < at) {
					const pixel = data[cached];
					cache[((pixel * HASH_MULTIPLIER) >> cacheShift) as int32] = pixel;
					cached++;
				}
				data[at] = cache[code - CACHE_CODES];
				at++;
			}
		}
	}
	return Result.ok(move data);
}

// The used indices of a group image, renumbered from 0 in order of first use; -1 is unused.
function compactGroups(image: uint32[], groupCount: int32): int32[] {
	const mapping: int32[] = new Array<int32>(groupCount);
	for (let i: int32 = 0; i < groupCount; i++) { mapping[i] = -1; }
	let used: int32 = 0;
	for (let i: int32 = 0; i < image.length; i++) {
		const group = image[i] as int32;
		if (mapping[group] < 0) {
			mapping[group] = used;
			used++;
		}
		image[i] = mapping[group] as uint32;
	}
	return mapping;
}

// DecodeImageStream after its transforms: the colour cache, the Huffman groups and the pixels.
// Only the main image may hold a group image.
function readImage(
	this d: LosslessDecoder, width: int32, height: int32, isMain: boolean,
): Result<uint32[], string> {
	const br = d.br;
	let cacheBits: int32 = 0;
	if (br.readBits(1) != 0) {
		cacheBits = br.readBits(4);
		if (cacheBits < 1 || cacheBits > MAX_CACHE_BITS) { return Result.err("bad VP8L colour cache"); }
	}
	let groupImage: uint32[] = [];
	let groupBits: int32 = 0;
	let groupCount: int32 = 1;
	let mapping: int32[] = [0];
	if (isMain && br.readBits(1) != 0) {
		groupBits = 2 + br.readBits(3);
		groupImage = try d.readImage(
			subSampleSize(width, groupBits), subSampleSize(height, groupBits), false,
		);
		for (let i: int32 = 0; i < groupImage.length; i++) {
			groupImage[i] = (groupImage[i] >> 8) & 0xFFFF;
			groupCount = Math.max(groupCount, (groupImage[i] as int32) + 1);
		}
		mapping = compactGroups(groupImage, groupCount);
	}
	if (br.ended()) { return Result.err("truncated VP8L header"); }
	if (((br.limit - br.pos) as int64) * 8 + br.bits < (groupCount as int64) * 20) {
		return Result.err("more VP8L groups than the stream holds");
	}

	d.tablesEnd = 0;
	const cacheSize = cacheBits > 0 ? 1 << cacheBits : 0;
	let used: int32 = 0;
	for (let i: int32 = 0; i < groupCount; i++) {
		if (mapping[i] >= 0) { used++; }
	}
	const groups: HuffmanGroup[] = new Array<HuffmanGroup>(used);
	for (let i: int32 = 0; i < groupCount; i++) {
		const end = d.tablesEnd;
		const group = d.readGroup(cacheSize);
		if (group === null) { return Result.err("bad VP8L Huffman code"); }
		if (mapping[i] < 0) {
			d.tablesEnd = end;
		} else {
			groups[mapping[i]] = group;
		}
	}
	return d.readPixels(width, height, groups, groupImage, groupBits, cacheBits);
}

// Answers the width the next stage decodes at, which a palette of 16 colours or fewer narrows.
function readTransform(this d: LosslessDecoder, width: int32, height: int32): Result<int32, string> {
	const br = d.br;
	const kind = TRANSFORM_KINDS[br.readBits(2)];
	if (d.seen.has(kind)) { return Result.err("repeated VP8L transform"); }
	d.seen |= kind;
	if (kind == TransformKind.SubtractGreen) {
		d.transforms.push(new Transform(kind, 0, width, []));
		return Result.ok(width);
	}
	if (kind == TransformKind.ColorIndexing) {
		const colors = br.readBits(8) + 1;
		const bits = colors > 16 ? 0 : colors > 4 ? 1 : colors > 2 ? 2 : 3;
		const deltas = try d.readImage(colors, 1, false);
		const palette: uint32[] = new Array<uint32>(1 << (8 >> bits));
		let color: uint32 = 0;
		for (let i: int32 = 0; i < palette.length; i++) {
			color = i < colors ? addPixels(deltas[i], color) : 0;
			palette[i] = color;
		}
		d.transforms.push(new Transform(kind, bits, width, palette));
		return Result.ok(subSampleSize(width, bits));
	}
	const bits = 2 + br.readBits(3);
	const data = try d.readImage(subSampleSize(width, bits), subSampleSize(height, bits), false);
	d.transforms.push(new Transform(kind, bits, width, data));
	return Result.ok(width);
}

// ARGB words, one per pixel.
export function decodeArgb(
	this d: LosslessDecoder, width: int32, height: int32,
): Result<uint32[], string> {
	let codedWidth = width;
	while (d.br.readBits(1) != 0) { codedWidth = try d.readTransform(codedWidth, height); }
	let data = try d.readImage(codedWidth, height, true);
	for (let i = d.transforms.length - 1; i >= 0; i--) {
		const t = d.transforms[i];
		match (t.kind) {
			TransformKind.Predictor => undoPredictor(t, data, height),
			TransformKind.CrossColor => undoCrossColor(t, data, height),
			TransformKind.SubtractGreen => undoSubtractGreen(data),
			TransformKind.ColorIndexing => { data = undoColorIndexing(t, data, height); },
		};
	}
	return Result.ok(move data);
}
