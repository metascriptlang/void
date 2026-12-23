// Void Asset — the VP8L decoder: libwebp's lossless path (Huffman groups, LZ77, colour cache and the
// four inverse transforms) and the ALPH plane that carries a lossy image's alpha, alike on every
// target. libwebp keeps a window of rows; this keeps the whole image.
// Copyright 2010 Google Inc., under libwebp-COPYING.txt.

import { Pixels } from "./imageTypes";
import { zeros32, zeros8 } from "./stbCommon";

const MAGIC: int32 = 0x2F;
const LITERALS: int32 = 256;
const LENGTH_CODES: int32 = 24;
const DISTANCE_CODES: int32 = 40;
const CACHE_CODES: int32 = LITERALS + LENGTH_CODES;
const MAX_CODE_LENGTH: int32 = 15;
const MAX_CACHE_BITS: int32 = 11;
const ROOT_BITS: int32 = 8;
const LENGTHS_ROOT_BITS: int32 = 7;
const OPAQUE_BLACK: uint32 = 0xFF000000;
const HASH_MULTIPLIER: uint32 = 0x1E35A7BD;

const GREEN: int32 = 0;
const RED: int32 = 1;
const BLUE: int32 = 2;
const ALPHA: int32 = 3;
const DISTANCE: int32 = 4;
const TREES: int32 = 5;

const ALPHABETS: readonly int32[] = [CACHE_CODES, LITERALS, LITERALS, LITERALS, DISTANCE_CODES];
const CODE_LENGTH_ORDER: readonly int32[] = [
	17, 18, 0, 1, 2, 3, 4, 5, 16, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15,
];
const REPEAT_EXTRA_BITS: readonly int32[] = [2, 3, 7];
const REPEAT_OFFSETS: readonly int32[] = [3, 3, 11];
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

enum TransformKind {
	Predictor,
	CrossColor,
	SubtractGreen,
	ColorIndexing,
}

const TRANSFORM_KINDS: readonly TransformKind[] = [
	TransformKind.Predictor, TransformKind.CrossColor,
	TransformKind.SubtractGreen, TransformKind.ColorIndexing,
];

class Transform {
	kind: TransformKind;
	bits: int32;
	width: int32;
	data: uint32[];

	constructor(kind: TransformKind, bits: int32, width: int32, data: uint32[]) {
		this.kind = kind;
		this.bits = bits;
		this.width = width;
		this.data = data;
	}
}

enum GroupKind {
	OneColor,
	GreenOnly,
	Full,
}

class HuffmanGroup {
	kind: GroupKind = GroupKind.Full;
	color: uint32 = 0;
	trees: int32[] = zeros32(TREES);
}

// Reads past the end give zeros. A stream shorter than libwebp's 64-bit window has ended only
// once that window is spent.
class BitReader {
	bytes: uint8[];
	pos: int32;
	end: int32;
	limit: int32;
	value: uint32 = 0;
	bits: int32 = 0;

	constructor(bytes: uint8[], start: int32, size: int32) {
		this.bytes = bytes;
		this.pos = start;
		this.end = start + size;
		this.limit = start + Math.max(size, 8);
	}
}

function fill(this br: BitReader): void {
	while (br.bits <= 24) {
		if (br.pos < br.end) {
			br.value = br.value | ((br.bytes[br.pos] as uint32) << (br.bits as uint32));
		}
		br.pos++;
		br.bits += 8;
	}
}

function consume(this br: BitReader, count: int32): void {
	br.value = br.value >> (count as uint32);
	br.bits -= count;
}

function ended(this br: BitReader): boolean {
	return br.pos > br.limit && (br.pos - br.limit) * 8 > br.bits;
}

function readBits(this br: BitReader, count: int32): int32 {
	if (br.bits < count) { br.fill(); }
	const v = (br.value & (((1 as uint32) << (count as uint32)) - 1)) as int32;
	br.consume(count);
	return v;
}

// A table entry is symbol * 256 + length. A root entry longer than the root's bits holds the
// distance from itself to its second table.
function readSymbol(this br: BitReader, tables: int32[], root: int32): int32 {
	if (br.bits < MAX_CODE_LENGTH) { br.fill(); }
	let at = root + ((br.value & 0xFF) as int32);
	let entry = tables[at];
	let length = entry & 0xFF;
	if (length > ROOT_BITS) {
		const mask = (1 << (length - ROOT_BITS)) - 1;
		br.consume(ROOT_BITS);
		at += (entry >> 8) + ((br.value & (mask as uint32)) as int32);
		entry = tables[at];
		length = entry & 0xFF;
	}
	br.consume(length);
	return entry >> 8;
}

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

