// Void Asset — ETC1S, the codebooks and slices BasisLZ packs, and their blocks as ETC1, EAC alpha, BC7
// and texels (basisu_lowlevel_etc1s_transcoder and bitwise_decoder of the Basis Universal transcoder,
// basisu_transcoder.cpp:8217-9355, 4293-4562, 4763 and basisu_transcoder_internal.h:145-700 @e7cfa29 of
// Godot; KTX 2.0 §BasisLZ). BC7 comes without the upstream's later smoothing of colour between blocks
// (cDecodeFlagsNoETC1SChromaFiltering), as from the transcoders three.js and Babylon.js ship.
// Copyright (C) 2019-2024 Binomial LLC, Apache License 2.0: basis-LICENSE.txt. Changed: rewritten in
// MetaScript, without video, and a stream read past its end is refused.

import { zeros32, zeros8, zerosU32 } from "./stbCommon";
import { BlockBits } from "./basisBits";
import { BC7_ALPHA, BC7_COLOUR, EAC_ALPHA, SOLID_5 } from "./basisTables";

const SYMBOL_BITS: int32 = 14;
const LONGEST_CODE: int32 = 16;
const QUICK_BITS: int32 = 10;
const LENGTH_CODES: readonly int32[] = [17, 18, 19, 20, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15, 16];
const SHORT_ZEROS: int32 = 17;
const LONG_ZEROS: int32 = 18;
const SHORT_REPEAT: int32 = 19;

const REPEAT_PREDICTION: int32 = 256;
const LEAST_REPEAT: int32 = 3;
const LAST_RUN: int32 = 63;
const MOST_COUNT: int32 = 2147483647;

const INTENSITIES: readonly int32[] = [
	-8, -2, 2, 8, -17, -5, 5, 17, -29, -9, 9, 29, -42, -13, 13, 42,
	-60, -18, 18, 60, -80, -24, 24, 80, -106, -33, 33, 106, -183, -47, 47, 183,
];
const TO_ETC1: readonly int32[] = [3, 2, 0, 1];

// g_etc1_to_bc7_m5_selector_mappings: where each selector goes, in 2 bits from the lowest.
const MAPPINGS: readonly int32[] = [0x50, 0x90, 0xD0, 0xE0, 0x54, 0xA4, 0xE4, 0xF8, 0xA9, 0xF9];
const EVERY_1: int32 = 0x55;

// A canonical Huffman code. `quick` holds, for each 10 bits a code may start, symbol * 32 + length, or 0
// where the code is longer or there is none.
class SymbolCode {
	quick: int32[] = [];
	counts: int32[] = zeros32(LONGEST_CODE + 1);
	sorted: int32[] = [];

	// False when the lengths make no whole tree. One symbol alone may have any length.
	build(lengths: int32[]): boolean {
		for (const length of lengths) { this.counts[length]++; }
		this.counts[0] = 0;
		const starts = zeros32(LONGEST_CODE + 2);
		let open: int32 = 1;
		for (let n: int32 = 1; n <= LONGEST_CODE; n++) {
			open = open * 2 - this.counts[n];
			if (open < 0) { return false; }
			starts[n + 1] = starts[n] + this.counts[n];
		}
		const used = starts[LONGEST_CODE + 1];
		if (open != 0 && used != 1) { return false; }
		this.sorted = zeros32(used);
		for (let symbol: int32 = 0; symbol < (lengths.length as int32); symbol++) {
			const length = lengths[symbol];
			if (length == 0) { continue; }
			this.sorted[starts[length]] = symbol;
			starts[length]++;
		}
		this.fillQuick();
		return true;
	}

	private fillQuick(): void {
		this.quick = zeros32(1 << QUICK_BITS);
		let code: int32 = 0;
		let next: int32 = 0;
		for (let n: int32 = 1; n <= QUICK_BITS; n++) {
			code = code << 1;
			for (let i: int32 = 0; i < this.counts[n]; i++) {
				let turned: int32 = 0;
				for (let b: int32 = 0; b < n; b++) { turned = (turned << 1) | ((code >> b) & 1); }
				for (let at = turned; at < 1 << QUICK_BITS; at += 1 << n) { this.quick[at] = this.sorted[next] * 32 + n; }
				code++;
				next++;
			}
		}
	}
}

