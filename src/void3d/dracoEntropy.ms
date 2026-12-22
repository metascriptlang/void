// Draco's bytes, bits and entropy coders (draco.ms): core/decoder_buffer.h, core/varint_decoding.h,
// compression/entropy/ans.h, rans_symbol_decoder.h, symbol_decoding.cc and
// compression/bit_coders/rans_bit_decoder.cc of google/draco d6c1acf.
// Copyright 2016 The Draco Authors, Apache License 2.0: draco-LICENSE.txt.

import { Buffer } from "std/core/buffer";

const INT32_LIMIT: uint32 = 2147483647;

// The low 32 bits as a signed number, where C++ lets a cast wrap.
export function low32(value: int64): int32 {
	const bits = value as uint32;
	return bits > INT32_LIMIT ? ((bits as int64) - 4294967296) as int32 : bits as int32;
}

// ConvertSymbolToSignedInt.
export function signedOf(symbol: uint32): int32 {
	const half = (symbol >> 1) as int32;
	return (symbol & 1) == 0 ? half : -half - 1;
}

const scratch = Buffer.alloc(4);

// Reads past the end give 0 and leave a reason; whoever loops or allocates by what it read looks first.
export class DracoReader {
	bytes: uint8[];
	pos: int32 = 0;
	why: string = "";

	constructor(bytes: uint8[]) { this.bytes = bytes; }

	left(): int32 { return (this.bytes.length as int32) - this.pos; }

	ok(): boolean { return this.why == ""; }

	// Keeps the first reason and answers false, for a caller that gives up with it.
	fail(why: string): boolean {
		if (this.why == "") { this.why = why; }
		return false;
	}

	byte(): int32 {
		if (this.left() < 1) {
			this.fail("it ends too early");
			return 0;
		}
		const value = this.bytes[this.pos] as int32;
		this.pos++;
		return value;
	}

	// A byte read as int8.
	signedByte(): int32 {
		const value = this.byte();
		return value > 127 ? value - 256 : value;
	}

	word(byteCount: int32 = 4): uint32 {
		let value: uint32 = 0;
		for (let i: int32 = 0; i < byteCount; i++) { value |= (this.byte() as uint32) << ((8 * i) as uint32); }
		return value;
	}

	float(): float32 {
		for (let i = 0; i < 4; i++) { scratch[i] = this.byte() as uint8; }
		return scratch.readFloatLE(0) as float32;
	}

	// A varint that counts something, so one past int32 is as broken as one past the end.
	count(): int32 {
		let value: uint32 = 0;
		for (let i: int32 = 0; i < 5; i++) {
			const part = this.byte();
			value |= ((part & 127) as uint32) << ((7 * i) as uint32);
			if (part < 128) {
				if (value <= INT32_LIMIT) { return value as int32; }
				break;
			}
		}
		this.fail("a count is out of range");
		return 0;
	}

	skip(byteCount: int32): void {
		if (byteCount > this.left()) { this.fail("it ends too early"); } else { this.pos += byteCount; }
	}
}

// Bits from the lowest of each byte up; 0 past the end, as DecoderBuffer::BitDecoder.
export class DracoBits {
	private bytes: uint8[];
	private pos: int32;
	private shift: int32 = 0;

	constructor(reader: DracoReader) {
		this.bytes = reader.bytes;
		this.pos = reader.pos;
	}

	take(bitCount: int32): uint32 {
		let value: uint32 = 0;
		for (let i: int32 = 0; i < bitCount && this.pos < (this.bytes.length as int32); i++) {
			value |= (((this.bytes[this.pos] as int32) >> this.shift) & 1) as uint32 << (i as uint32);
			this.shift++;
			if (this.shift == 8) {
				this.shift = 0;
				this.pos++;
			}
		}
		return value;
	}

	// Where the byte after the last one read from is.
	end(): int32 { return this.shift > 0 ? this.pos + 1 : this.pos; }
}

const IO_BASE: uint32 = 256;

// An ANS stream, read from its last byte back.
class AnsStream {
	bytes: uint8[];
	start: int32 = 0;
	at: int32 = 0;
	state: uint32 = 0;

	constructor(bytes: uint8[]) { this.bytes = bytes; }

	// ans_read_init and RAnsDecoder::read_init; the first knows no form of 4 bytes.
	open(reader: DracoReader, size: int32, base: uint32, longest: int32): boolean {
		if (size < 1 || size > reader.left()) { return reader.fail("an entropy stream has no room"); }
		this.start = reader.pos;
		reader.pos += size;
		const form = ((this.bytes[reader.pos - 1] as int32) >> 6) + 1;
		if (form > longest || form > size) { return reader.fail("an entropy stream has no end"); }
		let state: uint32 = 0;
		for (let i: int32 = 0; i < form; i++) {
			state |= (this.bytes[reader.pos - form + i] as uint32) << ((8 * i) as uint32);
		}
		const kept: uint32 = form == 4 ? 0x3FFFFFFF : ((1 as uint32) << ((8 * form - 2) as uint32)) - 1;
		this.state = (state & kept) + base;
		this.at = size - form;
		return this.state < base * IO_BASE ? true : reader.fail("an entropy stream has no end");
	}

