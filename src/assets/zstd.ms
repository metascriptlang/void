// Void Asset — a Zstandard stream that is whole in memory, as a KTX2 file packs a mip level: RFC 8878,
// after Zig's decoder (lib/std/compress/zstd/Decompress.zig @16d31ceed5, MIT licence, Copyright (c) Zig
// contributors) and the format's own (zstd 1.5.7 lib/common/entropy_common.c, doc/educational_decoder).
// A dictionary is refused, and a checksum is passed over, as png.ms does with ZLIB's.

import { zeros16, zeros32, zeros8 } from "./stbCommon";

const FRAME: uint32 = 0xFD2FB528;
const SKIPPED_FRAME: uint32 = 0x184D2A50;
const BLOCK_MOST: int32 = 131072;
const LONGEST_CODE: int32 = 11;
const WEIGHTS_MOST: int32 = 255;

const LITERAL_BASES: readonly int32[] = [
	0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 18, 20, 22, 24, 28, 32, 40, 48, 64, 128, 256, 512, 1024,
	2048, 4096, 8192, 16384, 32768, 65536,
];
const LITERAL_BITS: readonly int32[] = [
	0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 3, 3, 4, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16,
];
const MATCH_BASES: readonly int32[] = [
	3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33,
	34, 35, 37, 39, 41, 43, 47, 51, 59, 67, 83, 99, 131, 259, 515, 1027, 2051, 4099, 8195, 16387, 32771, 65539,
];
const MATCH_BITS: readonly int32[] = [
	0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
	1, 1, 1, 1, 2, 2, 3, 3, 4, 4, 5, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16,
];
const OFFSET_CODES: int32 = 32;

// The odds of each code where a block brings none; -1 is less than one in the table.
const LITERAL_ODDS: readonly int32[] = [
	4, 3, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 1, 1, 1, 2, 2, 2, 2, 2, 2, 2, 2, 2, 3, 2, 1, 1, 1, 1, 1, -1, -1, -1, -1,
];
const MATCH_ODDS: readonly int32[] = [
	1, 4, 3, 2, 2, 2, 2, 2, 2, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
	1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, -1, -1, -1, -1, -1, -1, -1,
];
const OFFSET_ODDS: readonly int32[] = [
	1, 1, 1, 1, 1, 1, 2, 2, 2, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, -1, -1, -1, -1, -1,
];

function highestBit(value: int32): int32 {
	let bit: int32 = 0;
	while (value >> (bit + 1) != 0) { bit++; }
	return bit;
}

// A finite state entropy table: by state the symbol in 8 bits, how many bits lead to the next state in
// 8, and the state those count from.
class StateTable {
	log: int32;
	states: uint32[];

	constructor(log: int32, states: uint32[]) {
		this.log = log;
		this.states = states;
	}
}

// Null when the odds do not fill the table.
function stateTable(odds: readonly int32[], log: int32): StateTable | null {
	const size: int32 = 1 << log;
	const symbols = zeros32(size);
	const next = zeros32(odds.length as int32);
	let high: int32 = size;
	let total: int32 = 0;
	for (const odd of odds) { total += odd < 0 ? 1 : odd; }
	if (total != size) { return null; }
	for (let symbol: int32 = 0; symbol < (odds.length as int32); symbol++) {
		if (odds[symbol] != -1) { continue; }
		high--;
		symbols[high] = symbol;
		next[symbol] = 1;
	}
	const step: int32 = (size >> 1) + (size >> 3) + 3;
	let at: int32 = 0;
	for (let symbol: int32 = 0; symbol < (odds.length as int32); symbol++) {
		if (odds[symbol] <= 0) { continue; }
		next[symbol] = odds[symbol];
		for (let i: int32 = 0; i < odds[symbol]; i++) {
			symbols[at] = symbol;
			at = (at + step) & (size - 1);
			while (at >= high) { at = (at + step) & (size - 1); }
		}
	}
	const states: uint32[] = new Array<uint32>(size);
	for (let state: int32 = 0; state < size; state++) {
		const symbol = symbols[state];
		const count = next[symbol];
		next[symbol]++;
		const bits = log - highestBit(count);
		states[state] = (symbol | (bits << 8) | (((count << bits) - size) << 16)) as uint32;
	}
	return new StateTable(log, states);
}

