// DWA's colour: 8x8 cosine blocks, their first coefficients apart from the others (OpenEXRCore
// internal_dwa_decoder.h @v3.4.6; three.js EXRLoader.js:883-1383 @61de141).

import { ExrChunk, ExrPlane, wordsEach } from "./exrChunk";
import { floatBitsOf, floatOf, halfOf } from "./hdrHalf";

const BLOCK: int32 = 64;

// By row, where each coefficient of a block lies along the zigzag.
const ZIGZAG: readonly int32[] = [
	0, 1, 5, 6, 14, 15, 27, 28, 2, 4, 7, 13, 16, 26, 29, 42, 3, 8, 12, 17, 25, 30, 41, 43, 9, 11, 18, 24, 31, 40, 44, 53,
	10, 19, 23, 32, 39, 45, 52, 54, 20, 22, 33, 38, 46, 51, 55, 60, 21, 34, 37, 47, 50, 56, 59, 61, 35, 36, 48, 49, 57, 58, 62, 63,
];

// 0.5 * cosf(k * 3.14159f / 16), for k of 4, 1, 2, 3, 5, 6 and 7.
const A: float32 = 0.353553623 as float32;
const B: float32 = 0.4903926551 as float32;
const C: float32 = 0.4619398117 as float32;
const D: float32 = 0.4157349467 as float32;
const E: float32 = 0.2777854502 as float32;
const F: float32 = 0.1913421601 as float32;
const G: float32 = 0.09754570574 as float32;

// The samples were coded in a curve near what the eye sees: a power up to 1, a logarithm past it.
export function dwaCurve(): uint16[] {
	const curve: uint16[] = new Array<uint16>(65536);
	for (let i: int32 = 0; i < 65536; i++) {
		const value = floatOf(i as uint16) as float64;
		const size = Math.abs(value);
		const light = size <= 1.0 ? Math.pow(size, 2.2) : Math.pow(9.02501329156, size - 1.0);
		curve[i] = (i & 0x7C00) == 0x7C00 ? 0 : halfOf(Math.min(light, 65504.0) * (value < 0.0 ? -1.0 : 1.0) as float32);
	}
	return curve;
}

// A rowwise and then a columnwise inverse cosine transform.
function uncosine(block: Span<float32>): void {
	for (let pass: int32 = 0; pass < 2; pass++) {
		const step: int32 = pass == 0 ? 1 : 8;
		for (let line: int32 = 0; line < 8; line++) {
			const at: int32 = pass == 0 ? line * 8 : line;
			const v0 = block[at];
			const v1 = block[at + step];
			const v2 = block[at + step * 2];
			const v3 = block[at + step * 3];
			const v4 = block[at + step * 4];
			const v5 = block[at + step * 5];
			const v6 = block[at + step * 6];
			const v7 = block[at + step * 7];
			const odd0: float32 = B * v1 + D * v3 + E * v5 + G * v7;
			const odd1: float32 = D * v1 - G * v3 - B * v5 - E * v7;
			const odd2: float32 = E * v1 - B * v3 + G * v5 + D * v7;
			const odd3: float32 = G * v1 - E * v3 + D * v5 - B * v7;
			const sum: float32 = A * (v0 + v4);
			const difference: float32 = A * (v0 - v4);
			const outer: float32 = C * v2 + F * v6;
			const inner: float32 = F * v2 - C * v6;
			const even0: float32 = sum + outer;
			const even1: float32 = difference + inner;
			const even2: float32 = difference - inner;
			const even3: float32 = sum - outer;
			block[at] = even0 + odd0;
			block[at + step] = even1 + odd1;
			block[at + step * 2] = even2 + odd2;
			block[at + step * 3] = even3 + odd3;
			block[at + step * 4] = even3 - odd3;
			block[at + step * 5] = even2 - odd2;
			block[at + step * 6] = even1 - odd1;
			block[at + step * 7] = even0 - odd0;
		}
	}
}

// The coefficients of cosine blocks: the first of each, and the others in runs.
export class Coefficients {
	first: uint16[] = [];
	firstAt: int32 = 0;
	others: uint16[] = [];
	othersAt: int32 = 0;
	along: uint16[BLOCK] = [];
}