// Bits from the lowest of each byte. Those past the end are 0, and `whole` tells that some were taken.
class SymbolReader {
	private bytes: uint8[];
	private at: int32 = 0;
	private value: uint32 = 0;
	private held: int32 = 0;
	broken: boolean = false;

	constructor(bytes: uint8[]) { this.bytes = bytes; }

	private fill(): void {
		while (this.held <= 24) {
			if (this.at < (this.bytes.length as int32)) {
				this.value = this.value | ((this.bytes[this.at] as uint32) << (this.held as uint32));
			}
			this.at++;
			this.held += 8;
		}
	}

	private drop(count: int32): void {
		this.value = this.value >> (count as uint32);
		this.held -= count;
	}

	whole(): boolean { return !this.broken && this.at - (this.bytes.length as int32) <= this.held / 8; }

	// At most 16.
	take(count: int32): int32 {
		if (this.held < count) { this.fill(); }
		const bits = (this.value & (((1 as uint32) << (count as uint32)) - 1)) as int32;
		this.drop(count);
		return bits;
	}

	symbol(code: SymbolCode): int32 {
		if (this.held < LONGEST_CODE) { this.fill(); }
		const quick = code.quick[(this.value & 1023) as int32];
		if (quick != 0) {
			this.drop(quick & 31);
			return quick >> 5;
		}
		let first: int32 = 0;
		let next: int32 = 0;
		let read: int32 = 0;
		for (let n: int32 = 1; n <= LONGEST_CODE; n++) {
			read = (read << 1) | (((this.value >> ((n - 1) as uint32)) & 1) as int32);
			first = first << 1;
			const count = code.counts[n];
			if (read - first < count) {
				this.drop(n);
				return code.sorted[next + read - first];
			}
			first += count;
			next += count;
		}
		this.broken = true;
		return 0;
	}

	// decode_vlc: chunks of `width` bits, each with one more that says another follows.
	count(width: int32): int32 {
		let value: int64 = 0;
		for (let shift: int32 = 0; shift < 32; shift += width) {
			const chunk = this.take(width + 1);
			value += ((chunk & ((1 << width) - 1)) as int64) << (shift as int64);
			if (chunk >> width == 0) { return Math.min(value, MOST_COUNT as int64) as int32; }
		}
		this.broken = true;
		return 0;
	}

	// read_huffman_table, or null when it holds none or a broken one.
	code(): SymbolCode | null {
		const symbols = this.take(SYMBOL_BITS);
		const used = this.take(5);
		if (symbols == 0 || used < 1 || used > (LENGTH_CODES.length as int32)) { return null; }
		const lengthLengths = zeros32(LENGTH_CODES.length as int32);
		for (let i: int32 = 0; i < used; i++) { lengthLengths[LENGTH_CODES[i]] = this.take(3); }
		const lengthCode = new SymbolCode();
		if (!lengthCode.build(lengthLengths)) { return null; }
		const lengths = zeros32(symbols);
		let at: int32 = 0;
		while (at < symbols) {
			const symbol = this.symbol(lengthCode);
			if (!this.whole()) { return null; }
			if (symbol <= LONGEST_CODE) {
				lengths[at] = symbol;
				at++;
			} else if (symbol == SHORT_ZEROS) {
				at += this.take(3) + 3;
			} else if (symbol == LONG_ZEROS) {
				at += this.take(7) + 11;
			} else {
				const repeats: int32 = symbol == SHORT_REPEAT ? this.take(2) + 3 : this.take(7) + 7;
				if (at == 0 || lengths[at - 1] == 0 || at + repeats > symbols) { return null; }
				const length = lengths[at - 1];
				for (let i: int32 = 0; i < repeats; i++) { lengths[at + i] = length; }
				at += repeats;
			}
		}
		const code = new SymbolCode();
		return at == symbols && code.build(lengths) ? code : null;
	}
}