// Bits read from the last byte to the first, each byte from its top; the highest 1 of the last byte only
// marks where they start. Those before the first byte are 0, and `held` below 0 tells how many were
// taken.
class BackwardBits {
	private bytes: uint8[];
	private from: int32 = 0;
	private at: int32 = 0;
	private value: uint64 = 0;
	held: int32 = 0;

	constructor(bytes: uint8[]) { this.bytes = bytes; }

	// False when there is no byte or the last one is 0.
	open(from: int32, until: int32): boolean {
		if (until <= from || this.bytes[until - 1] == 0) { return false; }
		this.from = from;
		this.at = until - 1;
		this.value = this.bytes[until - 1] as uint64;
		this.held = highestBit(this.bytes[until - 1] as int32);
		return true;
	}

	// At most 32.
	peek(count: int32): uint64 {
		while (this.held <= 48 && this.at > this.from) {
			this.at--;
			this.value = (this.value << (8 as uint64)) | (this.bytes[this.at] as uint64);
			this.held += 8;
		}
		if (count == 0 || this.held <= 0) { return 0; }
		const lined = this.held >= count
			? this.value >> ((this.held - count) as uint64)
			: this.value << ((count - this.held) as uint64);
		return lined & (((1 as uint64) << (count as uint64)) - 1);
	}

	drop(count: int32): void { this.held -= count; }

	take(count: int32): int64 {
		const bits = this.peek(count);
		this.held -= count;
		return bits as int64;
	}

	first(table: StateTable): int32 { return this.take(table.log) as int32; }

	next(entry: uint32): int32 { return ((entry >> 16) as int32) + (this.take(((entry >> 8) & 255) as int32) as int32); }

	spent(): boolean { return this.held == 0 && this.at == this.from; }
}

class ZstdStream {
	private bytes: uint8[];
	private at: int32 = 0;
	private bits: BackwardBits;
	out: uint8[];
	private written: int32 = 0;
	private frameStart: int32 = 0;
	private literals: uint8[] = [];
	private literalCount: int32 = 0;
	// By the next `codeBits` bits: the literal * 16 and how many of the bits are its code.
	private codes: uint16[] = [];
	private codeBits: int32 = 0;
	private literalTable: StateTable | null = null;
	private offsetTable: StateTable | null = null;
	private matchTable: StateTable | null = null;
	private recent: int64[] = [1, 4, 8];
	// Read by oddsOf: the odds of a table, and their log.
	private odds: int32[] = [];
	private oddsLog: int32 = 0;
	private bit: int64 = 0;

	constructor(bytes: uint8[], expected: int32) {
		this.bytes = bytes;
		this.bits = new BackwardBits(bytes);
		this.out = new Array<uint8>(expected);
	}

	private left(): int32 { return (this.bytes.length as int32) - this.at; }

	// `count` bytes from the lowest, 4 at most. The caller has checked that they are there.
	private little(count: int32): uint32 {
		let value: uint32 = 0;
		for (let i: int32 = 0; i < count; i++) {
			value = value | ((this.bytes[this.at + i] as uint32) << ((8 * i) as uint32));
		}
		this.at += count;
		return value;
	}

	decode(): boolean {
		while (this.left() > 0) {
			if (this.left() < 8) { return false; }
			const magic = this.little(4);
			if ((magic & 0xFFFFFFF0) == SKIPPED_FRAME) {
				const length = this.little(4);
				if (length > (this.left() as uint32)) { return false; }
				this.at += length as int32;
			} else if (magic != FRAME || !this.frame()) {
				return false;
			}
		}
		return this.written == (this.out.length as int32);
	}

