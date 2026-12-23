// OpenEXR's DWAA and DWAB compressions: colour as quantized 8x8 cosine blocks, alpha as runs, the rest
// zipped (OpenEXRCore internal_dwa_compressor.h, internal_dwa_decoder.h, internal_dwa_classifier.h,
// internal_dwa_table_init.c @v3.4.6; three.js EXRLoader.js:883-1383, 1794-2024 @61de141).

import { longLengthAt, uint16At } from "./littleEndian";
import {
	BROKEN_CHUNK, EXR_SAMPLES, ExrChunk, ExrPlane, ExrSample, copyWords, wordsEach,
} from "./exrChunk";
import { floatBitsOf, floatOf, halfOf } from "./hdrHalf";
import { unrun, unstepped, unzipped } from "./exrPacked";
import { unhuffed } from "./exrPiz";

const SIZES_BYTES: int32 = 11 * 8;
const AC_BY_HUFFMAN: int32 = 0;
const AC_BY_ZLIB: int32 = 1;
const BLOCK: int32 = 64;
const LONGEST_SUFFIX: int32 = 128;
const ALONE: int32 = -1;

enum DwaScheme { Zipped, Cosine, Runs }

const SCHEMES: readonly DwaScheme[] = [DwaScheme.Zipped, DwaScheme.Cosine, DwaScheme.Runs];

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
		if (scheme >= SCHEMES.length || sample >= EXR_SAMPLES.length || part > 2) { return null; }
		rules.push({
			suffix: suffix, anyCase: (kind & 1) != 0, sample: EXR_SAMPLES[sample],
			scheme: SCHEMES[scheme], part: part,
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
	copyWords(bytes, 0, words, 0, words.length);
	return words;
}

// Where the part of a channel's name after its last dot starts; what comes before it is its layer.
function suffixAt(name: string): int32 { return (name.lastIndexOf(".") as int32) + 1; }

// How many bytes and coefficients the parts of a chunk have, packed and unpacked.
struct DwaSizes {
	zippedOut: int32;
	zippedIn: int32;
	othersIn: int32;
	firstIn: int32;
	runsIn: int32;
	runsOut: int32;
	runsRaw: int32;
	othersCount: int32;
	firstCount: int32;
	othersBy: int32;
}

function sizesOf(source: Readonly<Span<uint8>>): Result<DwaSizes, string> {
	if (source.length < SIZES_BYTES) { return Result.err(BROKEN_CHUNK); }
	for (let at: int32 = 0; at < SIZES_BYTES; at += 8) {
		if (longLengthAt(source, at) < 0) { return Result.err(BROKEN_CHUNK); }
	}
	const version = longLengthAt(source, 0);
	if (version != 2) { return Result.err(`version ${version} of DWA compression is not read, only 2`); }
	return Result.ok({
		zippedOut: longLengthAt(source, 8), zippedIn: longLengthAt(source, 16),
		othersIn: longLengthAt(source, 24), firstIn: longLengthAt(source, 32),
		runsIn: longLengthAt(source, 40), runsOut: longLengthAt(source, 48),
		runsRaw: longLengthAt(source, 56), othersCount: longLengthAt(source, 64),
		firstCount: longLengthAt(source, 72), othersBy: longLengthAt(source, 80),
	});
}

// How each plane is packed, and what that takes in all.
struct DwaPlan {
	schemes: Vec<DwaScheme>;
	part: Vec<int32>;
	zippedBytes: int64;
	runBytes: int64;
	blocks: int64;
}

function planOf(chunk: Readonly<ExrChunk>, rules: Readonly<Span<DwaRule>>): DwaPlan {
	let plan: DwaPlan = { schemes: [], part: [], zippedBytes: 0, runBytes: 0, blocks: 0 };
	for (let c: int32 = 0; c < chunk.planes.length; c++) {
		const plane: Borrow<ExrPlane> = chunk.planes[c];
		const suffix = plane.name.substring(suffixAt(plane.name));
		let scheme = DwaScheme.Zipped;
		let part = ALONE;
		for (const rule of rules) {
			if (matches(rule, suffix, plane.sample)) { scheme = rule.scheme; part = rule.part; }
		}
		plan.schemes.push(scheme);
		plan.part.push(part);
		const samples: int64 = (plane.width as int64) * (plane.height as int64);
		const bytes: int64 = samples * ((wordsEach(plane.sample) * 2) as int64);
		match (scheme) {
			DwaScheme.Zipped => { plan.zippedBytes += bytes; },
			DwaScheme.Runs => { plan.runBytes += bytes; },
			DwaScheme.Cosine => {
				const across: int32 = (plane.width + 7) / 8;
				const down: int32 = (plane.height + 7) / 8;
				plan.blocks += (across as int64) * (down as int64);
			},
		};
	}
	return plan;
}

function holds(plan: Readonly<DwaPlan>, sizes: Readonly<DwaSizes>, left: int32): boolean {
	const packed: int64 = (sizes.zippedIn as int64) + (sizes.othersIn as int64)
		+ (sizes.firstIn as int64) + (sizes.runsIn as int64);
	return packed <= (left as int64)
		&& (sizes.zippedOut as int64) == plan.zippedBytes
		&& (sizes.runsRaw as int64) == plan.runBytes
		&& (sizes.runsOut as int64) <= plan.runBytes * 2
		&& (sizes.firstCount as int64) <= plan.blocks
		&& (sizes.othersCount as int64) <= plan.blocks * 63;
}

function coefficientsOf(
	first: Readonly<Span<uint8>>, others: Readonly<Span<uint8>>, sizes: Readonly<DwaSizes>,
): Coefficients | null {
	const cosines = new Coefficients();
	if (sizes.othersCount > 0) {
		const words: uint16[] | null = match (sizes.othersBy) {
			AC_BY_HUFFMAN => unhuffed(others, sizes.othersCount),
			AC_BY_ZLIB => unzippedWords(others, sizes.othersCount),
			_ => null,
		};
		if (words === null) { return null; }
		cosines.others = words;
	}
	if (sizes.firstCount > 0) {
		const steps = unzipped(first, sizes.firstCount * 2);
		if (steps === null) { return null; }
		cosines.first = wordsOf(unstepped(steps));
	}
	return cosines;
}

function unpackedRuns(packed: Readonly<Span<uint8>>, sizes: Readonly<DwaSizes>): uint8[] | null {
	const runs = unzipped(packed, sizes.runsOut);
	return runs === null ? null : unrun(runs, sizes.runsRaw);
}

// Runs keep the bytes of a plane apart: every sample's first, then every sample's second.
function placeRuns(
	loose: Readonly<Span<uint8>>, from: int32, plane: Readonly<ExrPlane>, words: Span<uint16>,
): void {
	const each: int32 = wordsEach(plane.sample);
	const samples: int32 = plane.width * plane.height;
	for (let i: int32 = 0; i < samples; i++) {
		for (let k: int32 = 0; k < each; k++) {
			const low = loose[from + samples * k * 2 + i] as int32;
			const high = loose[from + samples * (k * 2 + 1) + i] as int32;
			words[plane.start + i * each + k] = (low | (high << 8)) as uint16;
		}
	}
}

export function readDwa(
	source: Readonly<Span<uint8>>, chunk: Readonly<ExrChunk>, curve: Readonly<Span<uint16>>,
): Result<uint16[], string> {
	const sizes = try sizesOf(source);
	const read = readRules(source, SIZES_BYTES);
	if (read === null) { return Result.err(BROKEN_CHUNK); }
	const plan = planOf(chunk, read.rules);
	if (!holds(plan, sizes, source.length - read.end)) { return Result.err(BROKEN_CHUNK); }

	const othersAt: int32 = read.end + sizes.zippedIn;
	const firstAt: int32 = othersAt + sizes.othersIn;
	const runsAt: int32 = firstAt + sizes.firstIn;
	const cosines = coefficientsOf(source[firstAt..runsAt], source[othersAt..firstAt], sizes);
	const plain: uint8[] | null = sizes.zippedOut > 0
		? unzipped(source[read.end..othersAt], sizes.zippedOut)
		: [];
	const loose: uint8[] | null = sizes.runsRaw > 0
		? unpackedRuns(source[runsAt..runsAt + sizes.runsIn], sizes)
		: [];
	if (cosines === null || plain === null || loose === null) { return Result.err(BROKEN_CHUNK); }

	const planes: int32 = chunk.planes.length;
	const words: uint16[] = new Array<uint16>(chunk.words);
	let done: Vec<boolean> = new Array(planes);
	for (let c: int32 = 0; c < planes; c++) { done[c] = false; }
	for (let c: int32 = 0; c < planes; c++) {
		const members = colourOf(chunk, c, plan.part);
		if (members === null || done[members[0]]) { continue; }
		for (const member of members) {
			if (plan.schemes[member] != DwaScheme.Cosine) { return Result.err(BROKEN_CHUNK); }
			done[member] = true;
		}
		if (!readCosines(cosines, chunk, members, curve, words)) { return Result.err(BROKEN_CHUNK); }
	}
	let plainAt: int32 = 0;
	let looseAt: int32 = 0;
	for (let c: int32 = 0; c < planes; c++) {
		const plane: Borrow<ExrPlane> = chunk.planes[c];
		const count: int32 = plane.width * plane.height * wordsEach(plane.sample);
		if (done[c] || count == 0) { continue; }
		match (plan.schemes[c]) {
			DwaScheme.Cosine => {
				const alone: int32[] = [c];
				if (!readCosines(cosines, chunk, alone, curve, words)) {
					return Result.err(BROKEN_CHUNK);
				}
			},
			DwaScheme.Zipped => {
				copyWords(plain, plainAt, words, plane.start, count);
				plainAt += count * 2;
			},
			DwaScheme.Runs => {
				placeRuns(loose, looseAt, plane, words);
				looseAt += count * 2;
			},
		};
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