// One block's coefficients into `block`, back from its 8x8 cosines. False when they run out.
function readBlock(from: Coefficients, first: uint16, block: Span<float32>): boolean {
	const along: Span<uint16> = from.along;
	for (let i: int32 = 0; i < BLOCK; i++) { along[i] = 0; }
	along[0] = first;
	let last: int32 = 0;
	let place: int32 = 1;
	while (place < BLOCK) {
		if (from.othersAt >= from.others.length) { return false; }
		const value = from.others[from.othersAt] as int32;
		from.othersAt++;
		if (value >> 8 == 0xFF) {
			const zeros: int32 = value & 255;
			place += zeros == 0 ? BLOCK : zeros;
		} else {
			along[place] = value as uint16;
			last = place;
			place++;
		}
	}
	if (last == 0) {
		const flat: float32 = floatOf(first) * (0.3535536 as float32) * (0.3535536 as float32);
		for (let i: int32 = 0; i < BLOCK; i++) { block[i] = flat; }
		return true;
	}
	for (let i: int32 = 0; i < BLOCK; i++) { block[i] = floatOf(along[ZIGZAG[i]]); }
	uncosine(block);
	return true;
}

// Rec. 709 luma and chroma, in the coded curve, back to red, green and blue.
function unluma(blocks: Span<float32>): void {
	for (let i: int32 = 0; i < BLOCK; i++) {
		const luma = blocks[i];
		const blue = blocks[BLOCK + i];
		const red = blocks[2 * BLOCK + i];
		blocks[i] = luma + (1.5747 as float32) * red;
		blocks[BLOCK + i] = luma - (0.1873 as float32) * blue - (0.4682 as float32) * red;
		blocks[2 * BLOCK + i] = luma + (1.8556 as float32) * blue;
	}
}

// The planes `members` of one size, coded together, into `words`.
export function readCosines(
	from: Coefficients, chunk: Readonly<ExrChunk>, members: Readonly<Span<int32>>, curve: Readonly<Span<uint16>>, words: Span<uint16>,
): boolean {
	const width: int32 = chunk.planes[members[0]].width;
	const height: int32 = chunk.planes[members[0]].height;
	const across: int32 = (width + 7) / 8;
	const down: int32 = (height + 7) / 8;
	const parts: int32 = members.length;
	if (from.first.length - from.firstAt < across * down * parts) { return false; }
	let blocks: Vec<float32> = new Array(BLOCK * parts);
	for (let by: int32 = 0; by < down; by++) {
		for (let bx: int32 = 0; bx < across; bx++) {
			for (let part: int32 = 0; part < parts; part++) {
				const first = from.first[from.firstAt + across * down * part + by * across + bx];
				if (!readBlock(from, first, blocks[part * BLOCK..(part + 1) * BLOCK])) { return false; }
			}
			if (parts == 3) { unluma(blocks); }
			const columns: int32 = Math.min(8, width - bx * 8);
			const rows: int32 = Math.min(8, height - by * 8);
			for (let part: int32 = 0; part < parts; part++) {
				const plane: Borrow<ExrPlane> = chunk.planes[members[part]];
				const curved = parts == 3 || !plane.linear;
				const each: int32 = wordsEach(plane.sample);
				for (let y: int32 = 0; y < rows; y++) {
					const to: int32 = plane.start + ((by * 8 + y) * width + bx * 8) * each;
					for (let x: int32 = 0; x < columns; x++) {
						const coded = halfOf(blocks[part * BLOCK + y * 8 + x]);
						const half = curved ? curve[coded as int32] : coded;
						if (each == 1) { words[to + x] = half; } else { putFloat(words, to + x * 2, floatBitsOf(half)); }
					}
				}
			}
		}
	}
	from.firstAt += across * down * parts;
	return true;
}

function putFloat(words: Span<uint16>, at: int32, bits: uint32): void {
	words[at] = (bits & 65535) as uint16;
	words[at + 1] = (bits >> 16) as uint16;
}