	private frame(): boolean {
		const flags = this.little(1);
		const single = (flags & 32) != 0;
		const checked = (flags & 4) != 0;
		if ((flags & 8) != 0) { return false; }
		const dictionary: int32 = match ((flags & 3) as int32) { 3 => 4, _ => (flags & 3) as int32 };
		const sized: int32 = match ((flags >> 6) as int32) { 0 => single ? 1 : 0, 1 => 2, 2 => 4, _ => 8 };
		if (this.left() < (single ? 0 : 1) + dictionary + sized) { return false; }
		if (!single) { this.at++; }
		if (this.little(dictionary) != 0) { return false; }
		let size: int64 = -1;
		if (sized > 0) {
			size = this.little(Math.min(sized, 4)) as int64;
			if (sized == 2) { size += 256; }
			if (sized == 8 && this.little(4) != 0) { return false; }
		}
		this.frameStart = this.written;
		this.codeBits = 0;
		this.literalTable = null;
		this.offsetTable = null;
		this.matchTable = null;
		this.recent = [1, 4, 8];
		let last = false;
		while (!last) {
			if (this.left() < 3) { return false; }
			const header = this.little(3);
			last = (header & 1) != 0;
			if (!this.block(((header >> 1) & 3) as int32, (header >> 3) as int32)) { return false; }
		}
		if (checked) {
			if (this.left() < 4) { return false; }
			this.at += 4;
		}
		return size < 0 || size == (this.written - this.frameStart) as int64;
	}

	private block(kind: int32, size: int32): boolean {
		if (size > BLOCK_MOST) { return false; }
		const room = (this.out.length as int32) - this.written;
		if (kind == 1) {
			if (this.left() < 1 || size > room) { return false; }
			const value = this.bytes[this.at];
			this.at++;
			for (let i: int32 = 0; i < size; i++) { this.out[this.written + i] = value; }
			this.written += size;
			return true;
		}
		if (size > this.left()) { return false; }
		if (kind == 0) {
			if (size > room) { return false; }
			for (let i: int32 = 0; i < size; i++) { this.out[this.written + i] = this.bytes[this.at + i]; }
			this.written += size;
			this.at += size;
			return true;
		}
		if (kind != 2) { return false; }
		const until = this.at + size;
		return this.literalSection(until) && this.sequences(until) && this.at == until;
	}

	private literalSection(until: int32): boolean {
		if (this.at >= until) { return false; }
		const first = this.bytes[this.at] as int32;
		const kind: int32 = first & 3;
		const shape: int32 = (first >> 2) & 3;
		if (this.literals.length == 0) { this.literals = zeros8(BLOCK_MOST); }
		if (kind < 2) {
			const header: int32 = match (shape) { 1 => 2, 3 => 3, _ => 1 };
			if (until - this.at < header) { return false; }
			const count = (this.little(header) >> (header == 1 ? 3 as uint32 : 4 as uint32)) as int32;
			const stored: int32 = kind == 0 ? count : 1;
			if (count > BLOCK_MOST || until - this.at < stored) { return false; }
			for (let i: int32 = 0; i < count; i++) { this.literals[i] = this.bytes[this.at + (kind == 0 ? i : 0)]; }
			this.literalCount = count;
			this.at += stored;
			return true;
		}
		const header: int32 = match (shape) { 2 => 4, 3 => 5, _ => 3 };
		if (until - this.at < header) { return false; }
		const width: int32 = match (shape) { 2 => 14, 3 => 18, _ => 10 };
		const low = this.little(Math.min(header, 4)) as uint64;
		const sizes = (header == 5 ? low | ((this.little(1) as uint64) << (32 as uint64)) : low) >> (4 as uint64);
		const mask: uint64 = ((1 as uint64) << (width as uint64)) - 1;
		const count = (sizes & mask) as int32;
		const stored = ((sizes >> (width as uint64)) & mask) as int32;
		if (count > BLOCK_MOST || stored > until - this.at) { return false; }
		const end = this.at + stored;
		if (kind == 2 && !this.readCodes(end)) { return false; }
		if (this.codeBits == 0) { return false; }
		this.literalCount = count;
		const read = shape == 0 ? this.literalStream(this.at, end, 0, count) : this.fourStreams(end, count);
		this.at = end;
		return read;
	}