class LosslessDecoder {
	br: BitReader;
	transforms: Transform[] = [];
	seen: BitSet<TransformKind> = 0 as BitSet<TransformKind>;
	tables: int32[] = [];
	tablesEnd: int32 = 0;
	codeLengths: int32[] = zeros32(CACHE_CODES + (1 << MAX_CACHE_BITS));
	sorted: int32[] = zeros32(CACHE_CODES + (1 << MAX_CACHE_BITS));

	constructor(bytes: uint8[], start: int32, size: int32) {
		this.br = new BitReader(bytes, start, size);
	}
}

function reserveTable(this d: LosslessDecoder, size: int32): void {
	d.tablesEnd += size;
	while (d.tables.length < d.tablesEnd) { d.tables.push(0); }
}

function replicate(tables: int32[], at: int32, step: int32, end: int32, entry: int32): void {
	for (let i: int32 = 0; i < end; i += step) { tables[at + i] = entry; }
}

// The bit-reversed code after key.
function nextKey(key: int32, length: int32): int32 {
	let step = 1 << (length - 1);
	while ((key & step) != 0) { step = step >> 1; }
	return step != 0 ? (key & (step - 1)) + step : key;
}

function secondTableBits(count: int32[], codeLength: int32, rootBits: int32): int32 {
	let length = codeLength;
	let left = 1 << (length - rootBits);
	while (length < MAX_CODE_LENGTH) {
		left -= count[length];
		if (left <= 0) { break; }
		length++;
		left = left << 1;
	}
	return length - rootBits;
}

// VP8LBuildHuffmanTable: appends the tree of lengths[0, size) and answers its root, -1 when the
// lengths are not one full tree.
function buildTree(this d: LosslessDecoder, lengths: int32[], size: int32, rootBits: int32): int32 {
	const count = zeros32(MAX_CODE_LENGTH + 1);
	const offset = zeros32(MAX_CODE_LENGTH + 2);
	for (let s: int32 = 0; s < size; s++) { count[lengths[s]]++; }
	if (count[0] == size) { return -1; }
	for (let n: int32 = 1; n <= MAX_CODE_LENGTH; n++) {
		if (count[n] > 1 << n) { return -1; }
		offset[n + 1] = offset[n] + count[n];
	}
	const used = offset[MAX_CODE_LENGTH + 1];
	for (let s: int32 = 0; s < size; s++) {
		const n = lengths[s];
		if (n > 0) {
			d.sorted[offset[n]] = s;
			offset[n]++;
		}
	}

	const root = d.tablesEnd;
	const rootSize = 1 << rootBits;
	d.reserveTable(rootSize);
	if (used == 1) {
		replicate(d.tables, root, 1, rootSize, d.sorted[0] << 8);
		return root;
	}

	let key: int32 = 0;
	let nodes: int32 = 1;
	let open: int32 = 1;
	let next: int32 = 0;
	for (let n: int32 = 1; n <= rootBits; n++) {
		open = open << 1;
		nodes += open;
		open -= count[n];
		if (open < 0) { return -1; }
		for (let c: int32 = 0; c < count[n]; c++) {
			replicate(d.tables, root + key, 1 << n, rootSize - key, (d.sorted[next] << 8) | n);
			next++;
			key = nextKey(key, n);
		}
		count[n] = 0;
	}
	let low: int32 = -1;
	let table: int32 = root;
	let tableSize: int32 = rootSize;
	for (let n = rootBits + 1; n <= MAX_CODE_LENGTH; n++) {
		open = open << 1;
		nodes += open;
		open -= count[n];
		if (open < 0) { return -1; }
		while (count[n] > 0) {
			if ((key & (rootSize - 1)) != low) {
				const bits = secondTableBits(count, n, rootBits);
				tableSize = 1 << bits;
				table = d.tablesEnd;
				d.reserveTable(tableSize);
				low = key & (rootSize - 1);
				d.tables[root + low] = ((table - root - low) << 8) | (bits + rootBits);
			}
			const at = key >> rootBits;
			replicate(
				d.tables, table + at, 1 << (n - rootBits), tableSize - at,
				(d.sorted[next] << 8) | (n - rootBits),
			);
			next++;
			key = nextKey(key, n);
			count[n]--;
		}
	}
	return nodes == 2 * used - 1 ? root : -1;
}

