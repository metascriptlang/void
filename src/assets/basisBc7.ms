// Void Asset — a UASTC block as the BC7 block nearest to it: each UASTC mode has a BC7 mode of its
// partitions and weights, so only the endpoints are rounded again (transcode_uastc_to_bc7,
// encode_bc7_block of the Basis Universal transcoder, basisu_transcoder.cpp:13755-13922, 14996-15640
// @e7cfa29 of Godot).
// Copyright (C) 2019-2024 Binomial LLC, Apache License 2.0: basis-LICENSE.txt. Changed: rewritten in
// MetaScript; the p-bits are chosen in integers, which gives what its floats give for every endpoint.

import { zeros32 } from "./stbCommon";
import { BLOCK_TEXELS, BlockBits } from "./basisBits";
import { UASTC_SOLID, UastcBlock } from "./basisUastc";
import {
	BC7_ANCHORS_2, BC7_ANCHORS_3, BC7_LAST_ANCHORS_3, BC7_PATTERNS_2, BC7_PATTERNS_3, PATTERN_BC7, PATTERN_ORDERS,
	SOLID_5, SOLID_6,
} from "./basisTables";

// By BC7 mode; UASTC needs neither 0 nor 4.
const SUBSETS: readonly int32[] = [3, 2, 3, 2, 1, 1, 1, 2];
const INDEX_BITS: readonly int32[] = [3, 3, 2, 2, 2, 2, 4, 2];
const COLOUR_BITS: readonly int32[] = [4, 6, 5, 7, 5, 7, 7, 5];
const ALPHA_BITS: readonly int32[] = [0, 0, 0, 0, 6, 8, 7, 5];
const P_BITS: readonly int32[] = [2, 1, 0, 2, 0, 0, 2, 2];
const TWO_PLANES: int32 = 5;

// Which BC7 subset each ASTC one is, by the order a pattern of three names.
const TO_BC7: readonly int32[] = [0, 1, 2, 1, 2, 0, 2, 0, 1, 2, 1, 0, 0, 2, 1, 1, 0, 2];

const WEIGHTS_3_TO_4: readonly int32[] = [0, 2, 4, 6, 9, 11, 13, 15];
const WEIGHTS_5_TO_4: readonly int32[] = [
	0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 6, 7, 8, 9, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13, 14, 14, 15, 15,
];

// bc7_convert_partition_index_3_to_2: which of a UASTC pattern's two subsets BC7's `part` of three
// lies in.
function astcPart(part: int32, order: int32): int32 {
	const merged: int32 = match (order >> 1) {
		0 => part <= 1 ? 0 : 1,
		1 => part == 0 ? 0 : 1,
		_ => part == 1 ? 1 : 0,
	};
	return (order & 1) != 0 ? 1 - merged : merged;
}

// The nearest value of `total` bits that ends in `p`, for a colour of 8.
function endingIn(p: int32, colour: int32, total: int32): int32 {
	const top: int32 = (1 << total) - 1;
	const nearest: int32 = (colour * top + 255 * (1 - p)) / 510 * 2 + p;
	return Math.min(Math.max(nearest, p), top - 1 + p);
}

function widened(value: int32, total: int32): int32 {
	const high: int32 = value << (8 - total);
	return high | (high >> total);
}

export class Bc7Block {
	private mode: int32 = 0;
	private partition: int32 = 0;
	private rotation: int32 = 0;
	private indices: int32[] = zeros32(BLOCK_TEXELS);
	private alphas: int32[] = zeros32(BLOCK_TEXELS);
	// By subset, channel and side, without the p-bit; and the p-bits by subset and side.
	private ends: int32[] = zeros32(24);
	private pBits: int32[] = zeros32(6);
	private bits: BlockBits = new BlockBits();

	from(block: UastcBlock, out: Span<uint8>, to: int32): void {
		this.partition = 0;
		this.rotation = 0;
		if (block.mode == UASTC_SOLID) {
			this.solid(block.solid);
		} else {
			for (let i: int32 = 0; i < BLOCK_TEXELS; i++) { this.indices[i] = block.weights[i * block.planes]; }
			match (block.mode) {
				1 => this.twins(block),
				2 => this.twoSubsets(block, 1, 6),
				3 => this.threeSubsets(block),
				4 => this.twoSubsets(block, 3, 7),
				6 | 11 | 13 | 17 => this.twoPlanes(block),
				7 => this.splitSubset(block),
				9 | 16 => this.twoSubsets(block, 7, 5),
				_ => this.oneSubset(block),
			};
		}
		this.pack(out, to);
	}