// approx_move_to_front.
class RecentSelectors {
	private values: int32[];
	private next: int32;

	constructor(size: int32) {
		this.values = zeros32(size);
		this.next = size / 2;
	}

	add(value: int32): void {
		this.values[this.next] = value;
		this.next++;
		if (this.next == (this.values.length as int32)) { this.next = this.next / 2; }
	}

	use(index: int32): int32 {
		const value = this.values[index];
		this.values[index] = this.values[index / 2];
		this.values[index / 2] = value;
		return value;
	}
}

function clip8(value: int32): int32 { return Math.min(Math.max(value, 0), 255); }

function widened5(value: int32): int32 { return (value << 3) | (value >> 2); }

export class Etc1sCodebooks {
	// Red, green, blue in 5 bits and the intensity, four to an endpoint.
	private endpoints: uint8[] = [];
	private endpointCount: int32 = 0;
	// 16 selectors of 2 bits to one, the top left texel in the lowest.
	private selectors: uint32[] = [];
	private predictions: SymbolCode;
	private deltas: SymbolCode;
	private selectorCode: SymbolCode;
	private runs: SymbolCode;
	private recent: int32;

	constructor(predictions: SymbolCode, deltas: SymbolCode, selectorCode: SymbolCode, runs: SymbolCode, recent: int32) {
		this.predictions = predictions;
		this.deltas = deltas;
		this.selectorCode = selectorCode;
		this.runs = runs;
		this.recent = recent;
	}

	readEndpoints(bytes: uint8[], count: int32): boolean {
		const reader = new SymbolReader(bytes);
		const low = reader.code();
		const middle = reader.code();
		const high = reader.code();
		const intensities = reader.code();
		if (low === null || middle === null || high === null || intensities === null) { return false; }
		const grey = reader.take(1) != 0;
		const last: int32[] = [16, 16, 16];
		let intensity: int32 = 0;
		this.endpointCount = count;
		this.endpoints = zeros8(count * 4);
		for (let i: int32 = 0; i < count; i++) {
			intensity = (intensity + reader.symbol(intensities)) & 7;
			for (let c: int32 = 0; c < (grey ? 1 : 3); c++) {
				const delta = reader.symbol(last[c] <= 9 ? low : (last[c] <= 21 ? middle : high));
				last[c] = (last[c] + delta) & 31;
			}
			for (let c: int32 = 0; c < 3; c++) { this.endpoints[i * 4 + c] = last[grey ? 0 : c] as uint8; }
			this.endpoints[i * 4 + 3] = intensity as uint8;
		}
		return reader.whole();
	}

	// The first two bits ask for codebooks no file has: one shared by all files, and that with changes.
	readSelectors(bytes: uint8[], count: int32): boolean {
		const reader = new SymbolReader(bytes);
		if (reader.take(2) != 0) { return false; }
		const plain = reader.take(1) != 0;
		const deltas = plain ? null : reader.code();
		if (!plain && deltas === null && count > 1) { return false; }
		this.selectors = zerosU32(count);
		let last: uint32 = 0;
		for (let i: int32 = 0; i < count; i++) {
			let rows: uint32 = 0;
			for (let row: int32 = 0; row < 4; row++) {
				const bits: int32 = i == 0 || deltas === null ? reader.take(8) : reader.symbol(deltas) & 255;
				rows = rows | ((bits as uint32) << ((row * 8) as uint32));
			}
			last = plain ? rows : last ^ rows;
			this.selectors[i] = last;
		}
		return reader.whole();
	}

