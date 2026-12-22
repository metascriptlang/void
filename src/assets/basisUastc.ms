// Void Asset — a UASTC LDR 4x4 block: read into its endpoints and weights, and written as texels or as
// the ASTC block it stands for (unpack_uastc, pack_astc_block of the Basis Universal transcoder,
// basisu_transcoder.cpp:14380-14990, 14126 @e7cfa29 of Godot; Khronos Data Format 1.3 §UASTC).
// Copyright (C) 2019-2024 Binomial LLC, Apache License 2.0: basis-LICENSE.txt. Changed: rewritten in
// MetaScript, without the hints for ETC and BC1.

import { zeros32 } from "./stbCommon";
import { BLOCK_TEXELS, BlockBits } from "./basisBits";
import { ENDPOINTS, MODE_OF_BITS, PATTERNS, PATTERN_SEEDS, QUINTS, TRITS } from "./basisTables";

const MODES: int32 = 19;
export const UASTC_SOLID: int32 = 8;
const LAST_CHANNEL: int32 = 3;

// By mode; a solid block has only its colour.
const MODE_BITS: readonly int32[] = [4, 6, 5, 5, 5, 5, 5, 5, 5, 5, 3, 2, 3, 5, 5, 7, 6, 6, 4];
const HINT_BITS: readonly int32[] = [15, 15, 15, 15, 15, 15, 15, 15, 0, 23, 17, 17, 17, 23, 23, 23, 23, 23, 15];
const WEIGHT_BITS: readonly int32[] = [4, 2, 3, 2, 2, 3, 2, 2, 0, 2, 4, 2, 3, 1, 2, 4, 2, 2, 5];
const RANGES: readonly int32[] = [19, 20, 8, 7, 12, 20, 18, 12, 0, 8, 13, 13, 19, 20, 20, 20, 20, 20, 11];
const SUBSETS: readonly int32[] = [1, 1, 2, 3, 2, 1, 1, 2, 0, 2, 1, 1, 1, 1, 1, 1, 2, 1, 1];
const PLANES: readonly int32[] = [1, 1, 1, 1, 1, 1, 2, 1, 0, 1, 1, 2, 1, 2, 1, 1, 1, 2, 1];
const CHANNELS: readonly int32[] = [3, 3, 3, 3, 3, 3, 3, 3, 4, 4, 4, 4, 4, 4, 4, 2, 2, 2, 3];
const ASTC_BLOCK_MODES: readonly uint32[] = [
	0x242, 0x42, 0x53, 0x42, 0x42, 0x53, 0x442, 0x42, 0, 0x42, 0x242, 0x442, 0x53, 0x441, 0x42, 0x242, 0x42, 0x442,
	0x253,
];

// The bits a last group of so many trits or quints takes.
const TRIT_BITS: readonly int32[] = [0, 2, 4, 5, 7, 8];
const QUINT_BITS: readonly int32[] = [0, 3, 5, 7];

// The weights of 1, 2, 3, 4 and 5 bits one after another, from (1 << bits) - 2.
const WEIGHTS: readonly int32[] = [
	0, 64,
	0, 21, 43, 64,
	0, 9, 18, 27, 37, 46, 55, 64,
	0, 4, 8, 12, 17, 21, 25, 29, 35, 39, 43, 47, 52, 56, 60, 64,
	0, 2, 4, 6, 8, 10, 12, 14, 16, 18, 20, 22, 24, 26, 28, 30, 34, 36, 38, 40, 42, 44, 46, 48, 50, 52, 54, 56, 58, 60, 62, 64,
];

// How many values the digit of an endpoint range takes: trits 3, quints 5, else 1 for none.
function digitOf(range: int32): int32 {
	return match (range) {
		7 | 13 | 19 => 3,
		12 | 18 => 5,
		_ => 1,
	};
}

function plainBits(range: int32): int32 {
	return match (range) {
		7 => 2,
		12 => 3,
		8 | 13 => 4,
		11 | 18 => 5,
		19 => 6,
		_ => 8,
	};
}

function unquantized(range: int32, value: int32): int32 {
	return match (range) {
		7 => ENDPOINTS[value],
		8 => value * 17,
		11 => (value << 3) | (value >> 2),
		12 => ENDPOINTS[12 + value],
		13 => ENDPOINTS[52 + value],
		18 => ENDPOINTS[100 + value],
		19 => ENDPOINTS[260 + value],
		_ => value,
	};
}

// astc_interpolate, of the 16-bit colours the 8-bit ones stand for.
function between(low: int32, high: int32, weight: int32): int32 {
	return ((low * 257 * (64 - weight) + high * 257 * weight + 32) >> 6) >> 8;
}