	// The first three streams' lengths come before them; each holds a quarter of the literals, rounded up.
	private fourStreams(end: int32, count: int32): boolean {
		if (end - this.at < 6) { return false; }
		const share: int32 = (count + 3) / 4;
		const ends = zeros32(4);
		let from = this.at + 6;
		for (let i: int32 = 0; i < 3; i++) {
			from += this.little(2) as int32;
			ends[i] = from;
		}
		ends[3] = end;
		if (from > end || share * 3 > count) { return false; }
		from = this.at;
		for (let i: int32 = 0; i < 4; i++) {
			if (!this.literalStream(from, ends[i], share * i, i == 3 ? count - share * 3 : share)) { return false; }
			from = ends[i];
		}
		return true;
	}

	private literalStream(from: int32, until: int32, to: int32, count: int32): boolean {
		const bits = this.bits;
		if (!bits.open(from, until)) { return false; }
		for (let i: int32 = 0; i < count; i++) {
			const code = this.codes[bits.peek(this.codeBits) as int32] as int32;
			bits.drop(code & 15);
			this.literals[to + i] = (code >> 4) as uint8;
		}
		return bits.spent();
	}

	// The weights of the literals' Huffman code, all but the last, which fills the code.
	private readCodes(end: int32): boolean {
		if (this.at >= end) { return false; }
		const header = this.little(1) as int32;
		const weights = zeros32(WEIGHTS_MOST + 1);
		let count: int32 = 0;
		if (header < 128) {
			if (header > end - this.at) { return false; }
			count = this.packedWeights(this.at + header, weights);
			this.at += header;
		} else {
			count = header - 127;
			const stored: int32 = (count + 1) / 2;
			if (stored > end - this.at) { return false; }
			for (let i: int32 = 0; i < count; i++) {
				const pair = this.bytes[this.at + i / 2] as int32;
				weights[i] = i % 2 == 0 ? pair >> 4 : pair & 15;
			}
			this.at += stored;
		}
		let total: int32 = 0;
		for (let i: int32 = 0; i < count; i++) {
			if (weights[i] > LONGEST_CODE) { return false; }
			total += weights[i] == 0 ? 0 : 1 << (weights[i] - 1);
		}
		if (total == 0) { return false; }
		const width = highestBit(total) + 1;
		const rest: int32 = (1 << width) - total;
		if (width > LONGEST_CODE || rest != 1 << highestBit(rest)) { return false; }
		weights[count] = highestBit(rest) + 1;
		this.fillCodes(weights, count + 1, width);
		return true;
	}

	private fillCodes(weights: int32[], count: int32, width: int32): void {
		this.codeBits = width;
		this.codes = zeros16(1 << width);
		let at: int32 = 0;
		for (let weight: int32 = 1; weight <= width; weight++) {
			for (let literal: int32 = 0; literal < count; literal++) {
				if (weights[literal] != weight) { continue; }
				for (let i: int32 = 0; i < 1 << (weight - 1); i++) {
					this.codes[at] = (literal * 16 + width + 1 - weight) as uint16;
					at++;
				}
			}
		}
	}

