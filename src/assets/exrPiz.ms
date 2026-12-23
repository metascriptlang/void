// OpenEXR's PIZ compression, and the Huffman coding it shares with DWA, as OpenEXR reads them
// (OpenEXRCore internal_piz.c, internal_huf.c @v3.4.6; three.js EXRLoader.js:178-796, 1421-1521
// @61de141). Codes longer than the lookup are found by their length, as internal_huf.c's fast decoder does.

import { lengthAt, uint16At } from "./littleEndian";
import { BROKEN_CHUNK, ExrChunk, ExrPlane, wordsEach } from "./exrChunk";
import { zeros16, zeros8 } from "./stbCommon";

const SYMBOLS: int32 = 65537;
const LOOKUP_BITS: int32 = 14;
const LOOKUP: int32 = 16384;
const LONG_CODE: uint32 = 255;
// A chunk is too small to need a code this long: a code of n bits takes Fibonacci(n) samples.
const LONGEST_CODE: int32 = 48;
const HEADER_BYTES: int32 = 20;
const SHORT_ZERO_RUN: int32 = 59;
const LONG_ZERO_RUN: int32 = 63;
const BITMAP_BYTES: int32 = 8192;
const NARROW: int32 = 16384;

class Codes {
	// A symbol and its code's length in the low byte; LONG_CODE there leads to a longer code, 0 to none.
	lookup: Vec<uint32> = new Array(LOOKUP);
	// By length: the first code, how many there are, and where their symbols start in `sorted`.
	first: Vec<uint64> = new Array(LONGEST_CODE + 1);
	count: Vec<int32> = new Array(LONGEST_CODE + 1);
	start: Vec<int32> = new Array(LONGEST_CODE + 1);
	sorted: Vec<int32> = [];
	longest: int32 = 0;
}

// The code lengths of symbols `least` to `most`, 6 bits each with runs of zero, into `lengths`.
// Answers where the coded words start, or -1.
function readLengths(source: Readonly<Span<uint8>>, least: int32, most: int32, lengths: Span<uint8>): int32 {
	let bits: uint32 = 0;
	let held: int32 = 0;
	let at: int32 = HEADER_BYTES;
	let symbol: int32 = least;
	while (symbol <= most) {
		if (held < 6) {
			if (at >= source.length) { return -1; }
			bits = (bits << 8) | (source[at] as uint32);
			at++;
			held += 8;
		}
		held -= 6;
		const length: int32 = ((bits >> (held as uint32)) & 63) as int32;
		if (length < SHORT_ZERO_RUN) {
			if (length > LONGEST_CODE) { return -1; }
			lengths[symbol] = length as uint8;
			symbol++;
			continue;
		}
		let zeros: int32 = length - SHORT_ZERO_RUN + 2;
		if (length == LONG_ZERO_RUN) {
			if (held < 8) {
				if (at >= source.length) { return -1; }
				bits = (bits << 8) | (source[at] as uint32);
				at++;
				held += 8;
			}
			held -= 8;
			zeros = (((bits >> (held as uint32)) & 255) as int32) + 6;
		}
		if (zeros > most + 1 - symbol) { return -1; }
		symbol += zeros;
	}
	return at;
}

