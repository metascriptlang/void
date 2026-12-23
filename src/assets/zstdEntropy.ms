// Zstandard's finite state entropy: its tables and the bits they are read from (RFC 8878 §4.1),
// after
// Zig's decoder (lib/std/compress/zstd/Decompress.zig @16d31ceed5, MIT licence, Copyright (c) Zig
// contributors) and the format's own (zstd 1.5.7 lib/common/entropy_common.c).

import { zeros32 } from "./stbCommon";

export const WEIGHTS_MOST: int32 = 255;

export function highestBit(value: int32): int32 {
	let bit: int32 = 0;
	while (value >> (bit + 1) != 0) { bit++; }
	return bit;
}

// A finite state entropy table: by state the symbol in 8 bits, how many bits lead to the next state in
// 8, and the state those count from.
export class StateTable {
	log: int32;
	states: uint32[];

	constructor(log: int32, states: uint32[]) {
		this.log = log;
		this.states = states;
	}
}

// Null when the odds do not fill the table.
export function stateTable(odds: readonly int32[], log: int32): StateTable | null {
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
export class BackwardBits {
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

// The bits of an odds table, from the lowest of the byte at `at`; those past `end` are 0.
class OddsBits {
	private bytes: uint8[];
	private bit: int64;
	private limit: int64;

	constructor(bytes: uint8[], at: int32, end: int32) {
		this.bytes = bytes;
		this.bit = (at as int64) * 8;
		this.limit = (end as int64) * 8;
	}

	take(count: int32): int32 {
		let value: int32 = 0;
		for (let i: int32 = 0; i < count; i++) {
			const index = this.bit + (i as int64);
			if (index >= this.limit) { break; }
			value = value | ((((this.bytes[(index / 8) as int32] as int32) >> ((index % 8) as int32)) & 1) << i);
		}
		this.bit += count as int64;
		return value;
	}

	back(): void { this.bit--; }

	// Where the next whole byte starts, or -1 past the end.
	after(): int32 { return this.bit > this.limit ? -1 : ((this.bit + 7) / 8) as int32; }
}

struct Odds {
	odds: int32[];
	log: int32;
	// Where the bytes after them start.
	end: int32;
}

// FSE_readNCount: the odds of a table's symbols, or null when they are broken.
export function readOdds(
	bytes: uint8[], at: int32, end: int32, longest: int32, symbols: int32,
): Odds | null {
	const bits = new OddsBits(bytes, at, end);
	const log = bits.take(4) + 5;
	if (log > longest) { return null; }
	const odds: int32[] = [];
	let left: int32 = 1 << log;
	while (left > 0 && (odds.length as int32) < symbols) {
		const width = highestBit(left + 1) + 1;
		let value = bits.take(width);
		const low: int32 = (1 << (width - 1)) - 1;
		const short: int32 = (1 << width) - 2 - left;
		if ((value & low) < short) {
			value = value & low;
			bits.back();
		} else if (value > low) {
			value -= short;
		}
		const odd = value - 1;
		left -= odd < 0 ? 1 : odd;
		odds.push(odd);
		if (odd != 0) { continue; }
		let zeros: int32 = 3;
		while (zeros == 3) {
			zeros = bits.take(2);
			if ((odds.length as int32) + zeros > symbols) { return null; }
			for (let i: int32 = 0; i < zeros; i++) { odds.push(0); }
		}
	}
	const after = bits.after();
	return left == 0 && after >= 0 ? { odds: odds, log: log, end: after } : null;
}

// Two states take turns until the bits run out; answers how many weights there are, or 0 when they are
// broken.
export function packedWeights(bytes: uint8[], at: int32, end: int32, weights: int32[]): int32 {
	const read = readOdds(bytes, at, end, 6, WEIGHTS_MOST + 1);
	if (read === null) { return 0; }
	const table = stateTable(read.odds, read.log);
	const bits = new BackwardBits(bytes);
	if (table === null || !bits.open(read.end, end)) { return 0; }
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