	// Mode 6, or mode 5 when neither p-bit gives all four channels exactly.
	private solid(colour: int32[]): void {
		let error0: int32 = 0;
		let error1: int32 = 0;
		for (let c: int32 = 0; c < 4; c++) {
			error0 += SOLID_6[colour[c] * 2] >> 14;
			error1 += SOLID_6[colour[c] * 2 + 1] >> 14;
		}
		const inexact = error0 > 0 && error1 > 0;
		const p: int32 = error1 < error0 ? 1 : 0;
		this.mode = inexact ? TWO_PLANES : 6;
		for (let c: int32 = 0; c < 4; c++) {
			const pair: int32 = inexact ? SOLID_5[colour[c]] : SOLID_6[colour[c] * 2 + p];
			this.ends[c * 2] = inexact && c == 3 ? colour[c] : pair & 127;
			this.ends[c * 2 + 1] = inexact && c == 3 ? colour[c] : (pair >> 7) & 127;
		}
		for (let i: int32 = 0; i < BLOCK_TEXELS; i++) {
			this.indices[i] = inexact ? 1 : 5;
			this.alphas[i] = 0;
		}
		this.pBits[0] = p;
		this.pBits[1] = p;
	}

	private oneSubset(block: UastcBlock): void {
		this.mode = 6;
		this.fitEnds(block, 0, 0, 7);
		for (let i: int32 = 0; i < BLOCK_TEXELS; i++) {
			const weight = this.indices[i];
			this.indices[i] = match (block.mode) {
				5 | 12 => WEIGHTS_3_TO_4[weight],
				14 => weight * 5,
				18 => WEIGHTS_5_TO_4[weight],
				_ => weight,
			};
		}
	}

	// BC7 has no mode of one subset with these weights, so both of its two are the same.
	private twins(block: UastcBlock): void {
		this.mode = 3;
		this.fitEnds(block, 0, 0, 7);
		this.fitEnds(block, 0, 1, 7);
	}

	private twoSubsets(block: UastcBlock, mode: int32, width: int32): void {
		this.mode = mode;
		this.partition = PATTERN_BC7[block.pattern];
		const turned = PATTERN_ORDERS[block.pattern];
		for (let subset: int32 = 0; subset < 2; subset++) { this.fitEnds(block, subset, subset ^ turned, width); }
	}

	private threeSubsets(block: UastcBlock): void {
		this.mode = 2;
		this.partition = PATTERN_BC7[block.pattern];
		const order = PATTERN_ORDERS[block.pattern];
		for (let subset: int32 = 0; subset < 3; subset++) { this.roundEnds(block, subset, TO_BC7[order * 3 + subset]); }
	}

	private splitSubset(block: UastcBlock): void {
		this.mode = 2;
		this.partition = PATTERN_BC7[block.pattern];
		const order = PATTERN_ORDERS[block.pattern];
		for (let part: int32 = 0; part < 3; part++) { this.roundEnds(block, astcPart(part, order), part); }
	}

	// The channel ASTC weighs apart takes alpha's place, which is the one BC7 weighs apart.
	private twoPlanes(block: UastcBlock): void {
		this.mode = TWO_PLANES;
		this.rotation = (block.split + 1) & 3;
		for (let c: int32 = 0; c < 4; c++) {
			const to: int32 = c == block.split ? 3 : (c == 3 ? block.split : c);
			for (let side: int32 = 0; side < 2; side++) {
				const colour = block.ends[c * 2 + side];
				this.ends[to * 2 + side] = to == 3 ? colour : (colour * 127 + 127) / 255;
			}
		}
		const scale: int32 = block.mode == 13 ? 3 : 1;
		for (let i: int32 = 0; i < BLOCK_TEXELS; i++) {
			this.indices[i] = this.indices[i] * scale;
			this.alphas[i] = block.weights[i * 2 + 1] * scale;
		}
	}

	private roundEnds(block: UastcBlock, subset: int32, to: int32): void {
		for (let i: int32 = 0; i < 6; i++) { this.ends[to * 8 + i] = (block.ends[subset * 8 + i] * 31 + 127) / 255; }
	}