function readCodeLengths(this d: LosslessDecoder, size: int32): boolean {
	const br = d.br;
	const lengthLengths = zeros32(CODE_LENGTH_ORDER.length);
	const codes = br.readBits(4) + 4;
	for (let i: int32 = 0; i < codes; i++) { lengthLengths[CODE_LENGTH_ORDER[i]] = br.readBits(3); }
	const end = d.tablesEnd;
	const root = d.buildTree(lengthLengths, lengthLengths.length, LENGTHS_ROOT_BITS);
	d.tablesEnd = end;
	if (root < 0) { return false; }

	let left = size;
	if (br.readBits(1) != 0) {
		const bits = 2 + 2 * br.readBits(3);
		left = 2 + br.readBits(bits);
		if (left > size) { return false; }
	}
	let previous: int32 = 8;
	let symbol: int32 = 0;
	while (symbol < size && left > 0) {
		left--;
		if (br.bits < LENGTHS_ROOT_BITS) { br.fill(); }
		const entry = d.tables[root + ((br.value & 0x7F) as int32)];
		br.consume(entry & 0xFF);
		if (br.ended()) { return false; }
		const code = entry >> 8;
		if (code < 16) {
			d.codeLengths[symbol] = code;
			symbol++;
			if (code != 0) { previous = code; }
		} else {
			const repeat = br.readBits(REPEAT_EXTRA_BITS[code - 16]) + REPEAT_OFFSETS[code - 16];
			if (symbol + repeat > size) { return false; }
			const length = code == 16 ? previous : 0;
			for (let i: int32 = 0; i < repeat; i++) { d.codeLengths[symbol + i] = length; }
			symbol += repeat;
		}
	}
	return !br.ended();
}

function readTree(this d: LosslessDecoder, size: int32): int32 {
	const br = d.br;
	const lengths = d.codeLengths;
	for (let i: int32 = 0; i < size; i++) { lengths[i] = 0; }
	if (br.readBits(1) != 0) {
		const two = br.readBits(1) != 0;
		const wide = br.readBits(1) != 0;
		lengths[br.readBits(wide ? 8 : 1)] = 1;
		if (two) { lengths[br.readBits(8)] = 1; }
	} else if (!d.readCodeLengths(size)) {
		return -1;
	}
	if (br.ended()) { return -1; }
	return d.buildTree(lengths, size, ROOT_BITS);
}

function readGroup(this d: LosslessDecoder, cacheSize: int32): HuffmanGroup | null {
	const group = new HuffmanGroup();
	for (let t: int32 = 0; t < TREES; t++) {
		const root = d.readTree(t == GREEN ? ALPHABETS[t] + cacheSize : ALPHABETS[t]);
		if (root < 0) { return null; }
		group.trees[t] = root;
	}
	const green = d.tables[group.trees[GREEN]];
	const red = d.tables[group.trees[RED]];
	const blue = d.tables[group.trees[BLUE]];
	const alpha = d.tables[group.trees[ALPHA]];
	const distance = d.tables[group.trees[DISTANCE]];
	if (((red | blue | alpha) & 0xFF) == 0) {
		group.kind = GroupKind.GreenOnly;
		group.color = (((alpha >> 8) as uint32) << 24) | (((red >> 8) as uint32) << 16)
			| ((blue >> 8) as uint32);
		if (((green | distance) & 0xFF) == 0 && green >> 8 < LITERALS) {
			group.kind = GroupKind.OneColor;
			group.color = group.color | (green as uint32);
		}
	}
	return group;
}