export class UastcBlock {
	mode: int32 = 0;
	subsets: int32 = 1;
	planes: int32 = 1;
	channels: int32 = 4;
	// The row of PATTERNS that says which subset a texel is in; for one subset it is not read.
	pattern: int32 = 0;
	// The channel the second plane weighs.
	split: int32 = 0;
	solid: int32[] = zeros32(4);
	// By subset, channel and side (low, high), as stored and as 8-bit colours with every channel filled.
	private stored: int32[] = zeros32(18);
	ends: int32[] = zeros32(24);
	// By texel and plane.
	weights: int32[] = zeros32(32);
	private bits: BlockBits = new BlockBits();

	// False for a block of no known mode or pattern.
	read(bytes: Readonly<Span<uint8>>, from: int32): boolean {
		const bits = this.bits;
		bits.load(bytes, from);
		const mode = MODE_OF_BITS[(bytes[from] & 127) as int32];
		if (mode >= MODES) { return false; }
		this.mode = mode;
		bits.at = MODE_BITS[mode];
		if (mode == UASTC_SOLID) {
			for (let c: int32 = 0; c < 4; c++) { this.solid[c] = bits.take(8); }
			return true;
		}
		bits.at += HINT_BITS[mode];
		this.subsets = SUBSETS[mode];
		this.planes = PLANES[mode];
		this.channels = CHANNELS[mode];
		if (this.subsets > 1 && !this.readPattern()) { return false; }
		this.split = LAST_CHANNEL;
		if (this.planes == 2 && this.channels > 2) { this.split = bits.take(2); }
		this.readEndpoints();
		this.readWeights();
		return true;
	}

	subsetOf(texel: int32): int32 {
		return this.subsets == 1 ? 0 : ((PATTERNS[this.pattern] >> ((2 * texel) as uint32)) & 3) as int32;
	}

	private readPattern(): boolean {
		const index = this.bits.take(this.subsets == 3 ? 4 : 5);
		const first: int32 = this.subsets == 3 ? 30 : (this.mode == 7 ? 41 : 0);
		const count: int32 = this.subsets == 3 ? 11 : (this.mode == 7 ? 19 : 30);
		this.pattern = first + index;
		return index < count;
	}

	// The digits of all endpoints come first, in groups, then the plain bits of each.
	private readEndpoints(): void {
		const bits = this.bits;
		const range = RANGES[this.mode];
		const digit = digitOf(range);
		const plain = plainBits(range);
		const count = this.channels * 2 * this.subsets;
		const group: int32 = digit == 1 ? count : (digit == 3 ? 5 : 3);
		for (let at: int32 = 0; at < count; at += group) {
			const held = Math.min(group, count - at);
			let packed: int32 = digit == 1 ? 0 : bits.take(digit == 3 ? TRIT_BITS[held] : QUINT_BITS[held]);
			for (let i: int32 = 0; i < held; i++) {
				this.stored[at + i] = (packed % digit) << plain;
				packed = packed / digit;
			}
		}
		for (let i: int32 = 0; i < count; i++) { this.stored[i] = this.stored[i] | bits.take(plain); }

		for (let subset: int32 = 0; subset < this.subsets; subset++) {
			const from = subset * this.channels * 2;
			for (let c: int32 = 0; c < 4; c++) {
				const channel: int32 = this.channels == 2 ? (c == LAST_CHANNEL ? 1 : 0) : c;
				for (let side: int32 = 0; side < 2; side++) {
					this.ends[subset * 8 + c * 2 + side] = channel < this.channels
						? unquantized(range, this.stored[from + channel * 2 + side])
						: 255;
				}
			}
		}
	}

	// The first texel of a subset goes without the top bit of its weights, which is 0.
	private readWeights(): void {
		const width = WEIGHT_BITS[this.mode];
		let met: int32 = 0;
		for (let texel: int32 = 0; texel < BLOCK_TEXELS; texel++) {
			const subset: int32 = 1 << this.subsetOf(texel);
			const taken: int32 = (met & subset) == 0 ? width - 1 : width;
			met = met | subset;
			for (let plane: int32 = 0; plane < this.planes; plane++) {
				this.weights[texel * this.planes + plane] = this.bits.take(taken);
			}
		}
	}