	// determine_unique_pbits, or determine_shared_pbits where the mode has one p-bit for both ends: the
	// endpoints of `width` bits and the p-bits that miss a subset's colours least, 0 first.
	private fitEnds(block: UastcBlock, subset: int32, to: int32, width: int32): void {
		const total = width + 1;
		const channels: int32 = block.channels == 3 ? 3 : 4;
		const shared = P_BITS[this.mode] == 1;
		let missed: int32[2] = [0, 0];
		for (let side: int32 = 0; side < 2; side++) {
			for (let p: int32 = 0; p < 2; p++) {
				missed[p] = 0;
				for (let c: int32 = 0; c < channels; c++) {
					const low = block.ends[subset * 8 + c * 2 + side];
					const lowMiss = widened(endingIn(p, low, total), total) - low;
					missed[p] += lowMiss * lowMiss;
					if (shared) {
						const high = block.ends[subset * 8 + c * 2 + 1 - side];
						const highMiss = widened(endingIn(p, high, total), total) - high;
						missed[p] += highMiss * highMiss;
					}
				}
			}
			const p: int32 = missed[1] < missed[0] ? 1 : 0;
			this.pBits[to * 2 + side] = p;
			for (let c: int32 = 0; c < 4; c++) {
				const at = c * 2 + side;
				this.ends[to * 8 + at] = endingIn(p, block.ends[subset * 8 + at], total) >> 1;
			}
		}
	}

	private swapEnds(subset: int32, from: int32, until: int32): void {
		for (let at: int32 = subset * 8 + from * 2; at < subset * 8 + until * 2; at += 2) {
			const kept = this.ends[at];
			this.ends[at] = this.ends[at + 1];
			this.ends[at + 1] = kept;
		}
	}

	// encode_bc7_block. The first index of each subset goes without its top bit, so where that is 1 the
	// subset's ends change places.
	private pack(out: Span<uint8>, to: int32): void {
		const mode = this.mode;
		const partition = this.partition;
		const subsets = SUBSETS[mode];
		const width = INDEX_BITS[mode];
		const top: int32 = (1 << width) - 1;
		const pattern: uint32 = subsets == 1 ? 0 : (subsets == 2 ? BC7_PATTERNS_2[partition] : BC7_PATTERNS_3[partition]);
		let anchors: int32 = 0;
		for (let subset: int32 = 0; subset < subsets; subset++) {
			let anchor: int32 = 0;
			if (subset == 2) {
				anchor = BC7_LAST_ANCHORS_3[partition];
			} else if (subset == 1) {
				anchor = subsets == 2 ? BC7_ANCHORS_2[partition] : BC7_ANCHORS_3[partition];
			}
			anchors = anchors | (1 << anchor);
			if ((this.indices[anchor] >> (width - 1)) == 0) { continue; }
			for (let i: int32 = 0; i < BLOCK_TEXELS; i++) {
				if (((pattern >> ((2 * i) as uint32)) & 3) == (subset as uint32)) { this.indices[i] = top - this.indices[i]; }
			}
			this.swapEnds(subset, 0, mode == TWO_PLANES ? 3 : 4);
			const kept = this.pBits[subset * 2];
			this.pBits[subset * 2] = this.pBits[subset * 2 + 1];
			this.pBits[subset * 2 + 1] = kept;
		}
		if (mode == TWO_PLANES && this.alphas[0] > 1) {
			for (let i: int32 = 0; i < BLOCK_TEXELS; i++) { this.alphas[i] = 3 - this.alphas[i]; }
			this.swapEnds(0, 3, 4);
		}

		const bits = this.bits;
		bits.clear();
		bits.put((1 as uint32) << (mode as uint32), mode + 1);
		if (mode == TWO_PLANES) { bits.put(this.rotation as uint32, 2); }
		if (subsets > 1) { bits.put(partition as uint32, 6); }
		for (let c: int32 = 0; c < (mode >= 4 ? 4 : 3); c++) {
			const precision: int32 = c == 3 ? ALPHA_BITS[mode] : COLOUR_BITS[mode];
			for (let subset: int32 = 0; subset < subsets; subset++) {
				bits.put(this.ends[subset * 8 + c * 2] as uint32, precision);
				bits.put(this.ends[subset * 8 + c * 2 + 1] as uint32, precision);
			}
		}
		for (let subset: int32 = 0; subset < subsets; subset++) {
			for (let side: int32 = 0; side < P_BITS[mode]; side++) { bits.put(this.pBits[subset * 2 + side] as uint32, 1); }
		}
		for (let i: int32 = 0; i < BLOCK_TEXELS; i++) {
			bits.put(this.indices[i] as uint32, ((anchors >> i) & 1) != 0 ? width - 1 : width);
		}
		if (mode == TWO_PLANES) {
			for (let i: int32 = 0; i < BLOCK_TEXELS; i++) { bits.put(this.alphas[i] as uint32, i == 0 ? 1 : 2); }
		}
		bits.store(out, to);
	}
}
