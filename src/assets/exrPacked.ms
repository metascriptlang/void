// OpenEXR's simpler compressions: none, RLE, ZIP, PXR24, B44 and B44A, as OpenEXR reads them
// (OpenEXRCore internal_rle.c, internal_zip.c, internal_pxr24.c, internal_b44.c @v3.4.6; three.js
// EXRLoader.js:808-881, 1391-1419, 1523-1792 @61de141). Every count is checked against the chunk first.

import { uint16At } from "./littleEndian";
import { BROKEN_CHUNK, ExrChunk, ExrPlane, ExrSample, planeRow, wordsEach } from "./exrChunk";
import { floatOf, halfOf } from "./hdrHalf";
import { zlibDecode } from "./inflate";

const B44_FLAT_SHIFT: int32 = 13;
const B44_BLOCK_BYTES: int32 = 14;
const B44_FLAT_BYTES: int32 = 3;

// Exactly `expected` bytes out of a zlib stream, or null.
export function unzipped(source: Readonly<Span<uint8>>, expected: int32): uint8[] | null {
	if (expected <= 0) { return null; }
	const out = zlibDecode(source.slice(), source.length, expected, true, expected as int64);
	return out.ok && out.value.length == expected ? out.value.bytes : null;
}

// Exactly `expected` bytes out of runs: a byte under 128 repeats the next one that many times and once
// more, and one from 128 on takes the next 256 less it as they are.
export function unrun(source: Readonly<Span<uint8>>, expected: int32): uint8[] | null {
	const out: uint8[] = new Array<uint8>(expected);
	let at: int32 = 0;
	let to: int32 = 0;
	while (at < source.length) {
		const code = source[at] as int32;
		at++;
		const count: int32 = code > 127 ? 256 - code : code + 1;
		const taken: int32 = code > 127 ? count : 1;
		if (count > expected - to || taken > source.length - at) { return null; }
		for (let i: int32 = 0; i < count; i++) { out[to + i] = source[code > 127 ? at + i : at]; }
		at += taken;
		to += count;
	}
	return to == expected ? out : null;
}

// ZIP and RLE keep each byte as its step from the last, the even bytes before the odd ones.
export function unstepped(steps: uint8[]): uint8[] {
	const count: int32 = steps.length;
	for (let i: int32 = 1; i < count; i++) {
		steps[i] = (((steps[i - 1] as int32) + (steps[i] as int32) - 128) & 255) as uint8;
	}
	const odd: int32 = (count + 1) / 2;
	const out: uint8[] = new Array<uint8>(count);
	for (let i: int32 = 0; i < count; i++) { out[i] = steps[(i & 1) == 0 ? i / 2 : odd + i / 2]; }
	return out;
}

// A chunk as a file keeps it, each scanline's channels side by side.
export function planarOf(bytes: Readonly<Span<uint8>>, chunk: Readonly<ExrChunk>): Result<uint16[], string> {
	if (bytes.length != chunk.words * 2) { return Result.err(BROKEN_CHUNK); }
	const words: uint16[] = new Array<uint16>(chunk.words);
	let at: int32 = 0;
	for (let y: int32 = chunk.top; y < chunk.top + chunk.lines; y++) {
		for (let c: int32 = 0; c < chunk.planes.length; c++) {
			const plane: Borrow<ExrPlane> = chunk.planes[c];
			const row: int32 = planeRow(plane.downEvery, chunk.top, y);
			if (row < 0) { continue; }
			const count: int32 = plane.width * wordsEach(plane.sample);
			const to: int32 = plane.start + row * count;
			for (let i: int32 = 0; i < count; i++) { words[to + i] = uint16At(bytes, at + i * 2) as uint16; }
			at += count * 2;
		}
	}
	return Result.ok(words);
}

export function readRle(source: Readonly<Span<uint8>>, chunk: Readonly<ExrChunk>): Result<uint16[], string> {
	const steps = unrun(source, chunk.words * 2);
	return steps === null ? Result.err(BROKEN_CHUNK) : planarOf(unstepped(steps), chunk);
}

export function readZip(source: Readonly<Span<uint8>>, chunk: Readonly<ExrChunk>): Result<uint16[], string> {
	const steps = unzipped(source, chunk.words * 2);
	return steps === null ? Result.err(BROKEN_CHUNK) : planarOf(unstepped(steps), chunk);
}

function pxrBytes(sample: ExrSample): int32 {
	return match (sample) {
		ExrSample.Uint => 4,
		ExrSample.Half => 2,
		ExrSample.Float => 3,
	};
}

