// OpenEXR's DWAA and DWAB compressions: colour as quantized 8x8 cosine blocks, alpha as runs, the rest
// zipped (OpenEXRCore internal_dwa_compressor.h, internal_dwa_decoder.h, internal_dwa_classifier.h,
// internal_dwa_table_init.c @v3.4.6; three.js EXRLoader.js:883-1383, 1794-2024 @61de141).

import { longLengthAt, uint16At } from "./littleEndian";
import { BROKEN_CHUNK, ExrChunk, ExrPlane, ExrSample, wordsEach } from "./exrChunk";
import { floatBitsOf, floatOf, halfOf } from "./hdrHalf";
import { unrun, unstepped, unzipped } from "./exrPacked";
import { unhuffed } from "./exrPiz";

const SIZES: int32 = 11;
const SIZES_BYTES: int32 = SIZES * 8;
const AC_BY_HUFFMAN: int32 = 0;
const AC_BY_ZLIB: int32 = 1;
const BLOCK: int32 = 64;
const LONGEST_SUFFIX: int32 = 128;
const ALONE: int32 = -1;

enum DwaScheme { Zipped, Cosine, Runs }

const SCHEMES: readonly DwaScheme[] = [DwaScheme.Zipped, DwaScheme.Cosine, DwaScheme.Runs];
const SAMPLES: readonly ExrSample[] = [ExrSample.Uint, ExrSample.Half, ExrSample.Float];

// How the channels of one name and type are packed; `part` is 0, 1 or 2 for the red, green and blue
// that are turned into luma and chroma together.
struct DwaRule {
	suffix: string;
	anyCase: boolean;
	sample: ExrSample;
	scheme: DwaScheme;
	part: int32;
}

struct DwaRules {
	rules: Vec<DwaRule>;
	end: int32;
}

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

function readRules(source: Readonly<Span<uint8>>, from: int32): DwaRules | null {
	if (source.length - from < 2) { return null; }
	const end: int32 = from + uint16At(source, from);
	if (end < from + 2 || end > source.length) { return null; }
	let rules: Vec<DwaRule> = [];
	let at: int32 = from + 2;
	while (at < end) {
		let suffix = "";
		while (at < end && source[at] != 0 && suffix.length < LONGEST_SUFFIX) {
			suffix += String.fromCharCode(source[at] as int32);
			at++;
		}
		if (end - at < 3 || source[at] != 0) { return null; }
		const kind = source[at + 1] as int32;
		const sample = source[at + 2] as int32;
		const scheme: int32 = (kind >> 2) & 3;
		const part: int32 = (kind >> 4) - 1;
		if (scheme >= SCHEMES.length || sample >= SAMPLES.length || part > 2) { return null; }
		rules.push({
			suffix: suffix, anyCase: (kind & 1) != 0, sample: SAMPLES[sample], scheme: SCHEMES[scheme], part: part,
		});
		at += 3;
	}
	return { rules: move rules, end: end };
}