// Canonical codes: the longest are the lowest, and codes of one length go up with their symbols.
// Null when the lengths fit no such set.
function codesOf(lengths: Readonly<Span<uint8>>): Codes | null {
	const codes = new Codes();
	for (let i: int32 = 0; i < LOOKUP; i++) { codes.lookup[i] = 0; }
	for (let l: int32 = 0; l <= LONGEST_CODE; l++) { codes.count[l] = 0; codes.first[l] = 0; codes.start[l] = 0; }
	let used: int32 = 0;
	for (let i: int32 = 0; i < SYMBOLS; i++) {
		const length = lengths[i] as int32;
		if (length != 0) { codes.count[length]++; used++; }
	}
	let next: uint64 = 0;
	for (let l: int32 = LONGEST_CODE; l > 0; l--) {
		codes.first[l] = next;
		const past: uint64 = next + (codes.count[l] as uint64);
		if (past > ((1 as uint64) << (l as uint64))) { return null; }
		if (codes.count[l] > 0 && codes.longest == 0) { codes.longest = l; }
		next = past >> 1;
	}
	let at: int32 = 0;
	for (let l: int32 = 1; l <= LONGEST_CODE; l++) { codes.start[l] = at; at += codes.count[l]; }
	codes.sorted = new Array(used);
	let placed: Vec<int32> = new Array(LONGEST_CODE + 1);
	for (let l: int32 = 0; l <= LONGEST_CODE; l++) { placed[l] = 0; }
	for (let symbol: int32 = 0; symbol < SYMBOLS; symbol++) {
		const length = lengths[symbol] as int32;
		if (length == 0) { continue; }
		const rank: int32 = placed[length];
		placed[length]++;
		codes.sorted[codes.start[length] + rank] = symbol;
		const code: uint64 = codes.first[length] + (rank as uint64);
		if (length > LOOKUP_BITS) {
			const head = (code >> ((length - LOOKUP_BITS) as uint64)) as int32;
			if (codes.lookup[head] != 0 && codes.lookup[head] != LONG_CODE) { return null; }
			codes.lookup[head] = LONG_CODE;
		} else {
			const span: int32 = 1 << (LOOKUP_BITS - length);
			const from: int32 = (code as int32) * span;
			for (let i: int32 = from; i < from + span; i++) {
				if (codes.lookup[i] != 0) { return null; }
				codes.lookup[i] = ((symbol as uint32) << 8) | (length as uint32);
			}
		}
	}
	return codes;
}

// `count` words out of `coded` bits. The highest symbol of the table repeats the last word as often as
// the next 8 bits say.
function readWords(
	source: Readonly<Span<uint8>>, from: int32, coded: int64, codes: Codes, repeat: int32, count: int32,
): uint16[] | null {
	const words: uint16[] = new Array<uint16>(count);
	let bits: uint64 = 0;
	let held: int32 = 0;
	let left: int64 = coded;
	let at: int32 = from;
	let to: int32 = 0;
	while (left > 0) {
		while (held <= 48 && at < source.length) {
			bits = (bits << 8) | (source[at] as uint64);
			at++;
			held += 8;
		}
		const window: uint64 = held >= LOOKUP_BITS ? bits >> ((held - LOOKUP_BITS) as uint64) : bits << ((LOOKUP_BITS - held) as uint64);
		const entry: uint32 = codes.lookup[(window & 16383) as int32];
		let length: int32 = (entry & 255) as int32;
		let symbol: int32 = (entry >> 8) as int32;
		if (entry == LONG_CODE) {
			length = LOOKUP_BITS + 1;
			symbol = -1;
			while (length <= codes.longest && length <= held) {
				const code: uint64 = (bits >> ((held - length) as uint64)) & (((1 as uint64) << (length as uint64)) - 1);
				if (code >= codes.first[length] && code - codes.first[length] < (codes.count[length] as uint64)) {
					symbol = codes.sorted[codes.start[length] + ((code - codes.first[length]) as int32)];
					break;
				}
				length++;
			}
			if (symbol < 0) { return null; }
		}
		if (length == 0 || (length as int64) > left || length > held) { return null; }
		held -= length;
		left -= length as int64;
		if (symbol != repeat) {
			if (to >= count) { return null; }
			words[to] = symbol as uint16;
			to++;
			continue;
		}
		if (held < 8 && at < source.length) {
			bits = (bits << 8) | (source[at] as uint64);
			at++;
			held += 8;
		}
		if (held < 8 || left < 8 || to == 0) { return null; }
		held -= 8;
		left -= 8;
		const times: int32 = ((bits >> (held as uint64)) & 255) as int32;
		if (times > count - to) { return null; }
		const last = words[to - 1];
		for (let i: int32 = 0; i < times; i++) { words[to + i] = last; }
		to += times;
	}
	return to == count ? words : null;
}

// `count` words, or null when the stream is broken.
export function unhuffed(source: Readonly<Span<uint8>>, count: int32): uint16[] | null {
	if (source.length < HEADER_BYTES) { return null; }
	const least: int32 = lengthAt(source, 0);
	const most: int32 = lengthAt(source, 4);
	const coded: int32 = lengthAt(source, 12);
	if (least < 0 || most < least || most >= SYMBOLS || coded < 0) { return null; }
	const lengths: uint8[] = zeros8(SYMBOLS);
	const from: int32 = readLengths(source, least, most, lengths);
	if (from < 0 || ((coded as int64) + 7) / 8 > ((source.length - from) as int64)) { return null; }
	const codes = codesOf(lengths);
	return codes === null ? null : readWords(source, from, coded as int64, codes, most, count);
}

