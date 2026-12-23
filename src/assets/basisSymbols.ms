// BasisLZ's Huffman codes and the bits they are read from (bitwise_decoder of the Basis Universal
// transcoder).
// Copyright (C) 2019-2024 Binomial LLC, Apache License 2.0: basis-LICENSE.txt. Changed: rewritten in
// MetaScript, without video, and a stream read past its end is refused.

import { zeros32 } from "./stbCommon";
import { BitReader, consume, ended, fill, readBits } from "./bitReader";

const SYMBOL_BITS: int32 = 14;
const LONGEST_CODE: int32 = 16;
const QUICK_BITS: int32 = 10;
const LENGTH_CODES: readonly int32[] = [17, 18, 19, 20, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15, 16];
const SHORT_ZEROS: int32 = 17;
const LONG_ZEROS: int32 = 18;
const SHORT_REPEAT: int32 = 19;

export const MOST_COUNT: int32 = 2147483647;

// A canonical Huffman code. `quick` holds, for each 10 bits a code may start, symbol * 32 + length, or 0
// where the code is longer or there is none.
export class SymbolCode {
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

export class SymbolReader extends BitReader {
	broken: boolean = false;

	constructor(bytes: uint8[]) { super(bytes, 0, bytes.length as int32); }

	whole(): boolean { return !this.broken && !this.ended(); }

	symbol(code: SymbolCode): int32 {
		if (this.bits < LONGEST_CODE) { this.fill(); }
		const quick = code.quick[(this.value & 1023) as int32];
		if (quick != 0) {
			this.consume(quick & 31);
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
				this.consume(n);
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
			const chunk = this.readBits(width + 1);
			value += ((chunk & ((1 << width) - 1)) as int64) << (shift as int64);
			if (chunk >> width == 0) { return Math.min(value, MOST_COUNT as int64) as int32; }
		}
		this.broken = true;
		return 0;
	}

	// read_huffman_table, or null when it holds none or a broken one.
	code(): SymbolCode | null {
		const symbols = this.readBits(SYMBOL_BITS);
		const used = this.readBits(5);
		if (symbols == 0 || used < 1 || used > (LENGTH_CODES.length as int32)) { return null; }
		const lengthLengths = zeros32(LENGTH_CODES.length as int32);
		for (let i: int32 = 0; i < used; i++) { lengthLengths[LENGTH_CODES[i]] = this.readBits(3); }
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
				at += this.readBits(3) + 3;
			} else if (symbol == LONG_ZEROS) {
				at += this.readBits(7) + 11;
			} else {
				const repeats: int32 = symbol == SHORT_REPEAT
					? this.readBits(2) + 3
					: this.readBits(7) + 7;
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