	// The 16 texels, RGBA from the top left.
	texels(out: Span<uint8>): void {
		if (this.mode == UASTC_SOLID) {
			for (let i: int32 = 0; i < BLOCK_TEXELS * 4; i++) { out[i] = this.solid[i % 4] as uint8; }
			return;
		}
		const table: int32 = (1 << WEIGHT_BITS[this.mode]) - 2;
		for (let texel: int32 = 0; texel < BLOCK_TEXELS; texel++) {
			const ends = this.subsetOf(texel) * 8;
			for (let c: int32 = 0; c < 4; c++) {
				const plane: int32 = this.planes == 2 && c == this.split ? 1 : 0;
				const weight = WEIGHTS[table + this.weights[texel * this.planes + plane]];
				out[texel * 4 + c] = between(this.ends[ends + c * 2], this.ends[ends + c * 2 + 1], weight) as uint8;
			}
		}
	}

	// Changes the block read: its subsets are turned where ASTC would take a brighter low end for its
	// blue contraction.
	astc(out: Span<uint8>, to: int32): void {
		const block = this.bits;
		block.clear();
		if (this.mode == UASTC_SOLID) {
			block.put(0xFFFFFDFC, 32);
			block.put(0xFFFFFFFF, 32);
			for (let c: int32 = 0; c < 4; c++) { block.put((this.solid[c] * 257) as uint32, 16); }
			block.store(out, to);
			return;
		}
		if (this.channels > 2) { this.turnSubsets(); }
		const width = WEIGHT_BITS[this.mode];
		const weights = BLOCK_TEXELS * this.planes;
		const endpointMode: uint32 = (this.channels * 4 - 4) as uint32;
		block.put(ASTC_BLOCK_MODES[this.mode], 11);
		block.put((this.subsets - 1) as uint32, 2);
		if (this.subsets == 1) {
			block.put(endpointMode, 4);
		} else {
			block.put(PATTERN_SEEDS[this.pattern] as uint32, 10);
			block.put(endpointMode << 2, 6);
		}
		this.putEndpoints();
		if (this.planes == 2) {
			block.at = 128 - weights * width - 2;
			block.put(this.split as uint32, 2);
		}
		// The weights run down from the top, each from its lowest bit.
		for (let i: int32 = 0; i < weights; i++) {
			for (let b: int32 = 0; b < width; b++) {
				if (((this.weights[i] >> b) & 1) != 0) { block.set(127 - i * width - b); }
			}
		}
		block.store(out, to);
	}

	private turnSubsets(): void {
		const top: int32 = (1 << WEIGHT_BITS[this.mode]) - 1;
		for (let subset: int32 = 0; subset < this.subsets; subset++) {
			const ends = subset * 8;
			const low = this.ends[ends] + this.ends[ends + 2] + this.ends[ends + 4];
			const high = this.ends[ends + 1] + this.ends[ends + 3] + this.ends[ends + 5];
			if (high >= low) { continue; }
			const from = subset * this.channels * 2;
			for (let c: int32 = 0; c < this.channels; c++) {
				const kept = this.stored[from + c * 2];
				this.stored[from + c * 2] = this.stored[from + c * 2 + 1];
				this.stored[from + c * 2 + 1] = kept;
			}
			for (let i: int32 = 0; i < BLOCK_TEXELS * this.planes; i++) {
				if (this.subsetOf(i / this.planes) == subset) { this.weights[i] = top - this.weights[i]; }
			}
		}
	}

	// astc_pack_bise: five trits or three quints and their values' plain bits, woven together.
	private putEndpoints(): void {
		const block = this.bits;
		const range = RANGES[this.mode];
		const digit = digitOf(range);
		const plain = plainBits(range);
		const count = this.channels * 2 * this.subsets;
		if (digit == 1) {
			for (let i: int32 = 0; i < count; i++) { block.put(this.stored[i] as uint32, plain); }
			return;
		}
		const group: int32 = digit == 3 ? 5 : 3;
		for (let at: int32 = 0; at < count; at += group) {
			let digits: int32 = 0;
			for (let i: int32 = group - 1; i >= 0; i--) {
				digits = digits * digit + (at + i < count ? this.stored[at + i] >> plain : 0);
			}
			let packed: int32 = digit == 3 ? TRITS[digits] : QUINTS[digits];
			for (let i: int32 = 0; i < group; i++) {
				const value: int32 = at + i < count ? this.stored[at + i] & ((1 << plain) - 1) : 0;
				const share: int32 = digit == 3 ? (i == 2 || i == 4 ? 1 : 2) : (i == 0 ? 3 : 2);
				block.put(value as uint32, plain);
				block.put((packed & ((1 << share) - 1)) as uint32, share);
				packed = packed >> share;
			}
		}
	}
}
