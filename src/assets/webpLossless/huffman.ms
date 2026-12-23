// Copyright 2010 Google Inc., under libwebp-COPYING.txt.

import { zeros32 } from "../stbCommon";
import { BitReader, consume, ended, fill, readBits } from "../bitReader";
import { CACHE_CODES, LITERALS, LosslessDecoder } from "./decoder";

const DISTANCE_CODES: int32 = 40;

const MAX_CODE_LENGTH: int32 = 15;

const ROOT_BITS: int32 = 8;
const LENGTHS_ROOT_BITS: int32 = 7;

export const GREEN: int32 = 0;
export const RED: int32 = 1;
export const BLUE: int32 = 2;
export const ALPHA: int32 = 3;
export const DISTANCE: int32 = 4;
const TREES: int32 = 5;

const ALPHABETS: readonly int32[] = [CACHE_CODES, LITERALS, LITERALS, LITERALS, DISTANCE_CODES];
const CODE_LENGTH_ORDER: readonly int32[] = [
	17, 18, 0, 1, 2, 3, 4, 5, 16, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15,
];
const REPEAT_EXTRA_BITS: readonly int32[] = [2, 3, 7];
const REPEAT_OFFSETS: readonly int32[] = [3, 3, 11];

export enum GroupKind {
	OneColor,
	GreenOnly,
	Full,
}

export class HuffmanGroup {
	kind: GroupKind = GroupKind.Full;
	color: uint32 = 0;
	trees: int32[] = zeros32(TREES);
}

// A table entry is symbol * 256 + length. A root entry longer than the root's bits holds the
// distance from itself to its second table.
@inline
export function readSymbol(this br: BitReader, tables: int32[], root: int32): int32 {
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

export function readGroup(this d: LosslessDecoder, cacheSize: int32): HuffmanGroup | null {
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