	// transcode_slice: for each block its endpoint, and its selectors 16 bits above. Null when the slice
	// is broken.
	slice(bytes: uint8[], across: int32, down: int32): uint32[] | null {
		const reader = new SymbolReader(bytes);
		const recent = new RecentSelectors(this.recent);
		const selectors = this.selectors.length as int32;
		const blocks = zerosU32(across * down);
		const endpoints = zeros32(across * down);
		const below = zeros32((across + 1) / 2);
		let predicted: int32 = 0;
		let lastPredicted: int32 = 0;
		let repeats: int32 = 0;
		let run: int32 = 0;
		let endpoint: int32 = 0;
		for (let y: int32 = 0; y < down; y++) {
			for (let x: int32 = 0; x < across; x++) {
				// One symbol predicts four blocks: two here and the two below them.
				if (x % 2 == 0) {
					if (y % 2 != 0) {
						predicted = below[x / 2];
					} else {
						if (repeats > 0) {
							repeats--;
						} else {
							const symbol = reader.symbol(this.predictions);
							if (symbol == REPEAT_PREDICTION) {
								repeats = Math.min(reader.count(4), MOST_COUNT - LEAST_REPEAT) + LEAST_REPEAT - 1;
							} else {
								lastPredicted = symbol;
							}
						}
						predicted = lastPredicted;
						below[x / 2] = predicted >> 4;
					}
				}
				const from: int32 = predicted & 3;
				predicted = predicted >> 2;
				const at = y * across + x;
				if (from == 3) {
					endpoint += reader.symbol(this.deltas);
					if (endpoint >= this.endpointCount) { endpoint -= this.endpointCount; }
					if (endpoint >= this.endpointCount) { return null; }
				} else {
					if ((from != 1 && x == 0) || (from != 0 && y == 0)) { return null; }
					if (from != 0) { endpoint = endpoints[at - across - (from == 2 ? 1 : 0)]; }
				}
				endpoints[at] = endpoint;

				let symbol: int32 = selectors;
				if (run > 0) {
					run--;
				} else {
					symbol = reader.symbol(this.selectorCode);
					if (symbol == selectors + this.recent) {
						const length = reader.symbol(this.runs);
						run = length == LAST_RUN ? Math.min(reader.count(7), across * down) : length;
						run += LEAST_REPEAT - 1;
						if (run >= across * down) { return null; }
						symbol = selectors;
					}
				}
				let selector = symbol;
				if (symbol >= selectors) {
					if (symbol - selectors >= this.recent) { return null; }
					selector = recent.use(symbol - selectors);
				} else {
					recent.add(symbol);
				}
				if (selector >= selectors) { return null; }
				blocks[at] = (endpoint as uint32) | ((selector as uint32) << 16);
			}
			if (!reader.whole()) { return null; }
		}
		return repeats == 0 ? blocks : null;
	}

	private endpointOf(block: uint32): int32 { return ((block & 65535) as int32) * 4; }

	private selectorsOf(block: uint32): uint32 { return this.selectors[(block >> 16) as int32]; }

	private base(block: uint32, channel: int32): int32 { return this.endpoints[this.endpointOf(block) + channel] as int32; }

	// The 8-bit colour of a channel under a selector.
	private colour(block: uint32, channel: int32, selector: int32): int32 {
		return clip8(widened5(this.base(block, channel)) + INTENSITIES[this.base(block, 3) * 4 + selector]);
	}

	// An ETC1 block of one colour for both halves, which ETC2 reads as it is.
	etc1(block: uint32, out: Span<uint8>, to: int32): void {
		for (let c: int32 = 0; c < 3; c++) { out[to + c] = (this.base(block, c) << 3) as uint8; }
		out[to + 3] = ((this.base(block, 3) * 0x24) | 2) as uint8;
		const rows = this.selectorsOf(block);
		let lows: int32 = 0;
		let highs: int32 = 0;
		for (let x: int32 = 0; x < 4; x++) {
			for (let y: int32 = 0; y < 4; y++) {
				const value = TO_ETC1[((rows >> ((y * 8 + x * 2) as uint32)) & 3) as int32];
				lows = lows | ((value & 1) << (x * 4 + y));
				highs = highs | ((value >> 1) << (x * 4 + y));
			}
		}
		out[to + 4] = (highs >> 8) as uint8;
		out[to + 5] = (highs & 255) as uint8;
		out[to + 6] = (lows >> 8) as uint8;
		out[to + 7] = (lows & 255) as uint8;
	}