// PXR24 keeps a row of samples as their steps, all the highest bytes first, and drops the lowest byte
// of a float.
export function readPxr24(source: Readonly<Span<uint8>>, chunk: Readonly<ExrChunk>): Result<uint16[], string> {
	let packed: int32 = 0;
	for (let c: int32 = 0; c < chunk.planes.length; c++) {
		const plane: Borrow<ExrPlane> = chunk.planes[c];
		packed += plane.width * plane.height * pxrBytes(plane.sample);
	}
	const steps = unzipped(source, packed);
	if (steps === null) { return Result.err(BROKEN_CHUNK); }
	const words: uint16[] = new Array<uint16>(chunk.words);
	let at: int32 = 0;
	for (let y: int32 = chunk.top; y < chunk.top + chunk.lines; y++) {
		for (let c: int32 = 0; c < chunk.planes.length; c++) {
			const plane: Borrow<ExrPlane> = chunk.planes[c];
			const row: int32 = planeRow(plane.downEvery, chunk.top, y);
			if (row < 0) { continue; }
			const each: int32 = wordsEach(plane.sample);
			const bytes: int32 = pxrBytes(plane.sample);
			let to: int32 = plane.start + row * plane.width * each;
			let value: uint32 = 0;
			for (let x: int32 = 0; x < plane.width; x++) {
				let step: uint32 = 0;
				for (let k: int32 = 0; k < bytes; k++) { step = (step << 8) | (steps[at + k * plane.width + x] as uint32); }
				if (plane.sample == ExrSample.Float) { step = step << 8; }
				value = value + step;
				words[to] = (value & 65535) as uint16;
				if (each == 2) { words[to + 1] = (value >> 16) as uint16; }
				to += each;
			}
			at += plane.width * bytes;
		}
	}
	return Result.ok(words);
}

// B44 orders halves by size with their bits: the top one set for a positive half, all turned for a
// negative one.
@inline
function orderedHalf(value: int32): uint16 {
	return ((value & 0x8000) != 0 ? value & 0x7FFF : ~value & 0xFFFF) as uint16;
}

// 16 samples as the first one and 15 steps of 6 bits: down the first column, then along each row.
function unpackBlock(source: Readonly<Span<uint8>>, at: int32, block: Span<uint16>): void {
	const shift: int32 = (source[at + 2] as int32) >> 2;
	const bias: int32 = 32 << shift;
	let bits: uint32 = 0;
	let held: int32 = 0;
	let next: int32 = at + 3;
	let value: Vec<int32> = new Array(16);
	value[0] = ((source[at] as int32) << 8) | (source[at + 1] as int32);
	bits = (source[at + 2] as uint32) & 3;
	held = 2;
	for (let i: int32 = 0; i < 15; i++) {
		if (held < 6) {
			bits = (bits << 8) | (source[next] as uint32);
			held += 8;
			next++;
		}
		held -= 6;
		const step: int32 = ((bits >> (held as uint32)) & 63) as int32;
		const to: int32 = i < 3 ? (i + 1) * 4 : ((i - 3) % 4) * 4 + (i - 3) / 4 + 1;
		const from: int32 = i < 3 ? to - 4 : to - 1;
		value[to] = (value[from] + (step << shift) - bias) & 0xFFFF;
	}
	for (let i: int32 = 0; i < 16; i++) { block[i] = orderedHalf(value[i]); }
}

function exponentialUndone(half: uint16): uint16 {
	const value: float32 = floatOf(half);
	return value > 0.0 && (half as int32) < 0x7C00 ? halfOf((8.0 * Math.log(value as float64)) as float32) : 0;
}

export function readB44(source: Readonly<Span<uint8>>, chunk: Readonly<ExrChunk>): Result<uint16[], string> {
	const words: uint16[] = new Array<uint16>(chunk.words);
	let block: Vec<uint16> = new Array(16);
	let at: int32 = 0;
	for (let c: int32 = 0; c < chunk.planes.length; c++) {
		const plane: Borrow<ExrPlane> = chunk.planes[c];
		if (plane.sample != ExrSample.Half) {
			const count: int32 = plane.width * plane.height * 2;
			if (count * 2 > source.length - at) { return Result.err(BROKEN_CHUNK); }
			for (let i: int32 = 0; i < count; i++) { words[plane.start + i] = uint16At(source, at + i * 2) as uint16; }
			at += count * 2;
			continue;
		}
		for (let y: int32 = 0; y < plane.height; y += 4) {
			for (let x: int32 = 0; x < plane.width; x += 4) {
				if (source.length - at < B44_FLAT_BYTES) { return Result.err(BROKEN_CHUNK); }
				if (((source[at + 2] as int32) >> 2) >= B44_FLAT_SHIFT) {
					const flat = orderedHalf(((source[at] as int32) << 8) | (source[at + 1] as int32));
					for (let i: int32 = 0; i < 16; i++) { block[i] = flat; }
					at += B44_FLAT_BYTES;
				} else {
					if (source.length - at < B44_BLOCK_BYTES) { return Result.err(BROKEN_CHUNK); }
					unpackBlock(source, at, block);
					at += B44_BLOCK_BYTES;
				}
				const across: int32 = Math.min(4, plane.width - x);
				const down: int32 = Math.min(4, plane.height - y);
				for (let i: int32 = 0; i < down; i++) {
					const to: int32 = plane.start + (y + i) * plane.width + x;
					for (let k: int32 = 0; k < across; k++) {
						words[to + k] = plane.linear ? exponentialUndone(block[i * 4 + k]) : block[i * 4 + k];
					}
				}
			}
		}
	}
	return Result.ok(words);
}