function matches(rule: Readonly<DwaRule>, suffix: string, sample: ExrSample): boolean {
	if (rule.sample != sample) { return false; }
	return rule.anyCase ? rule.suffix.toLowerCase() == suffix.toLowerCase() : rule.suffix == suffix;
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
class Coefficients {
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
function readCosines(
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

function wordsOf(bytes: Readonly<Span<uint8>>): uint16[] {
	const words: uint16[] = new Array<uint16>(bytes.length / 2);
	for (let i: int32 = 0; i < words.length; i++) { words[i] = uint16At(bytes, i * 2) as uint16; }
	return words;
}

// Where the part of a channel's name after its last dot starts; what comes before it is its layer.
function suffixAt(name: string): int32 { return (name.lastIndexOf(".") as int32) + 1; }

export function readDwa(
	source: Readonly<Span<uint8>>, chunk: Readonly<ExrChunk>, curve: Readonly<Span<uint16>>,
): Result<uint16[], string> {
	if (source.length < SIZES_BYTES) { return Result.err(BROKEN_CHUNK); }
	let sizes: Vec<int32> = new Array(SIZES);
	for (let i: int32 = 0; i < SIZES; i++) {
		sizes[i] = longLengthAt(source, i * 8);
		if (sizes[i] < 0) { return Result.err(BROKEN_CHUNK); }
	}
	const [version, zippedOut, zippedIn, othersIn, firstIn, runsIn, runsOut, runsRaw, othersCount, firstCount, othersBy] = [
		sizes[0], sizes[1], sizes[2], sizes[3], sizes[4], sizes[5], sizes[6], sizes[7], sizes[8], sizes[9], sizes[10],
	];
	if (version != 2) { return Result.err(`version ${version} of DWA compression is not read, only 2`); }
	const read = readRules(source, SIZES_BYTES);
	if (read === null) { return Result.err(BROKEN_CHUNK); }

	const planes: int32 = chunk.planes.length;
	let schemes: Vec<DwaScheme> = new Array(planes);
	let part: Vec<int32> = new Array(planes);
	let zippedBytes: int64 = 0;
	let runBytes: int64 = 0;
	let blocks: int64 = 0;
	for (let c: int32 = 0; c < planes; c++) {
		const plane: Borrow<ExrPlane> = chunk.planes[c];
		const suffix = plane.name.substring(suffixAt(plane.name));
		schemes[c] = DwaScheme.Zipped;
		part[c] = ALONE;
		for (const rule of read.rules) {
			if (matches(rule, suffix, plane.sample)) { schemes[c] = rule.scheme; part[c] = rule.part; }
		}
		const bytes: int64 = (plane.width as int64) * (plane.height as int64) * ((wordsEach(plane.sample) * 2) as int64);
		if (schemes[c] == DwaScheme.Zipped) { zippedBytes += bytes; }
		else if (schemes[c] == DwaScheme.Runs) { runBytes += bytes; }
		else { blocks += (((plane.width + 7) / 8) as int64) * (((plane.height + 7) / 8) as int64); }
	}
	const zippedAt: int32 = read.end;
	const packed: int64 = (zippedIn as int64) + (othersIn as int64) + (firstIn as int64) + (runsIn as int64);
	if (packed > ((source.length - zippedAt) as int64) || (zippedOut as int64) != zippedBytes || (runsRaw as int64) != runBytes ||
		(firstCount as int64) > blocks || (othersCount as int64) > blocks * 63 || (runsOut as int64) > runBytes * 2) {
		return Result.err(BROKEN_CHUNK);
	}
	const othersAt: int32 = zippedAt + zippedIn;
	const firstAt: int32 = othersAt + othersIn;
	const runsAt: int32 = firstAt + firstIn;

	const cosines = new Coefficients();
	if (othersCount > 0) {
		const coded = source[othersAt..firstAt];
		const others = othersBy == AC_BY_HUFFMAN ? unhuffed(coded, othersCount)
			: othersBy == AC_BY_ZLIB ? unzippedWords(coded, othersCount)
			: null;
		if (others === null) { return Result.err(BROKEN_CHUNK); }
		cosines.others = others;
	}
	if (firstCount > 0) {
		const first = unzipped(source[firstAt..runsAt], firstCount * 2);
		if (first === null) { return Result.err(BROKEN_CHUNK); }
		cosines.first = wordsOf(unstepped(first));
	}
	let plain: uint8[] = [];
	if (zippedOut > 0) {
		const out = unzipped(source[zippedAt..othersAt], zippedOut);
		if (out === null) { return Result.err(BROKEN_CHUNK); }
		plain = out;
	}
	let loose: uint8[] = [];
	if (runsRaw > 0) {
		const runs = unzipped(source[runsAt..runsAt + runsIn], runsOut);
		const out = runs === null ? null : unrun(runs, runsRaw);
		if (out === null) { return Result.err(BROKEN_CHUNK); }
		loose = out;
	}

	const words: uint16[] = new Array<uint16>(chunk.words);
	let done: Vec<boolean> = new Array(planes);
	for (let c: int32 = 0; c < planes; c++) { done[c] = false; }
	for (let c: int32 = 0; c < planes; c++) {
		const members = colourOf(chunk, c, part);
		if (members === null || done[members[0]]) { continue; }
		for (const member of members) {
			if (schemes[member] != DwaScheme.Cosine) { return Result.err(BROKEN_CHUNK); }
			done[member] = true;
		}
		if (!readCosines(cosines, chunk, members, curve, words)) { return Result.err(BROKEN_CHUNK); }
	}
	let plainAt: int32 = 0;
	let looseAt: int32 = 0;
	for (let c: int32 = 0; c < planes; c++) {
		const plane: Borrow<ExrPlane> = chunk.planes[c];
		const samples: int32 = plane.width * plane.height;
		if (done[c] || samples == 0) { continue; }
		const each: int32 = wordsEach(plane.sample);
		const bytes: int32 = each * 2;
		if (schemes[c] == DwaScheme.Cosine) {
			const alone: int32[] = [c];
			if (!readCosines(cosines, chunk, alone, curve, words)) { return Result.err(BROKEN_CHUNK); }
		} else if (schemes[c] == DwaScheme.Zipped) {
			for (let i: int32 = 0; i < samples * each; i++) { words[plane.start + i] = uint16At(plain, plainAt + i * 2) as uint16; }
			plainAt += samples * bytes;
		} else {
			for (let i: int32 = 0; i < samples; i++) {
				for (let k: int32 = 0; k < each; k++) {
					const low = loose[looseAt + samples * k * 2 + i] as int32;
					const high = loose[looseAt + samples * (k * 2 + 1) + i] as int32;
					words[plane.start + i * each + k] = (low | (high << 8)) as uint16;
				}
			}
			looseAt += samples * bytes;
		}
	}
	return Result.ok(words);
}

function unzippedWords(coded: Readonly<Span<uint8>>, count: int32): uint16[] | null {
	const bytes = unzipped(coded, count * 2);
	return bytes === null ? null : wordsOf(bytes);
}

// The red, green and blue planes of the layer plane `c` is in, or null when it has not all three at one
// size. The last channel a rule names for a part is the one, as in OpenEXR.
function colourOf(chunk: Readonly<ExrChunk>, c: int32, part: Readonly<Span<int32>>): int32[] | null {
	const layer = chunk.planes[c].name.substring(0, suffixAt(chunk.planes[c].name));
	const members: int32[] = [ALONE, ALONE, ALONE];
	for (let i: int32 = 0; i < chunk.planes.length; i++) {
		const name = chunk.planes[i].name;
		if (part[i] != ALONE && name.substring(0, suffixAt(name)) == layer) { members[part[i]] = i; }
	}
	for (const member of members) {
		if (member == ALONE || chunk.planes[member].acrossEvery != chunk.planes[members[0]].acrossEvery ||
			chunk.planes[member].downEvery != chunk.planes[members[0]].downEvery) {
			return null;
		}
	}
	return members;
}