function subSampleSize(size: int32, bits: int32): int32 {
	return (size + (1 << bits) - 1) >> bits;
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

function addPixels(a: uint32, b: uint32): uint32 {
	const alphaGreen = (a & 0xFF00FF00) + (b & 0xFF00FF00);
	const redBlue = (a & 0x00FF00FF) + (b & 0x00FF00FF);
	return (alphaGreen & 0xFF00FF00) | (redBlue & 0x00FF00FF);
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

function average2(a: uint32, b: uint32): uint32 {
	return (((a ^ b) & 0xFEFEFEFE) >> 1) + (a & b);
}

function channel(pixel: uint32, shift: uint32): int32 {
	return ((pixel >> shift) & 0xFF) as int32;
}

function select(top: uint32, left: uint32, corner: uint32): uint32 {
	let score: int32 = 0;
	for (let shift: uint32 = 0; shift < 32; shift += 8) {
		const c = channel(corner, shift);
		score += (Math.abs(channel(left, shift) - c) - Math.abs(channel(top, shift) - c)) as int32;
	}
	return score <= 0 ? top : left;
}

function clip8(v: int32): uint32 {
	return (v < 0 ? 0 : v > 255 ? 255 : v) as uint32;
}

function addSubtractFull(left: uint32, top: uint32, corner: uint32): uint32 {
	let out: uint32 = 0;
	for (let shift: uint32 = 0; shift < 32; shift += 8) {
		const v = channel(left, shift) + channel(top, shift) - channel(corner, shift);
		out = out | (clip8(v) << shift);
	}
	return out;
}

function addSubtractHalf(left: uint32, top: uint32, corner: uint32): uint32 {
	const average = average2(left, top);
	let out: uint32 = 0;
	for (let shift: uint32 = 0; shift < 32; shift += 8) {
		const a = channel(average, shift);
		out = out | (clip8(a + (a - channel(corner, shift)) / 2) << shift);
	}
	return out;
}

function predict(mode: int32, left: uint32, corner: uint32, top: uint32, topRight: uint32): uint32 {
	return match (mode) {
		1 => left,
		2 => top,
		3 => topRight,
		4 => corner,
		5 => average2(average2(left, topRight), top),
		6 => average2(left, corner),
		7 => average2(left, top),
		8 => average2(corner, top),
		9 => average2(top, topRight),
		10 => average2(average2(left, corner), average2(top, topRight)),
		11 => select(top, left, corner),
		12 => addSubtractFull(left, top, corner),
		13 => addSubtractHalf(left, top, corner),
		_ => OPAQUE_BLACK,
	};
}

// The last pixel of a row takes the first of its own row as its top right, as libwebp does.
function undoPredictor(t: Transform, data: uint32[], height: int32): void {
	const width = t.width;
	data[0] = addPixels(data[0], OPAQUE_BLACK);
	for (let x: int32 = 1; x < width; x++) { data[x] = addPixels(data[x], data[x - 1]); }
	const tiles = subSampleSize(width, t.bits);
	for (let y: int32 = 1; y < height; y++) {
		const row = y * width;
		const modes = (y >> t.bits) * tiles;
		data[row] = addPixels(data[row], data[row - width]);
		let left = data[row];
		for (let x: int32 = 1; x < width; x++) {
			const at = row + x;
			const mode = ((t.data[modes + (x >> t.bits)] >> 8) & 0x0F) as int32;
			const above = at - width;
			left = addPixels(data[at], predict(mode, left, data[above - 1], data[above], data[above + 1]));
			data[at] = left;
		}
	}
}

function signed8(v: int32): int32 {
	return ((v & 0xFF) ^ 0x80) - 0x80;
}

function undoCrossColor(t: Transform, data: uint32[], height: int32): void {
	const width = t.width;
	const tiles = subSampleSize(width, t.bits);
	for (let y: int32 = 0; y < height; y++) {
		for (let x: int32 = 0; x < width; x++) {
			const at = y * width + x;
			const code = t.data[(y >> t.bits) * tiles + (x >> t.bits)];
			const pixel = data[at];
			const green = signed8(channel(pixel, 8));
			const red = (channel(pixel, 16) + ((signed8(channel(code, 0)) * green) >> 5)) & 0xFF;
			const blue = channel(pixel, 0) + ((signed8(channel(code, 8)) * green) >> 5)
				+ ((signed8(channel(code, 16)) * signed8(red)) >> 5);
			data[at] = (pixel & 0xFF00FF00) | ((red as uint32) << 16) | ((blue & 0xFF) as uint32);
		}
	}
}

function undoSubtractGreen(data: uint32[]): void {
	for (let i: int32 = 0; i < data.length; i++) {
		const pixel = data[i];
		const green = (pixel >> 8) & 0xFF;
		data[i] = (pixel & 0xFF00FF00) | (((pixel & 0x00FF00FF) + ((green << 16) | green)) & 0x00FF00FF);
	}
}

function undoColorIndexing(t: Transform, data: uint32[], height: int32): uint32[] {
	const width = t.width;
	const packedWidth = subSampleSize(width, t.bits);
	const bitsPerPixel = 8 >> t.bits;
	const mask: uint32 = ((1 << bitsPerPixel) - 1) as uint32;
	const inByte = (1 << t.bits) - 1;
	const out: uint32[] = new Array<uint32>(width * height);
	for (let y: int32 = 0; y < height; y++) {
		for (let x: int32 = 0; x < width; x++) {
			const packed = (data[y * packedWidth + (x >> t.bits)] >> 8) & 0xFF;
			const shift = ((x & inByte) * bitsPerPixel) as uint32;
			out[y * width + x] = t.data[((packed >> shift) & mask) as int32];
		}
	}
	return out;
}

// ARGB words, one per pixel.
function decodeArgb(this d: LosslessDecoder, width: int32, height: int32): Result<uint32[], string> {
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

// VP8LDecodeImage: the stream in bytes[start, start + size).
export function decodeVp8l(bytes: uint8[], start: int32, size: int32): Result<Pixels, string> {
	const d = new LosslessDecoder(bytes, start, size);
	if (d.br.readBits(8) != MAGIC) { return Result.err("bad VP8L signature"); }
	const width = d.br.readBits(14) + 1;
	const height = d.br.readBits(14) + 1;
	d.br.readBits(1);
	if (d.br.readBits(3) != 0) { return Result.err("unknown VP8L version"); }
	if (d.br.ended()) { return Result.err("truncated VP8L header"); }
	let pixels = try d.decodeArgb(width, height);
	for (let i: int32 = 0; i < pixels.length; i++) {
		const argb = pixels[i];
		pixels[i] = (argb & 0xFF00FF00) | ((argb >> 16) & 0xFF) | ((argb & 0xFF) << 16);
	}
	return Result.ok({ pixels: move pixels, width: width, height: height });
}

// By their number in the chunk.
enum AlphaFilter {
	None,
	Horizontal,
	Vertical,
	Gradient,
}

const ALPHA_FILTERS: readonly AlphaFilter[] = [
	AlphaFilter.None, AlphaFilter.Horizontal, AlphaFilter.Vertical, AlphaFilter.Gradient,
];

function undoAlphaFilter(plane: uint8[], width: int32, filter: AlphaFilter): void {
	if (filter == AlphaFilter.None) { return; }
	for (let at: int32 = 1; at < plane.length; at++) {
		const firstRow = at < width;
		const firstColumn = at % width == 0;
		const left = firstColumn ? 0 : plane[at - 1] as int32;
		const top = firstRow ? 0 : plane[at - width] as int32;
		let prediction = left;
		if (!firstRow && (firstColumn || filter == AlphaFilter.Vertical)) {
			prediction = top;
		} else if (!firstRow && filter == AlphaFilter.Gradient) {
			prediction = clip8(left + top - (plane[at - width - 1] as int32)) as int32;
		}
		plane[at] = (((plane[at] as int32) + prediction) & 0xFF) as uint8;
	}
}

// An ALPH chunk in bytes[start, start + size): one alpha byte per pixel.
export function decodeAlphaPlane(
	bytes: uint8[], start: int32, size: int32, width: int32, height: int32,
): Result<uint8[], string> {
	if (size <= 1) { return Result.err("truncated WebP alpha"); }
	const header = bytes[start] as int32;
	const compression = header & 3;
	const preprocessing = (header >> 4) & 3;
	if (compression > 1 || preprocessing > 1 || header >> 6 != 0) {
		return Result.err("bad WebP alpha header");
	}
	const count = width * height;
	const plane = zeros8(count);
	if (compression == 0) {
		if (size - 1 < count) { return Result.err("truncated WebP alpha"); }
		for (let i: int32 = 0; i < count; i++) { plane[i] = bytes[start + 1 + i]; }
	} else {
		const d = new LosslessDecoder(bytes, start + 1, size - 1);
		const argb = try d.decodeArgb(width, height);
		for (let i: int32 = 0; i < count; i++) { plane[i] = ((argb[i] >> 8) & 0xFF) as uint8; }
	}
	undoAlphaFilter(plane, width, ALPHA_FILTERS[(header >> 2) & 3]);
	return Result.ok(plane);
}