// The average and the difference of two samples back into the two: with 14 bits kept as they are, with
// 16 wrapped around.
@inline
function unpair(words: Span<uint16>, low: int32, high: int32, narrow: boolean): void {
	const l = words[low] as int32;
	const h = words[high] as int32;
	if (narrow) {
		const step: int32 = (h ^ 0x8000) - 0x8000;
		const sum: int32 = ((l ^ 0x8000) - 0x8000) + (step & 1) + (step >> 1);
		words[low] = (sum & 0xFFFF) as uint16;
		words[high] = ((sum - step) & 0xFFFF) as uint16;
	} else {
		const second: int32 = (l - (h >> 1)) & 0xFFFF;
		words[low] = ((h + second - 0x8000) & 0xFFFF) as uint16;
		words[high] = second as uint16;
	}
}

// The 2D Haar wavelet of `across` by `down` samples, `acrossStep` and `downStep` words apart.
function unwave(
	words: Span<uint16>, across: int32, acrossStep: int32, down: int32, downStep: int32, narrow: boolean,
): void {
	const shorter: int32 = Math.min(across, down);
	let wide: int32 = 1;
	while (wide <= shorter / 2) { wide = wide * 2; }
	let half: int32 = wide / 2;
	while (half >= 1) {
		const right: int32 = acrossStep * half;
		const below: int32 = downStep * half;
		let y: int32 = 0;
		for (; y <= down - wide; y += wide) {
			let at: int32 = y * downStep;
			for (let x: int32 = 0; x <= across - wide; x += wide) {
				unpair(words, at, at + below, narrow);
				unpair(words, at + right, at + right + below, narrow);
				unpair(words, at, at + right, narrow);
				unpair(words, at + below, at + right + below, narrow);
				at += acrossStep * wide;
			}
			if ((across & half) != 0) { unpair(words, at, at + below, narrow); }
		}
		if ((down & half) != 0) {
			let at: int32 = y * downStep;
			for (let x: int32 = 0; x <= across - wide; x += wide) {
				unpair(words, at, at + right, narrow);
				at += acrossStep * wide;
			}
		}
		wide = half;
		half = half / 2;
	}
}

export function readPiz(source: Readonly<Span<uint8>>, chunk: Readonly<ExrChunk>): Result<uint16[], string> {
	if (source.length < 8) { return Result.err(BROKEN_CHUNK); }
	const least: int32 = uint16At(source, 0);
	const most: int32 = uint16At(source, 2);
	const kept: int32 = Math.max(0, most - least + 1);
	if (most >= BITMAP_BYTES || kept > source.length - 8) { return Result.err(BROKEN_CHUNK); }
	const values: uint16[] = zeros16(65536);
	let found: int32 = 0;
	for (let i: int32 = 0; i < 65536; i++) {
		const byte: int32 = i >> 3;
		const present = byte >= least && byte < least + kept && (((source[4 + byte - least] as int32) >> (i & 7)) & 1) != 0;
		if (i == 0 || present) { values[found] = i as uint16; found++; }
	}
	const packed: int32 = lengthAt(source, 4 + kept);
	const from: int32 = 8 + kept;
	if (packed < 0 || packed > source.length - from) { return Result.err(BROKEN_CHUNK); }
	const words = unhuffed(source[from..from + packed], chunk.words);
	if (words === null) { return Result.err(BROKEN_CHUNK); }
	for (let c: int32 = 0; c < chunk.planes.length; c++) {
		const plane: Borrow<ExrPlane> = chunk.planes[c];
		const each: int32 = wordsEach(plane.sample);
		for (let k: int32 = 0; k < each && plane.width * plane.height > 0; k++) {
			unwave(words[plane.start + k..chunk.words], plane.width, each, plane.height, each * plane.width, found - 1 < NARROW);
		}
	}
	for (let i: int32 = 0; i < chunk.words; i++) { words[i] = values[words[i] as int32]; }
	return Result.ok(words);
}