	// Two states take turns until the bits run out; answers how many weights there are, or 0 when they are
	// broken.
	private packedWeights(end: int32, weights: int32[]): int32 {
		const from = this.oddsOf(end, 6, WEIGHTS_MOST + 1);
		if (from < 0) { return 0; }
		const table = stateTable(this.odds, this.oddsLog);
		const bits = this.bits;
		if (table === null || !bits.open(from, end)) { return 0; }
		let state = bits.first(table);
		let other = bits.first(table);
		if (bits.held < 0) { return 0; }
		let count: int32 = 0;
		while (count < WEIGHTS_MOST - 1) {
			const entry = table.states[state];
			weights[count] = (entry & 255) as int32;
			count++;
			const next = bits.next(entry);
			state = other;
			if (bits.held < 0) {
				weights[count] = (table.states[state] & 255) as int32;
				return count + 1;
			}
			other = next;
		}
		return 0;
	}

	// `count` bits from the lowest, those at `limit` and past it 0.
	private taken(count: int32, limit: int64): int32 {
		let value: int32 = 0;
		for (let i: int32 = 0; i < count; i++) {
			const index = this.bit + (i as int64);
			if (index >= limit) { break; }
			value = value | ((((this.bytes[(index / 8) as int32] as int32) >> ((index % 8) as int32)) & 1) << i);
		}
		this.bit += count as int64;
		return value;
	}

	// FSE_readNCount: the odds of a table's symbols, from the lowest bit of the byte at `at`. Answers where
	// the bytes after them start, or -1.
	private oddsOf(end: int32, longest: int32, symbols: int32): int32 {
		const limit: int64 = (end as int64) * 8;
		this.bit = (this.at as int64) * 8;
		this.oddsLog = this.taken(4, limit) + 5;
		if (this.oddsLog > longest) { return -1; }
		const odds: int32[] = [];
		let left: int32 = 1 << this.oddsLog;
		while (left > 0 && (odds.length as int32) < symbols) {
			const width = highestBit(left + 1) + 1;
			let value = this.taken(width, limit);
			const low: int32 = (1 << (width - 1)) - 1;
			const short: int32 = (1 << width) - 2 - left;
			if ((value & low) < short) {
				value = value & low;
				this.bit--;
			} else if (value > low) {
				value -= short;
			}
			const odd = value - 1;
			left -= odd < 0 ? 1 : odd;
			odds.push(odd);
			if (odd != 0) { continue; }
			let zeros: int32 = 3;
			while (zeros == 3) {
				zeros = this.taken(2, limit);
				if ((odds.length as int32) + zeros > symbols) { return -1; }
				for (let i: int32 = 0; i < zeros; i++) { odds.push(0); }
			}
		}
		if (left != 0 || this.bit > limit) { return -1; }
		this.odds = odds;
		return ((this.bit + 7) / 8) as int32;
	}

	// Null when the block's table is broken or it repeats one there is not.
	private tableOf(
		mode: int32, end: int32, known: StateTable | null, usual: readonly int32[], usualLog: int32, longest: int32, symbols: int32,
	): StateTable | null {
		if (mode == 0) { return stateTable(usual, usualLog); }
		if (mode == 3) { return known; }
		if (this.at >= end) { return null; }
		if (mode == 1) {
			const symbol = this.little(1);
			return symbol < (symbols as uint32) ? new StateTable(0, [symbol]) : null;
		}
		const after = this.oddsOf(end, longest, symbols);
		if (after < 0) { return null; }
		this.at = after;
		return stateTable(this.odds, this.oddsLog);
	}