	// convert_etc1s_to_etc2_eac_a8.
	eacAlpha(block: uint32, out: Span<uint8>, to: int32): void {
		const rows = this.selectorsOf(block);
		const used = usedSelectors(rows);
		if (used.low == used.high) {
			out[to] = this.colour(block, 0, used.low) as uint8;
			out[to + 1] = 0x1D;
			for (let i: int32 = 0; i < 6; i++) { out[to + 2 + i] = (0x244992 >> (i % 3 * 8) & 255) as uint8; }
			return;
		}
		const range: int32 = used.low == 1 && used.high == 3 ? 1 : (used.low == 0 && used.high == 2 ? 2 :
			(used.low == 1 && used.high == 2 ? 3 : 0));
		const entry = EAC_ALPHA[(this.base(block, 3) * 32 + this.base(block, 0)) * 4 + range];
		out[to] = (entry & 255) as uint8;
		out[to + 1] = ((entry >> 8) & 255) as uint8;
		let bits: uint64 = 0;
		for (let x: int32 = 0; x < 4; x++) {
			for (let y: int32 = 0; y < 4; y++) {
				const selector = (rows >> ((y * 8 + x * 2) as uint32)) & 3;
				bits = (bits << (3 as uint64)) | (((entry >> (16 + selector * 3)) & 7) as uint64);
			}
		}
		for (let i: int32 = 0; i < 6; i++) { out[to + 2 + i] = ((bits >> ((40 - i * 8) as uint64)) & 255) as uint8; }
	}

	// convert_etc1s_to_bc7_m5_color and convert_etc1s_to_bc7_m5_alpha in one block of BC7 mode 5, opaque
	// without `alpha`.
	bc7(block: uint32, alpha: uint32 | null, bits: BlockBits, out: Span<uint8>, to: int32): void {
		bits.clear();
		bits.put(32, 8);
		const colours = this.bc7Colours(block, bits);
		let alphas: uint32 = 0;
		if (alpha === null) {
			bits.put(0xFFFF, 16);
		} else {
			alphas = this.bc7Alphas(alpha, bits);
		}
		bits.put(colours, 31);
		bits.put(alphas, 31);
		bits.store(out, to);
	}

	private bc7Colours(block: uint32, bits: BlockBits): uint32 {
		const rows = this.selectorsOf(block);
		const used = usedSelectors(rows);
		const low: int32[] = [0, 0, 0];
		const high: int32[] = [0, 0, 0];
		let map: int32 = EVERY_1;
		if (used.count == 1) {
			for (let c: int32 = 0; c < 3; c++) {
				const pair = SOLID_5[this.colour(block, c, used.low)];
				low[c] = pair & 127;
				high[c] = pair >> 7;
			}
		} else if (used.count == 2) {
			for (let c: int32 = 0; c < 3; c++) {
				low[c] = this.colour(block, c, used.low) >> 1;
				high[c] = this.colour(block, c, used.high) >> 1;
			}
			map = 3 << (used.high * 2);
		} else {
			const range: int32 = used.low == 1 ? 1 : (used.high == 2 ? 2 : 0);
			const row = this.base(block, 3) * 32;
			const starts: int32[] = [0, 0, 0];
			for (let c: int32 = 0; c < 3; c++) { starts[c] = ((row + this.base(block, c)) * 3 + range) * 10; }
			let best: int32 = 0;
			let least: uint32 = 0xFFFFFFFF;
			for (let m: int32 = 0; m < 10; m++) {
				const missed: uint32 = (BC7_COLOUR[starts[0] + m] >> 14) + (BC7_COLOUR[starts[1] + m] >> 14) +
					(BC7_COLOUR[starts[2] + m] >> 14);
				if (missed < least) {
					least = missed;
					best = m;
				}
			}
			for (let c: int32 = 0; c < 3; c++) {
				const entry = BC7_COLOUR[starts[c] + best];
				low[c] = (entry & 127) as int32;
				high[c] = ((entry >> 7) & 127) as int32;
			}
			map = MAPPINGS[best];
		}
		const turned = isTurned(rows, map);
		for (let c: int32 = 0; c < 3; c++) {
			bits.put((turned ? high[c] : low[c]) as uint32, 7);
			bits.put((turned ? low[c] : high[c]) as uint32, 7);
		}
		return mapped(rows, turned ? map ^ 255 : map);
	}