	pull(): void {
		this.at--;
		this.state = this.state * IO_BASE + (this.bytes[this.start + this.at] as uint32);
	}
}

const BITS_BASE: uint32 = 4096;

// RAnsBitDecoder.
export class DracoFlags {
	private stream: AnsStream;
	private likely: uint32 = 0;

	constructor(reader: DracoReader) { this.stream = new AnsStream(reader.bytes); }

	open(reader: DracoReader): boolean {
		this.likely = ((256 - reader.byte()) & 255) as uint32;
		const size = reader.count();
		return reader.ok() && this.stream.open(reader, size, BITS_BASE, 3);
	}

	next(): boolean {
		const stream = this.stream;
		if (stream.state < BITS_BASE && stream.at > 0) { stream.pull(); }
		const whole = (stream.state >> 8) * this.likely;
		const rest = stream.state & 255;
		const set = rest < this.likely;
		stream.state = set ? whole + rest : stream.state - whole - this.likely;
		return set;
	}
}

// RAnsSymbolDecoder.
class SymbolStream {
	private stream: AnsStream;
	private precisionBits: uint32;
	private chances: uint32[] = [];
	private below: uint32[] = [];
	private symbolAt: int32[] = [];

	constructor(reader: DracoReader, uniqueBits: int32) {
		this.stream = new AnsStream(reader.bytes);
		this.precisionBits = Math.min(20, Math.max(12, 3 * uniqueBits / 2)) as uint32;
	}

	open(reader: DracoReader): boolean {
		const symbols = reader.count();
		if (!reader.ok() || symbols == 0 || symbols / 64 > reader.left()) { return reader.fail("a symbol table is broken"); }
		this.chances = new Array(symbols);
		for (let i: int32 = 0; i < symbols; i++) {
			const head = reader.byte();
			const more = head & 3;
			if (more == 3) {
				const zeros = (head >> 2) + 1;
				if (i + zeros > symbols) { return reader.fail("a symbol table is broken"); }
				for (let j: int32 = 0; j < zeros; j++) { this.chances[i + j] = 0; }
				i += zeros - 1;
				continue;
			}
			this.chances[i] = ((head >> 2) as uint32) | (reader.word(more) << 6);
		}
		return reader.ok() && this.tabulate(reader);
	}

	// rans_build_look_up_table.
	private tabulate(reader: DracoReader): boolean {
		const precision = (1 as uint32) << this.precisionBits;
		this.below = new Array(this.chances.length);
		this.symbolAt = new Array(precision as int32);
		let sum: uint32 = 0;
		for (let i: int32 = 0; i < (this.chances.length as int32); i++) {
			const chance = this.chances[i];
			if (chance > precision - sum) { return reader.fail("a symbol table is broken"); }
			this.below[i] = sum;
			for (let j: uint32 = 0; j < chance; j++) { this.symbolAt[(sum + j) as int32] = i; }
			sum += chance;
		}
		return sum == precision ? true : reader.fail("a symbol table is broken");
	}

	start(reader: DracoReader): boolean {
		const size = reader.count();
		return reader.ok() && this.stream.open(reader, size, (4 as uint32) << this.precisionBits, 4);
	}

	next(): int32 {
		const stream = this.stream;
		const base = (4 as uint32) << this.precisionBits;
		while (stream.state < base && stream.at > 0) { stream.pull(); }
		const rest = stream.state & (((1 as uint32) << this.precisionBits) - 1);
		const symbol = this.symbolAt[rest as int32];
		stream.state = (stream.state >> this.precisionBits) * this.chances[symbol] + rest - this.below[symbol];
		return symbol;
	}
}

const TAGGED: int32 = 0;
const RAW: int32 = 1;

// DecodeSymbols: `count` values, those of one element sharing a length when they are tagged.
export function dracoSymbols(reader: DracoReader, count: int32, components: int32): uint32[] {
	const values: uint32[] = new Array(count);
	if (count == 0) { return values; }
	const scheme = reader.byte();
	if (scheme == TAGGED) {
		const lengths = new SymbolStream(reader, 5);
		if (!lengths.open(reader) || !lengths.start(reader)) { return values; }
		const bits = new DracoBits(reader);
		for (let i: int32 = 0; i < count; i += components) {
			const length = lengths.next();
			if (length > 32) {
				reader.fail("a value is longer than 32 bits");
				return values;
			}
			for (let j: int32 = 0; j < components; j++) { values[i + j] = bits.take(length); }
		}
		reader.pos = bits.end();
		return values;
	}
	const uniqueBits = reader.byte();
	if (scheme != RAW || uniqueBits < 1 || uniqueBits > 18) {
		reader.fail("its symbols are coded in no known way");
		return values;
	}
	const symbols = new SymbolStream(reader, uniqueBits);
	if (!symbols.open(reader) || !symbols.start(reader)) { return values; }
	for (let i: int32 = 0; i < count; i++) { values[i] = symbols.next() as uint32; }
	return values;
}