	private sequences(until: int32): boolean {
		if (this.at >= until) { return false; }
		let count = this.little(1) as int32;
		let copied: int32 = 0;
		if (count > 0) {
			if (count > 127) {
				const more: int32 = count == 255 ? 2 : 1;
				if (until - this.at < more) { return false; }
				count = count == 255 ? (this.little(2) as int32) + 0x7F00 : ((count - 128) << 8) + (this.little(1) as int32);
			}
			if (this.at >= until) { return false; }
			const modes = this.little(1) as int32;
			if ((modes & 3) != 0) { return false; }
			const literalTable = this.tableOf(modes >> 6, until, this.literalTable, LITERAL_ODDS, 6, 9, LITERAL_BASES.length as int32);
			if (literalTable === null) { return false; }
			this.literalTable = literalTable;
			const offsetTable = this.tableOf((modes >> 4) & 3, until, this.offsetTable, OFFSET_ODDS, 5, 8, OFFSET_CODES);
			if (offsetTable === null) { return false; }
			this.offsetTable = offsetTable;
			const matchTable = this.tableOf((modes >> 2) & 3, until, this.matchTable, MATCH_ODDS, 6, 9, MATCH_BASES.length as int32);
			if (matchTable === null) { return false; }
			this.matchTable = matchTable;
			copied = this.copySequences(count, until, literalTable, offsetTable, matchTable);
			if (copied < 0) { return false; }
			this.at = until;
		}
		const rest = this.literalCount - copied;
		if (rest > (this.out.length as int32) - this.written) { return false; }
		for (let i: int32 = 0; i < rest; i++) { this.out[this.written + i] = this.literals[copied + i]; }
		this.written += rest;
		return true;
	}

	// Each sequence is some literals, then bytes already written once more. Answers how many literals went,
	// or -1.
	private copySequences(
		count: int32, until: int32, literalTable: StateTable, offsetTable: StateTable, matchTable: StateTable,
	): int32 {
		const bits = this.bits;
		if (!bits.open(this.at, until)) { return -1; }
		let literalState = bits.first(literalTable);
		let offsetState = bits.first(offsetTable);
		let matchState = bits.first(matchTable);
		let copied: int32 = 0;
		for (let i: int32 = 0; i < count; i++) {
			const literalEntry = literalTable.states[literalState];
			const offsetEntry = offsetTable.states[offsetState];
			const matchEntry = matchTable.states[matchState];
			const offsetBits = (offsetEntry & 255) as int32;
			const offsetValue: int64 = ((1 as int64) << (offsetBits as int64)) + bits.take(offsetBits);
			const matchCode = (matchEntry & 255) as int32;
			const matched = MATCH_BASES[matchCode] + (bits.take(MATCH_BITS[matchCode]) as int32);
			const literalCode = (literalEntry & 255) as int32;
			const literal = LITERAL_BASES[literalCode] + (bits.take(LITERAL_BITS[literalCode]) as int32);
			if (i + 1 < count) {
				literalState = bits.next(literalEntry);
				matchState = bits.next(matchEntry);
				offsetState = bits.next(offsetEntry);
			}
			if (bits.held < 0) { return -1; }

			const offset = this.offsetOf(offsetValue, literal == 0);
			if (literal > this.literalCount - copied || literal + matched > (this.out.length as int32) - this.written) { return -1; }
			for (let k: int32 = 0; k < literal; k++) { this.out[this.written + k] = this.literals[copied + k]; }
			copied += literal;
			this.written += literal;
			if (offset <= 0 || offset > ((this.written - this.frameStart) as int64)) { return -1; }
			const from = this.written - (offset as int32);
			for (let k: int32 = 0; k < matched; k++) { this.out[this.written + k] = this.out[from + k]; }
			this.written += matched;
		}
		return bits.spent() ? copied : -1;
	}

	// Values up to 3 name one of the last three offsets, one further on after no literals.
	private offsetOf(value: int64, afterMatch: boolean): int64 {
		const recent = this.recent;
		if (value > 3) {
			recent[2] = recent[1];
			recent[1] = recent[0];
			recent[0] = value - 3;
			return recent[0];
		}
		const named: int32 = (value as int32) - (afterMatch ? 0 : 1);
		if (named == 0) { return recent[0]; }
		const offset: int64 = named == 3 ? recent[0] - 1 : recent[named];
		if (named > 1) { recent[2] = recent[1]; }
		recent[1] = recent[0];
		recent[0] = offset;
		return offset;
	}
}

// The `expected` bytes that `packed` holds, or null when it is not Zstandard frames of just as many.
export function zstdDecode(packed: uint8[], expected: int32): uint8[] | null {
	const stream = new ZstdStream(packed, expected);
	return stream.decode() ? stream.out : null;
}