	private bc7Alphas(block: uint32, bits: BlockBits): uint32 {
		const rows = this.selectorsOf(block);
		const used = usedSelectors(rows);
		let low = this.colour(block, used.count == 2 ? 1 : 0, used.low);
		let high = low;
		let map: int32 = 0;
		if (used.count == 2) {
			high = this.colour(block, 1, used.high);
			map = 3 << (used.high * 2);
		} else if (used.count > 2) {
			const range: int32 = used.low == 1 ? 1 : (used.high == 2 ? 2 : 0);
			const entry = BC7_ALPHA[(this.base(block, 3) * 32 + this.base(block, 0)) * 3 + range];
			low = (entry & 255) as int32;
			high = ((entry >> 8) & 255) as int32;
			map = (entry >> 16) as int32;
		}
		const turned = isTurned(rows, map);
		bits.put((turned ? high : low) as uint32, 8);
		bits.put((turned ? low : high) as uint32, 8);
		return mapped(rows, turned ? map ^ 255 : map);
	}

	// The texels of a colour block, its alpha the green of an `alpha` block or 255.
	texels(block: uint32, alpha: uint32 | null, out: Span<uint8>): void {
		const colours = zeros32(16);
		for (let s: int32 = 0; s < 4; s++) {
			for (let c: int32 = 0; c < 3; c++) { colours[s * 4 + c] = this.colour(block, c, s); }
			colours[s * 4 + 3] = alpha === null ? 255 : this.colour(alpha, 1, s);
		}
		const rows = this.selectorsOf(block);
		const alphaRows: uint32 = alpha === null ? 0 : this.selectorsOf(alpha);
		for (let i: int32 = 0; i < 16; i++) {
			const at: int32 = (((rows >> ((i * 2) as uint32)) & 3) as int32) * 4;
			for (let c: int32 = 0; c < 3; c++) { out[i * 4 + c] = colours[at + c] as uint8; }
			out[i * 4 + 3] = colours[(((alphaRows >> ((i * 2) as uint32)) & 3) as int32) * 4 + 3] as uint8;
		}
	}
}

struct UsedSelectors {
	low: int32;
	high: int32;
	count: int32;
}

function usedSelectors(rows: uint32): UsedSelectors {
	let met: int32 = 0;
	for (let i: int32 = 0; i < 16; i++) { met = met | (1 << (((rows >> ((i * 2) as uint32)) & 3) as int32)); }
	let used: UsedSelectors = { low: 3, high: 0, count: 0 };
	for (let s: int32 = 0; s < 4; s++) {
		if ((met & (1 << s)) == 0) { continue; }
		used.low = Math.min(used.low, s);
		used.high = s;
		used.count++;
	}
	return used;
}

// Whether the first texel's index would need its top bit, which BC7 leaves out: the ends then change
// places and every index with them.
function isTurned(rows: uint32, map: int32): boolean {
	return ((map >> (((rows & 3) as int32) * 2)) & 2) != 0;
}

// 31 bits of BC7 indices, each selector through `map`.
function mapped(rows: uint32, map: int32): uint32 {
	let indices: uint32 = 0;
	for (let i: int32 = 15; i >= 0; i--) {
		const selector = ((rows >> ((i * 2) as uint32)) & 3) as int32;
		const index = ((map >> (selector * 2)) & 3) as uint32;
		indices = (indices << (i == 0 ? 1 as uint32 : 2 as uint32)) | index;
	}
	return indices;
}

// decode_tables: the codes every slice is written in, before the codebooks they name.
export function readEtc1sTables(bytes: uint8[]): Etc1sCodebooks | null {
	const reader = new SymbolReader(bytes);
	const predictions = reader.code();
	const deltas = reader.code();
	const selectors = reader.code();
	const runs = reader.code();
	const recent = reader.take(13);
	if (predictions === null || deltas === null || selectors === null || runs === null) { return null; }
	return recent > 0 && reader.whole() ? new Etc1sCodebooks(predictions, deltas, selectors, runs, recent) : null;
}
